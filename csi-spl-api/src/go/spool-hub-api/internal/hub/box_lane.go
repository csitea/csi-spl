package hub

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"slices"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// The fleet-wide lane map (CLE-77920, specs/058 G4): who owns what across
// every machine of a fleet. `git worktree list` sees one machine's lanes
// only, so the spawn path writes a row per agent here and every machine's
// collision check reads all of them. Lane frames ride a one-shot role=cli
// session:
//
//	lane_op put  - upsert the row of lane.agent_id (spawn: live, exit: done);
//	               its phase (rdb 0374, 0452, spec 206 R13) build | wait-gate | wait-review |
//	               wait-go | wait-land | landed (rdb 0400), none = keep the
//	               stored one
//	lane_op list - every row of the fleet, open first; a lane {"state": "live"}
//	               (or "done") lists that state's rows only (SPL-4630); live
//	               means open, so it lists the paused rows too, and
//	               {"state": "paused"} lists those only (spec 179 3.4)
//	lane_op archived - the live rows whose topic is archived (box_lane_archived.go)
//	lane_op archived_issues - one box's open rows whose issue is archived (box_lane_archived_issues.go)
//	lane_op paused - the live rows whose topic is paused (box_lane_paused.go)
//
// A put's topic given as an 8-hex short id is stored as the one topic of the
// tenant it starts, or "" when none or several do (spec 153 3.4): a short id
// is never stored, so it never reaches the lanes view as a link. A put by a
// box of the operator workspace whose short id starts no operator topic
// looks in every other workspace too (spec 153 v1.2 section 3.7): the one
// topic it starts there is the workspace the lane works for.
//
// A row is the agent <agent_id>@<agent_box> (the fleet naming rule).
// Who may: any box pinned in the tenant (the hello proved its key); the
// writing box is recorded from the session, never from the frame.

// LaneRow is one row on the wire, in both directions.
type LaneRow struct {
	AgentID  string   `json:"agent_id"`
	AgentBox string   `json:"agent_box"`
	Repo     string   `json:"repo"`
	Branch   string   `json:"branch"`
	Scope    string   `json:"scope"`
	Files    []string `json:"files"`
	Topic    string   `json:"topic"`
	IssueKey string   `json:"issue_key"` // rdb 0221, spec 153 3.4
	// OriginIssue is the issue the lane came from (rdb 0253, spec 153 3.12)
	OriginIssue string `json:"origin_issue"`
	State       string `json:"state"`      // live | done: a paused lane is live here (laneRow)
	LaneState   string `json:"lane_state"` // live | paused | done, as stored (rdb 0354)
	// Phase is build | wait-gate | wait-review | wait-go | wait-land | landed
	// (rdb 0374, 0400, 0452, spec 206 R13). A put without it keeps the stored
	// phase; a new row reads build.
	Phase string `json:"phase,omitempty"`
	// PhaseSince is when the row entered its phase, and PhaseAgeS how long
	// ago on the hub's clock (rdb 0452, SPL-8958); answers only, a put's is
	// ignored. PhaseAgeS is a pointer so a row 0 s into its phase still
	// carries phase_age_s 0 on the wire; both are absent when the row has
	// no phase_since (NULL: a row from before 0452, or one written by an
	// older hub, until a put changes its phase), never a made-up age.
	PhaseSince string `json:"phase_since,omitempty"`
	PhaseAgeS  *int64 `json:"phase_age_s,omitempty"`
	WriterBox  string `json:"writer_box,omitempty"`
	UpdatedAt  string `json:"updated_at,omitempty"`
	AgeS       int64  `json:"age_s"`
	// TopicArchivedAt is set on a lane_op archived answer only (SPL-3983).
	TopicArchivedAt string `json:"topic_archived_at,omitempty"`
	// The row's issue, on a lane_op archived_issues answer only (SPL-9613).
	IssueStatus     string `json:"issue_status,omitempty"`
	IssueArchivedAt string `json:"issue_archived_at,omitempty"`
	// The topic's pause and whether it holds the row's issue, on a lane_op
	// paused answer only (spec 179 3.3.2 step 1, box_lane_paused.go).
	TopicPausedAt    string `json:"topic_paused_at,omitempty"`
	TopicPausedBy    string `json:"topic_paused_by,omitempty"`
	TopicPauseReason string `json:"topic_pause_reason,omitempty"`
	IssueHeld        *bool  `json:"issue_held,omitempty"`
	// PauseStopAfterMin is the paused topic's workspace setting
	// pause_stop_after_min (store/pause_stop.go): the minutes after the pause
	// the box stops a lane still running. lane_op paused rows only.
	PauseStopAfterMin int `json:"pause_stop_after_min,omitempty"`
	// A free-up request on a topic that is not paused, on a lane_op paused
	// answer only (spec 186 7.1.9, box_lane_free.go): no topic_paused_at.
	TopicFreeAt    string `json:"topic_free_at,omitempty"`
	TopicFreeBy    string `json:"topic_free_by,omitempty"`
	TopicFreeScope string `json:"topic_free_scope,omitempty"`
}

