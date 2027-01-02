package action

import (
	"context"
	"encoding/json"
	"fmt"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// LaneArgs is one write, or the list, of the fleet-wide lane map
// (CLE-77920): the verb behind `spool lane`. Agent "" = list; with Agent the
// rest is the row of <Agent>@<Box> to write (State defaults to live).
type LaneArgs struct {
	Fleet  string   `json:"fleet"`
	Agent  string   `json:"agent_id,omitempty"`
	Box    string   `json:"agent_box,omitempty"`
	Repo   string   `json:"repo,omitempty"`
	Branch string   `json:"branch,omitempty"`
	Scope  string   `json:"scope,omitempty"`
	Files  []string `json:"files,omitempty"`
	Topic  string   `json:"topic,omitempty"`
	Issue  string   `json:"issue_key,omitempty"` // the lane's own issue key, "" for none (spec 153 3.4)
	// OriginIssue is the issue the lane came from, "" for none (spec 153 3.12)
	OriginIssue string `json:"origin_issue,omitempty"`
	State       string `json:"state,omitempty"`
	// Phase is the row's phase (rdb 0374, 0400, 0452, spec 206 R13): build,
	// wait-gate, wait-review, wait-go, wait-land or landed; "" sends none, so the hub
	// keeps the stored one.
	Phase string            `json:"phase,omitempty"`
	Hub   *hubclient.Client `json:"-"` // nil = hubclient.New(cfg)

	// Archived reads the live rows whose topic is archived (SPL-3983), Box's
	// only when Box is set; with Topic set, that topic's stamp and no rows
	// (SPL-4955). Nothing is written.
	Archived bool `json:"-"`
	// ArchivedIssues reads Box's open rows whose own issue is archived (SPL-9613).
	ArchivedIssues bool `json:"-"`

	// Paused is Archived's twin for a paused topic (spec 179 row B2): the
	// live rows whose topic is paused, or with Topic that topic's pause.
	Paused bool `json:"-"`

	// Topics, with Archived or Paused, reads each of these topics' stamp or
	// pause in one frame, no rows (perf round 24 row 01); never with Topic.
	Topics []string `json:"-"`

	// ListState lists that state's rows only (live or done), "" every row
	// (SPL-4630). A list only: a put's state is State.
	ListState string `json:"-"`
	// PageBytes caps one list page (tests); 0 uses laneListPageBytes.
	PageBytes int `json:"-"`
}

// Lane writes one row or lists the map and returns the hub's answer
// {fleet, lanes}. Hub mode only: the map lives on the hub, shared by every
// machine.
func Lane(ctx context.Context, cfg *config.Config, in LaneArgs) (json.RawMessage, error) {
	if cfg.HubURL == "" {
		return nil, fmt.Errorf("the lane map needs hub mode ($SPOOL_HUB_URL is not set)")
	}
	if !store.FleetNameRe.MatchString(in.Fleet) {
		return nil, fmt.Errorf("--fleet must be a lowercase slug ([a-z0-9-], up to 32)")
	}
	if len(in.Topics) > 0 && (in.Topic != "" || !in.Archived && !in.Paused) {
		return nil, fmt.Errorf("lane: --topics reads with --archived or --paused, without --topic")
	}
	hc := in.Hub
	if hc == nil {
		hc = hubclient.New(cfg)
	}
	if in.ArchivedIssues && (in.Box == "" || in.laneArchivedIssuesExtra()) {
		return nil, fmt.Errorf("lane: --archived-issues needs --box and goes with --fleet and --box only")
	}
	if in.Archived || in.Paused || in.ArchivedIssues {
		op := "archived"
		if in.Paused {
			op = "paused"
		} else if in.ArchivedIssues {
			op = "archived_issues"
		}
		var want any = map[string]string{"agent_box": in.Box, "topic": in.Topic}
		if len(in.Topics) > 0 {
			want = map[string]any{"agent_box": in.Box, "topics": in.Topics}
		}
		row, err := json.Marshal(want)
		if err != nil {
			return nil, err
		}
		return hc.Lane(ctx, op, in.Fleet, row)
	}
	if in.Agent == "" {
		return laneList(ctx, hc, in)
	}
	if in.State == "" {
		in.State = "live"
	}
	if in.Files == nil {
		in.Files = []string{}
	}
	l := store.FleetLane{Fleet: in.Fleet, AgentID: in.Agent, AgentBox: in.Box, Repo: in.Repo, Branch: in.Branch,
		Scope: in.Scope, Files: in.Files, Topic: in.Topic, IssueKey: in.Issue, OriginIssue: in.OriginIssue, State: in.State, Phase: in.Phase}
	if why := store.CheckFleetLane(l); why != "" {
		return nil, fmt.Errorf("lane: %s", why)
	}
	put := map[string]any{"agent_id": l.AgentID, "agent_box": l.AgentBox, "repo": l.Repo,
		"branch": l.Branch, "scope": l.Scope, "files": l.Files, "topic": l.Topic, "issue_key": l.IssueKey, "origin_issue": l.OriginIssue,
		"state": l.State}
	if l.Phase != "" { // none: the hub keeps the stored phase
		put["phase"] = l.Phase
	}
	row, err := json.Marshal(put)
	if err != nil {
		return nil, err
	}
	return hc.Lane(ctx, "put", in.Fleet, row)
}

// laneArchivedIssuesExtra reports an argument the ArchivedIssues read would
// drop. State "live" is the CLI's default, so it does not count here.
func (in LaneArgs) laneArchivedIssuesExtra() bool {
	return in.Agent+in.Repo+in.Branch+in.Scope+in.Topic+in.Issue+in.OriginIssue+in.Phase+in.ListState != "" ||
		in.State != "" && in.State != store.LaneLive || in.Files != nil || in.Topics != nil || in.Archived || in.Paused
}

// laneList lists the map, ListState's rows only when it is set: the filter
// rides the frame's lane object, which a hub before SPL-4630 ignores (it then
// answers every row, as before). It reads the map page by page (SPL-9286,
// lane_page.go): every row in one frame crossed the CLI's 1 MiB limit.
func laneList(ctx context.Context, hc *hubclient.Client, in LaneArgs) (json.RawMessage, error) {
	if in.ListState != "" && in.ListState != store.LaneLive && in.ListState != store.LanePaused && in.ListState != store.LaneDone {
		return nil, fmt.Errorf("lane: --state must be live, paused or done")
	}
	req := map[string]any{"page": true, "page_bytes": laneListPageBytes}
	if in.PageBytes > 0 {
		req["page_bytes"] = in.PageBytes
	}
	if in.ListState != "" {
		req["state"] = in.ListState
	}
	return laneListAll(ctx, hc, in.Fleet, req)
}
