package hub

import (
	"context"
	"encoding/json"
	"net/http"
	"slices"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// lane_op archived (SPL-3983; owner HUM-10, 2026-10-27: "the discusoin has
// been archieved -> the agents should be killed / freed"): the live lanes of
// the fleet whose topic is archived, read only. The box action
// do_spl_archived_seats_free frees each one it hosts, by code.
//
// The frame's lane object may name agent_box: only that box's rows answer.
// A row's topic is the uuid the put stored (laneTopic). It is read in the
// session's tenant first; for a box of the operator workspace, a topic that
// tenant does not hold is read in the other workspaces, as the put found it
// (laneTopicElsewhere). Each answered row carries topic_archived_at, the
// stamp that hides the topic from every list (store.TopicArchived). A live,
// deleted or non-uuid topic answers nothing, so a doubt never frees a lane.
//
// The frame's lane object may name topic instead (SPL-4955; owner HUM-10, msg
// 51465f86): no rows, only that topic's stamp in the answer, so the placer can
// refuse a queued row of an archived discussion. A full id or a short id the
// put would resolve (laneTopic); none or two answers no stamp, so a doubt
// never drops a row. That answer also names the workspaces that hold the topic
// (topic_workspaces, laneTopicWorkspaces).
//
// Or the lane object names topics (perf round 24 row 01, SPL-7016): 1 to
// laneTopicsMax ids, full or short. One frame answers every one of them, in
// the asked order, each through the code the one-topic read runs
// (laneTopicArchivedState), so a pass over a queue asks the hub once, not
// once per topic. What every id reads alike (the operator workspace, the
// workspace list) is read once per frame (laneScope).

// laneTopicsMax caps the ids of one topics read.
const laneTopicsMax = 200

// laneStateWant is the lane object of a lane_op archived or paused frame.
type laneStateWant struct {
	AgentBox string    `json:"agent_box"`
	Topic    string    `json:"topic"`
	Topics   *[]string `json:"topics"`
}

// laneTopicState is one asked id of a topics read: the id as asked, the full
// id it resolved to ("" for none or two) and that op's stamp, as the
// one-topic read answers it.
type laneTopicState struct {
	Topic            string `json:"topic"`
	Full             string `json:"full"`
	TopicArchivedAt  string `json:"topic_archived_at,omitempty"`
	TopicPausedAt    string `json:"topic_paused_at,omitempty"`
	TopicPausedBy    string `json:"topic_paused_by,omitempty"`
	TopicPauseReason string `json:"topic_pause_reason,omitempty"`
}

// laneScope is what every topic of one frame reads alike: the session's
// tenant and, read on first need and kept for the frame, the other live
// workspaces a topic the tenant does not hold is looked for in.
type laneScope struct {
	s      *Server
	tenant string
	fleet  string
	read   bool
	others []string
	all    []string // others and the archived ones (box_lane_archived_issues.go)
	err    error
}

// elsewhere is the live workspaces besides the tenant, none unless the
// tenant is the operator workspace. A list that failed on a broken connection
// is not kept, so the second try of retryPureReadOnBrokenConn reads it again;
// any other error is kept for the frame.
func (sc *laneScope) elsewhere(ctx context.Context) ([]string, error) {
	if sc.read {
		return sc.others, sc.err
	}
	sc.read, sc.err = true, nil
	op, err := sc.s.operatorTenant(ctx)
	ws, listed := sc.s.o.Store.(store.OperatorWorkspaces)
	if err != nil || op == "" || op != sc.tenant || !listed {
		sc.read, sc.err = !connBroke(err), err
		return nil, err
	}
	all, err := ws.ListWorkspaces(ctx)
	if err != nil {
		sc.read, sc.err = !connBroke(err), err
		return nil, err
	}
	for _, w := range all {
		if w.ID != op {
			sc.all = append(sc.all, w.ID)
		}
		if w.ID != op && w.ArchivedAt.IsZero() {
			sc.others = append(sc.others, w.ID)
		}
	}
	return sc.others, nil
}

// laneWant reads the lane object of a lane_op archived or paused frame.
func laneWant(f wire.Frame) (laneStateWant, *issueErr) {
	var want laneStateWant
	if len(f.Lane) > 0 && string(f.Lane) != "null" {
		if err := json.Unmarshal(f.Lane, &want); err != nil {
			return want, &issueErr{http.StatusBadRequest, "bad_frame", "lane must be an object, e.g. {\"agent_box\": \"<box>\"}"}
		}
	}
	return want, nil
}

// laneTopicsAnswer answers a topics read: one state per asked id, in the
// asked order, each from one, the op's one-topic code. The frame is checked
// before any read; an id that is neither a uuid nor 8 hex resolves to no
// topic, so it answers full "" without one.
func (s *Server) laneTopicsAnswer(ctx context.Context, sc *laneScope, want laneStateWant,
	one func(context.Context, *laneScope, string) (laneTopicState, *issueErr)) (laneAnswer, *issueErr) {
	ids := *want.Topics
	if want.Topic != "" {
		return laneAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "lane: give topic or topics, not both"}
	}
	if len(ids) == 0 || len(ids) > laneTopicsMax {
		return laneAnswer{}, &issueErr{http.StatusBadRequest, "bad_frame", "lane: topics must name 1 to 200 ids"}
	}
	out := laneAnswer{Fleet: sc.fleet, Lanes: []LaneRow{}, Topics: make([]laneTopicState, 0, len(ids))}
	for _, id := range ids {
		st := laneTopicState{Topic: id}
		if uuidRe.MatchString(id) || store.TopicPrefixRe.MatchString(id) {
			var ae *issueErr
			if st, ae = one(ctx, sc, id); ae != nil {
				return laneAnswer{}, ae
			}
		}
		out.Topics = append(out.Topics, st)
	}
	return out, nil
}