// laneAnswer is the reply object.
type laneAnswer struct {
	Fleet string    `json:"fleet"`
	Lanes []LaneRow `json:"lanes"`
	// Topic and TopicArchivedAt answer a lane_op archived that names a topic
	// (SPL-4955): the full id it resolved to, and its stamp when it is archived.
	Topic           string `json:"topic,omitempty"`
	TopicArchivedAt string `json:"topic_archived_at,omitempty"`
	// TopicWorkspaces: the workspaces that hold that topic (SPL-10081).
	TopicWorkspaces []string `json:"topic_workspaces,omitempty"`
	// TopicPausedAt, TopicPausedBy and TopicPauseReason answer a lane_op
	// paused that names a topic (spec 179 5.2 rows 4-5): its pause, if any.
	TopicPausedAt    string `json:"topic_paused_at,omitempty"`
	TopicPausedBy    string `json:"topic_paused_by,omitempty"`
	TopicPauseReason string `json:"topic_pause_reason,omitempty"`
	// Topics answers a lane_op archived or paused that names topics (perf
	// round 24 row 01): one state per asked id, in the asked order.
	Topics []laneTopicState `json:"topics,omitempty"`
	// Next names the page after this one of a paged list (SPL-9286,
	// box_lane_page.go); none on the last page or an unpaged answer.
	Next string `json:"next,omitempty"`
}

// laneRow is l on the wire. Its state stays live|done for a paused lane:
// every box reader before rdb 0354 keeps a lane whose state is live (its
// worktree, its branch, its seat), so a paused one must not read as closed;
// lane_state carries the stored state (spec 179 3.4).
func laneRow(l store.FleetLane) LaneRow {
	state := l.State
	if store.LaneOpen(state) {
		state = store.LaneLive
	}
	r := LaneRow{AgentID: l.AgentID, AgentBox: l.AgentBox, Repo: l.Repo, Branch: l.Branch, Scope: l.Scope,
		Files: l.Files, Topic: l.Topic, IssueKey: l.IssueKey, OriginIssue: l.OriginIssue, State: state, LaneState: l.State,
		Phase: l.Phase, WriterBox: l.WriterBox, UpdatedAt: l.UpdatedAt.UTC().Format(time.RFC3339), AgeS: int64(l.Age.Seconds())}
	if !l.PhaseSince.IsZero() {
		r.PhaseSince = l.PhaseSince.UTC().Format(time.RFC3339)
		age := max(0, int64((l.Age + l.UpdatedAt.Sub(l.PhaseSince)).Seconds()))
		r.PhaseAgeS = &age
	}
	return r
}

