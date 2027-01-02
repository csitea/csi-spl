package main

import (
	"flag"
	"fmt"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
)

// cmdLane lists the fleet-wide lane map or, with --agent, writes that agent's
// row (CLE-77920): the primitive do_spl_lane_map / do_spl_lane_put build on.
// Prints the hub's answer {fleet, lanes}. --archived lists the live rows
// whose topic is archived, --box's only (SPL-3983), or with --topic only that
// topic's stamp (SPL-4955), and writes nothing. --paused is its twin for a
// paused topic (spec 179 row B2): the live rows whose topic is paused, or with
// --topic only that topic's pause. --topics a,b,c reads many topics' stamps or
// pauses in one hub frame (perf round 24 row 01). --archived-issues --box B
// lists B's open rows whose own issue is archived (SPL-9613). A list given --state lists
// that state's rows only (SPL-4630); without it, every row.
func cmdLane(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("lane", flag.ContinueOnError)
	fleet := fs.String("fleet", "", "the fleet (a lowercase slug)")
	agent := fs.String("agent", "", "write: the agent id whose row this is (omit to list)")
	agentBox := fs.String("box", "", "write: its box, the desk box id of the machine it runs on (<id>@<box>)")
	repo := fs.String("repo", "", "write: the repo it works in")
	branch := fs.String("branch", "", "write: its branch")
	scope := fs.String("scope", "", "write: its scope, one line")
	files := fs.String("files", "", "write: the paths it owns, comma-separated")
	topic := fs.String("topic", "", "write: its topic (task id); with --archived or --paused: the topic to read (full or 8-hex id)")
	issue := fs.String("issue", "", "write: its issue key, e.g. SPL-12")
	origin := fs.String("origin-issue", "", "write: the issue it came from, e.g. SPL-12")
	state := fs.String("state", "live", "write: live or done; list: only the rows in that state, live = open (live and paused; spec 179 3.4), paused, done (default every row)")
	phase := fs.String("phase", "", "write: build, wait-gate, wait-review, wait-go, wait-land or landed (rdb 0374, 0400, 0452, spec 206 R13); omit to keep the stored phase")
	archived := fs.Bool("archived", false, "list the live rows whose topic is archived (with --box: that box's only)")
	archivedIssues := fs.Bool("archived-issues", false, "with --box: list that box's open rows whose own issue is archived")
	paused := fs.Bool("paused", false, "list the live rows whose topic is paused (with --box: that box's only)")
	topics := fs.String("topics", "", "with --archived or --paused: the topics to read in one frame, comma-separated (1 to 200, full or 8-hex ids)")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if err := laneArchivedIssuesFlags(fs, *archivedIssues); err != nil {
		return fail(err)
	}
	tl, err := laneTopicsFlag(fs, *topics, *topic)
	if err != nil {
		return fail(err)
	}
	if *archived && *paused {
		return fail(fmt.Errorf("lane: --archived and --paused are two reads; give one"))
	}
	if *state != "done" || !agentid.Retired(*agent) { // a retired id may only close its row (SPL-4962)
		if err := edgeIDs(cfg, map[string]*string{"agent": agent}); err != nil {
			return fail(err)
		}
	}
	listState := ""
	fs.Visit(func(f *flag.Flag) {
		if f.Name == "state" && *agent == "" {
			listState = *state
		}
	})
	var fl []string
	for _, p := range strings.Split(*files, ",") {
		if p = strings.TrimSpace(p); p != "" {
			fl = append(fl, p)
		}
	}
	ctx, stop := interruptible()
	defer stop()
	out, err := action.Lane(ctx, cfg, action.LaneArgs{Fleet: *fleet, Agent: *agent, Box: *agentBox, Repo: *repo,
		Branch: *branch, Scope: *scope, Files: fl, Topic: *topic, Issue: *issue, OriginIssue: *origin, State: *state, Phase: *phase, Archived: *archived, ArchivedIssues: *archivedIssues, Paused: *paused, ListState: listState, Topics: tl})
	if err != nil {
		return fail(err)
	}
	fmt.Println(string(out))
	return 0
}

// laneArchivedIssuesFlags refuses, beside --archived-issues, every flag that
// was given and that this read would drop, an empty or default value included.
func laneArchivedIssuesFlags(fs *flag.FlagSet, on bool) (err error) {
	fs.Visit(func(f *flag.Flag) {
		if on && f.Name != "archived-issues" && f.Name != "fleet" && f.Name != "box" {
			err = fmt.Errorf("lane: --archived-issues goes with --fleet and --box only, not with --%s", f.Name)
		}
	})
	return err
}

// laneTopicsFlag is the --topics list, nil when the flag is not given; given,
// it names at least one id and goes without --topic.
func laneTopicsFlag(fs *flag.FlagSet, topics, topic string) ([]string, error) {
	given := false
	fs.Visit(func(f *flag.Flag) { given = given || f.Name == "topics" })
	if !given {
		return nil, nil
	}
	if topic != "" {
		return nil, fmt.Errorf("lane: --topic and --topics are two reads; give one")
	}
	var out []string
	for _, t := range strings.Split(topics, ",") {
		if t = strings.TrimSpace(t); t != "" {
			out = append(out, t)
		}
	}
	if len(out) == 0 {
		return nil, fmt.Errorf("lane: --topics needs at least one id")
	}
	return out, nil
}