// laneArchived answers the live lanes whose topic is archived.
func (s *Server) laneArchived(ctx context.Context, x *session, f wire.Frame, now time.Time) (laneAnswer, *issueErr) {
	want, ae := laneWant(f)
	if ae != nil {
		return laneAnswer{}, ae
	}
	sc := &laneScope{s: s, tenant: x.tenant, fleet: f.Fleet}
	if want.Topics != nil {
		return s.laneTopicsAnswer(ctx, sc, want, s.laneTopicArchivedState)
	}
	if want.Topic != "" {
		return s.laneOneTopicArchived(ctx, sc, want.Topic)
	}
	ls, err := s.o.Store.ListFleetLanes(ctx, x.tenant, f.Fleet, now)
	if err != nil {
		s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Msg("fleet lane archived list")
		return laneAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "lane map unavailable"}
	}
	out := laneAnswer{Fleet: f.Fleet, Lanes: []LaneRow{}}
	stamp := map[string]time.Time{}
	for _, l := range ls {
		if !store.LaneOpen(l.State) || !uuidRe.MatchString(l.Topic) || (want.AgentBox != "" && l.AgentBox != want.AgentBox) {
			continue
		}
		at, seen := stamp[l.Topic]
		if !seen {
			if at, err = s.laneTopicArchivedRead(ctx, sc, l.Topic); err != nil {
				s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Msg("fleet lane topic archive read")
				return laneAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "lane map unavailable"}
			}
			stamp[l.Topic] = at
		}
		if at.IsZero() {
			continue
		}
		r := laneRow(l)
		r.TopicArchivedAt = at.UTC().Format(time.RFC3339)
		out.Lanes = append(out.Lanes, r)
	}
	return out, nil
}

// laneOneTopicArchived answers the stamp of one topic, none when it is live or
// names no single topic.
func (s *Server) laneOneTopicArchived(ctx context.Context, sc *laneScope, topic string) (laneAnswer, *issueErr) {
	st, ae := s.laneTopicArchivedState(ctx, sc, topic)
	if ae != nil {
		return laneAnswer{}, ae
	}
	ws, err := retryPureReadOnBrokenConn(ctx, func() ([]string, error) { return s.laneTopicWorkspaces(ctx, sc, st.Full) })
	if err != nil {
		s.o.Log.Error().Err(err).Str("fleet", sc.fleet).Msg("fleet topic workspaces read")
		return laneAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "lane map unavailable"}
	}
	return laneAnswer{Fleet: sc.fleet, Lanes: []LaneRow{}, Topic: st.Full, TopicArchivedAt: st.TopicArchivedAt, TopicWorkspaces: ws}, nil
}