// onLane answers a lane frame.
func (s *Server) onLane(ctx context.Context, x *session, f wire.Frame) {
	if isBoxStatsLaneOp(f.LaneOp) { // rdb 0117: the box load + memory history
		s.onBoxStatsLane(ctx, x, f)
		return
	}
	if isBoxBeatLaneOp(f.LaneOp) { // spec 102 10.2, rdb 0147: the box beat and its ack
		s.onBoxBeatLane(ctx, x, f)
		return
	}
	if isFleetLoadLaneOp(f.LaneOp) { // rdb 0118: the instance's fleet load target
		s.onFleetLoadLane(ctx, x, f)
		return
	}
	if isLifecycleLaneOp(f.LaneOp) { // spec 063: the lifecycle config + event log
		s.onLifecycleLane(ctx, x, f)
		return
	}
	if isMemoryLaneOp(f.LaneOp) { // spec 102 12: the shared memory
		s.onMemoryLane(ctx, x, f)
		return
	}
	if isAgentCapsLaneOp(f.LaneOp) { // spec 147 6.2, rdb 0212: the workspace's agent caps
		s.onAgentCapsLane(ctx, x, f)
		return
	}
	if isFleetTokensLaneOp(f.LaneOp) { // spec 140, rdb 0199: live token burn
		s.onFleetTokensLane(ctx, x, f)
		return
	}
	if isFileStreamsLaneOp(f.LaneOp) { // spec 160, rdb 0237: box file streams
		s.onFileStreamsLane(ctx, x, f)
		return
	}
	if isBoxPresenceLaneOp(f.LaneOp) { // SPL-5318: the box's own socket, the desk move's proof
		s.onBoxPresenceLane(ctx, x, f)
		return
	}
	if isBoxChannelPinsLaneOp(f.LaneOp) { // spec 164 4.3 (B4): a channel's box pins, read by the placer
		s.onBoxChannelPinsLane(ctx, x, f)
		return
	}
	if isAuthReplicaLaneOp(f.LaneOp) { // SPL-7854: the Auth Replicator, auth_replica.go
		s.onAuthReplicaLane(ctx, x, f)
		return
	}
	if isAgentInvitesDropLaneOp(f.LaneOp) { // SPL-6714: a retire drops the id's channel seats on its own box
		s.onAgentInvitesDropLane(ctx, x, f)
		return
	}
	id := f.MsgID
	if !uuidRe.MatchString(id) {
		x.fail(ctx, "", "bad_frame", http.StatusBadRequest, "a lane frame needs msg_id (a UUID) to pair the reply")
		return
	}
	out, ae := s.boxLane(ctx, x, f)
	if ae != nil {
		x.fail(ctx, id, ae.token, ae.status, ae.detail)
		return
	}
	raw, err := json.Marshal(out)
	if err != nil {
		x.fail(ctx, id, "internal", http.StatusInternalServerError, "reply does not encode")
		return
	}
	x.write(ctx, wire.Frame{Type: wire.TLane, MsgID: id, LaneOp: f.LaneOp, Fleet: f.Fleet, Lane: raw}) //nolint:errcheck
}

// boxLane checks the frame and writes or lists the rows.
func (s *Server) boxLane(ctx context.Context, x *session, f wire.Frame) (laneAnswer, *issueErr) {
	if !store.FleetNameRe.MatchString(f.Fleet) {
		return laneAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "fleet must be a lowercase slug ([a-z0-9-], up to 32)"}
	}
	now := s.o.Now()
	out := laneAnswer{Fleet: f.Fleet, Lanes: []LaneRow{}}
	switch f.LaneOp {
	case "put":
		var in LaneRow
		if err := json.Unmarshal(f.Lane, &in); err != nil {
			return laneAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "lane must be a lane row object"}
		}
		agent, ae := s.laneAgent(ctx, x.tenant, in)
		if ae != nil {
			return laneAnswer{}, ae
		}
		l := store.FleetLane{Fleet: f.Fleet, AgentID: agent, AgentBox: in.AgentBox, Repo: in.Repo, Branch: in.Branch,
			Scope: in.Scope, Files: in.Files, Topic: in.Topic, IssueKey: in.IssueKey, OriginIssue: in.OriginIssue, State: in.State, Phase: in.Phase}
		if why := store.CheckFleetLane(l); why != "" {
			return laneAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", why}
		}
		sent := l.Topic
		if l.Topic, ae = s.laneTopicPut(ctx, x.tenant, l); ae != nil {
			return laneAnswer{}, ae
		}
		got, err := s.putLane(ctx, x.tenant, l, x.box, now)
		if errors.Is(err, store.ErrLaneUnlinked) { // rdb 0264
			if sent != "" && l.Topic == "" {
				return laneAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "topic " + sent + " names no single discussion (rdb 0264: a lane needs one)"}
			}
			return laneAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", err.Error()}
		}
		if err != nil {
			s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Str("agent", l.AgentID).Msg("fleet lane store")
			return laneAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "lane map unavailable"}
		}
		s.o.Log.Info().Str("tenant", x.tenant).Str("box", x.box).Str("fleet", f.Fleet).Str("agent", got.AgentID).
			Str("agent_box", got.AgentBox).Str("state", got.State).Str("phase", got.Phase).Msg("fleet lane put")
		out.Lanes = append(out.Lanes, laneRow(got))
	case "list":
		q, ae := laneListQuery(f.Lane)
		if ae != nil {
			return laneAnswer{}, ae
		}
		ls, err := s.fleetLanesRead(ctx, x.tenant, f.Fleet, now)
		if err != nil {
			s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Msg("fleet lane list")
			return laneAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "lane map unavailable"}
		}
		for _, l := range ls {
			if laneListKeeps(q.State, l.State) {
				out.Lanes = append(out.Lanes, laneRow(l))
			}
		}
		if q.Page {
			out.Lanes, out.Next, ae = lanePage(out.Lanes, q.After, q.PageBytes)
		}
		return out, ae
	case "archived":
		return s.laneArchived(ctx, x, f, now)
	case "archived_issues": // SPL-9613, box_lane_archived_issues.go
		return s.laneArchivedIssues(ctx, x, f, now)
	case "paused": // spec 179 row B2, box_lane_paused.go
		return s.lanePaused(ctx, x, f, now)
	default:
		return laneAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "lane_op must be put, list, archived, archived_issues or paused"}
	}
	return out, nil
}

// fleetLanesRead is ListFleetLanes, read once more when the database
// connection broke while it ran (SPL-10388, as laneTopicPauseRead).
func (s *Server) fleetLanesRead(ctx context.Context, tenant, fleet string, now time.Time) ([]store.FleetLane, error) {
	return retryPureReadOnBrokenConn(ctx, func() ([]store.FleetLane, error) { return s.o.Store.ListFleetLanes(ctx, tenant, fleet, now) })
}

// laneListQuery is a list frame's lane object {state, page, after}; none
// lists every row in one answer. state is the state a list keeps, "" for
// every row. Done rows were 88 % of a fleet's read (SPL-4630, 603 KB on a
// slow link), so the map asks live; page answers at most lanePageBytes of
// rows and names the next (SPL-9286, box_lane_page.go).
func laneListQuery(raw json.RawMessage) (laneListReq, *issueErr) {
	var in laneListReq
	if len(raw) == 0 || string(raw) == "null" {
		return in, nil
	}
	if err := json.Unmarshal(raw, &in); err != nil {
		return in, &issueErr{http.StatusBadRequest, "bad_frame", "a list's lane must be an object {state, page, after}"}
	}
	if in.State != "" && in.State != store.LaneLive && in.State != store.LanePaused && in.State != store.LaneDone {
		return in, &issueErr{http.StatusBadRequest, "bad_frame", "a list's state must be live, paused or done"}
	}
	return in, nil
}

// laneAgent is the agent id a put stores: the edge rule (resolveAgent), except
// that a done write on a retired id keeps that id. Closing the row is the one
// write a retired id takes (SPL-4962), and its alias's row is another lane's.
func (s *Server) laneAgent(ctx context.Context, tenant string, in LaneRow) (string, *issueErr) {
	if in.State == "done" && agentid.Retired(in.AgentID) {
		return agentid.Normalize(in.AgentID), nil
	}
	return s.resolveAgent(ctx, tenant, in.AgentID, in.AgentBox)
}

// laneTopic is the topic a put stores: an 8-hex short id becomes the one
// topic of the tenant it starts, else (a put in the operator workspace) the
// one topic of any workspace it starts (laneTopicElsewhere); "" for none or
// two; a relay task's hash becomes the topic it is the hash of, else the
// version-5 uuid itself when it is a topic of another workspace (3.18:
// a customer workspace's topic ids can be version 5), else "" (laneTopicOfRelayHash: a
// hash is never stored); anything else as sent.
func (s *Server) laneTopic(ctx context.Context, tenant, topic string) (string, *issueErr) {
	if store.RelayTaskHashRe.MatchString(topic) {
		got, ae := s.laneTopicOfRelayHash(ctx, tenant, topic)
		if ae != nil || got != "" {
			return got, ae
		}
		return s.laneTopicIsElsewhere(ctx, tenant, topic)
	}
	if !store.TopicPrefixRe.MatchString(topic) {
		return topic, nil
	}
	d, ok := s.issueDiscussionStore()
	if !ok {
		return "", nil
	}
	ids, err := retryPureReadOnBrokenConn(ctx, func() ([]string, error) {
		own, err := d.TopicsByPrefix(ctx, tenant, topic, 2)
		if err != nil || len(own) > 0 {
			return own, err
		}
		return s.laneTopicElsewhere(ctx, d, tenant, topic)
	})
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("fleet lane topic prefix")
		return "", &issueErr{http.StatusInternalServerError, "internal", "lane map unavailable"}
	}
	if len(ids) != 1 {
		return "", nil
	}
	return ids[0], nil
}