// laneTopicWorkspaces names every workspace that holds topic (a full id), for
// a box that may not run some workspace's lanes and has no desk that sees the
// topic (SPL-10081): the slugs only, never a word of the topic. Any row counts
// in another workspace, an archived one included; the operator workspace
// counts only as a channel topic (its root's channel, else its first row's, as
// channelOf), since agents relay there on other workspaces' topic ids. None unless the session is in the operator
// workspace; one failed read fails the answer, so no name is ever missing.
func (s *Server) laneTopicWorkspaces(ctx context.Context, sc *laneScope, topic string) ([]string, error) {
	d, ok := s.issueDiscussionStore()
	op, err := s.operatorTenant(ctx)
	if _, listed := s.o.Store.(store.OperatorWorkspaces); err != nil || !ok || !listed || op == "" || op != sc.tenant || !uuidRe.MatchString(topic) {
		return nil, err
	}
	if _, err := sc.elsewhere(ctx); err != nil {
		return nil, err
	}
	ch, err := s.o.Store.TopicChannel(ctx, op, topic)
	if err == nil && ch == "" {
		ch, err = s.o.Store.TaskFirstChannel(ctx, op, topic)
	}
	if err != nil {
		return nil, err
	}
	var out []string
	if ch != "" {
		out = append(out, op)
	}
	for _, w := range sc.all {
		st, err := d.DiscussionStates(ctx, w, []string{topic})
		if err != nil {
			return nil, err
		}
		if got := st[topic].State; got != "" && got != store.DiscussionGone {
			out = append(out, w)
		}
	}
	return out, nil
}

// laneTopicArchivedState is one topic's archive answer, the one code of the
// topic and the topics read: the full id it resolves to ("" for none or two)
// and its stamp when it is archived.
func (s *Server) laneTopicArchivedState(ctx context.Context, sc *laneScope, topic string) (laneTopicState, *issueErr) {
	full, ae := s.laneTopic(ctx, sc.tenant, topic)
	if ae != nil {
		return laneTopicState{}, ae
	}
	if !uuidRe.MatchString(full) {
		return laneTopicState{Topic: topic}, nil
	}
	at, err := s.laneTopicArchivedRead(ctx, sc, full)
	if err != nil {
		s.o.Log.Error().Err(err).Str("fleet", sc.fleet).Msg("fleet topic archive read")
		return laneTopicState{}, &issueErr{http.StatusInternalServerError, "internal", "lane map unavailable"}
	}
	st := laneTopicState{Topic: topic, Full: full}
	if !at.IsZero() {
		st.TopicArchivedAt = at.UTC().Format(time.RFC3339)
	}
	return st, nil
}

// laneTopicArchivedRead is laneTopicArchivedAt, read once more when the
// database connection broke while it ran (SPL-10386, as laneTopicPauseRead).
func (s *Server) laneTopicArchivedRead(ctx context.Context, sc *laneScope, topic string) (time.Time, error) {
	return retryPureReadOnBrokenConn(ctx, func() (time.Time, error) { return s.laneTopicArchivedAt(ctx, sc, topic) })
}

// laneTopicArchivedAt is topic's archive stamp, zero for a live or unknown
// topic: in the scope's tenant, else (the tenant the operator workspace, and
// the topic not one of its own) in the first other live workspace that
// archived it.
func (s *Server) laneTopicArchivedAt(ctx context.Context, sc *laneScope, topic string) (time.Time, error) {
	at, _, err := s.o.Store.TopicArchived(ctx, sc.tenant, topic, s.o.LobbyTaskID)
	if err != nil || !at.IsZero() {
		return at, err
	}
	if d, ok := s.issueDiscussionStore(); ok {
		own, err := d.TopicsByPrefix(ctx, sc.tenant, topic[:8], 2)
		if err != nil || slices.Contains(own, topic) {
			return time.Time{}, err
		}
	}
	others, err := sc.elsewhere(ctx)
	if err != nil {
		return time.Time{}, err
	}
	for _, w := range others {
		if at, _, err = s.o.Store.TopicArchived(ctx, w, topic, s.o.LobbyTaskID); err != nil || !at.IsZero() {
			return at, err
		}
	}
	return time.Time{}, nil
}