// laneTopicPut is the topic a put of l stores: laneTopic, else the sent
// topic when the row of l's agent and box already stores exactly it. The hub
// took it when that row was opened (a version-5 topic of the operator's own
// workspace, opened by its 8 hex), so its close and its re-puts keep it
// instead of being refused as a relay hash (SPL-5080); a new row still
// needs laneTopic's answer (rdb 0264).
func (s *Server) laneTopicPut(ctx context.Context, tenant string, l store.FleetLane) (string, *issueErr) {
	got, ae := s.laneTopic(ctx, tenant, l.Topic)
	if ae != nil || got != "" || l.Topic == "" {
		return got, ae
	}
	rows, err := s.fleetLanesRead(ctx, tenant, l.Fleet, s.o.Now())
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("fleet lane kept topic")
		return "", &issueErr{http.StatusInternalServerError, "internal", "lane map unavailable"}
	}
	for _, r := range rows {
		if r.AgentID == l.AgentID && r.AgentBox == l.AgentBox && r.Topic == l.Topic {
			return l.Topic, nil
		}
	}
	return "", nil
}

// laneTopicIsElsewhere is topic when it is a topic of another non-archived
// workspace, each read in its own scope; "" otherwise, and always "" unless
// tenant is the operator workspace (as laneTopicElsewhere).
func (s *Server) laneTopicIsElsewhere(ctx context.Context, tenant, topic string) (string, *issueErr) {
	d, ok := s.issueDiscussionStore()
	op, err := s.operatorTenant(ctx)
	ws, listed := s.o.Store.(store.OperatorWorkspaces)
	if !ok || err != nil || op == "" || op != tenant || !listed {
		return "", nil
	}
	got, err := retryPureReadOnBrokenConn(ctx, func() (string, error) {
		all, err := ws.ListWorkspaces(ctx)
		for _, w := range all {
			if err != nil || w.ID == op || !w.ArchivedAt.IsZero() {
				continue
			}
			var ids []string
			if ids, err = d.TopicsByPrefix(ctx, w.ID, topic[:8], laneTopicPrefixScan); slices.Contains(ids, topic) {
				return topic, nil
			}
		}
		return "", err
	})
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("fleet lane topic elsewhere")
		return "", &issueErr{http.StatusInternalServerError, "internal", "lane map unavailable"}
	}
	return got, nil
}

// laneTopicPrefixScan caps the topics one 8-hex prefix lists per workspace
// when a full uuid is looked up (a prefix two topics share is rare).
const laneTopicPrefixScan = 16

// laneTopicElsewhere is up to two topics of the other workspaces (archived
// ones aside) that start with prefix, each read in its own workspace's
// scope; none unless tenant is the operator workspace, so a customer box
// never learns another workspace's topic id.
func (s *Server) laneTopicElsewhere(ctx context.Context, d store.IssueDiscussions, tenant, prefix string) ([]string, error) {
	op, err := s.operatorTenant(ctx)
	ws, listed := s.o.Store.(store.OperatorWorkspaces)
	if err != nil || op == "" || op != tenant || !listed {
		return nil, err
	}
	all, err := ws.ListWorkspaces(ctx)
	if err != nil {
		return nil, err
	}
	out := []string{}
	for _, w := range all {
		if len(out) > 1 {
			break
		}
		if w.ID == op || !w.ArchivedAt.IsZero() {
			continue
		}
		ids, err := d.TopicsByPrefix(ctx, w.ID, prefix, 2)
		if err != nil {
			return nil, err
		}
		out = append(out, ids...)
	}
	return out, nil
}
