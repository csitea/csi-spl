package hub

import (
	"context"
	"errors"
	"io"
	"net/http"
	"slices"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/jackc/pgx/v5/pgconn"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// lane_op paused (spec 179 3.3.2 step 1, 7.1, row B2): the live lanes of the
// fleet whose topic is paused, read only. The box action
// do_spl_paused_seats_free (row B5) stops each one it hosts at a safe point.
// It also answers the live lanes of a topic that is not paused but has a
// young Free up resources / Close lane request (spec 186 7.1.9,
// box_lane_free.go), with topic_free_* fields and no topic_paused_at.
// It is lane_op archived's twin (box_lane_archived.go):
//   - the frame's lane object may name agent_box: only that box's rows;
//   - a row's topic is read in the session's tenant first and, for a box of
//     the operator workspace and a topic that tenant does not hold, in the
//     other live workspaces (a t1 lane working for a csi-rel discussion);
//   - each row carries topic_paused_at, topic_paused_by, topic_pause_reason
//     and issue_held: the row's issue is one the pause put on hold, so the
//     hub owns its status until Resume and the box writes nothing to it;
//   - each row carries pause_stop_after_min, the paused topic's workspace
//     setting (store.PauseStopKey; its default when the read fails): the
//     minutes after the pause the box stops a lane still running;
//   - a live, unknown or non-uuid topic answers nothing, so a doubt never
//     stops a lane.
// Or the lane object names topic (a full or short id, as the put resolves
// it, laneTopic): no rows, only that topic's pause, for the enqueue and the
// placer (spec 179 5.2 rows 4-5); none or two topics answer no pause. Or it
// names topics: each one's pause in one frame, as archived's topics read.
//
// issue_held reads the pause's own effect, not its row: the issue is in the
// paused topic's workspace, links the topic (issue_discussions) and is
// onhold. One that was onhold before the pause reads held too; for the box
// that is the same outcome, as the lane end would write the status it
// already has (spec 179 3.3.2 "belt and braces").

// lanePause is a topic's pause and the workspace that holds it.
type lanePause struct {
	tenant string
	p      store.TopicPause
}

// lanePaused answers the live lanes whose topic is paused.
func (s *Server) lanePaused(ctx context.Context, x *session, f wire.Frame, now time.Time) (laneAnswer, *issueErr) {
	want, ae := laneWant(f)
	if ae != nil {
		return laneAnswer{}, ae
	}
	sc := &laneScope{s: s, tenant: x.tenant, fleet: f.Fleet}
	if want.Topics != nil {
		return s.laneTopicsAnswer(ctx, sc, want, s.laneTopicPausedState)
	}
	if want.Topic != "" {
		return s.laneOneTopicPaused(ctx, sc, want.Topic)
	}
	ls, err := s.o.Store.ListFleetLanes(ctx, x.tenant, f.Fleet, now)
	if err != nil {
		s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Msg("fleet lane paused list")
		return laneAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "lane map unavailable"}
	}
	out := laneAnswer{Fleet: f.Fleet, Lanes: []LaneRow{}}
	seen, freeSeen := map[string]lanePause{}, map[string]*store.TopicFree{}
	stopAfter := map[string]int{}
	for _, l := range ls {
		if !store.LaneOpen(l.State) || !uuidRe.MatchString(l.Topic) || (want.AgentBox != "" && l.AgentBox != want.AgentBox) {
			continue
		}
		lp, ok := seen[l.Topic]
		if !ok {
			if lp, err = s.laneTopicPauseRead(ctx, sc, l.Topic); err != nil {
				s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Msg("fleet lane topic pause read")
				return laneAnswer{}, &issueErr{http.StatusInternalServerError, "internal", "lane map unavailable"}
			}
			seen[l.Topic] = lp
		}
		if !lp.p.Paused() {
			if r, ok := s.laneFreeRow(ctx, sc, l, now, freeSeen); ok {
				out.Lanes = append(out.Lanes, r)
			}
			continue
		}
		r := laneRow(l)
		r.TopicPausedAt, r.TopicPausedBy, r.TopicPauseReason = lp.p.PausedAt.UTC().Format(time.RFC3339), lp.p.PausedBy, lp.p.Reason
		held := s.laneIssueHeld(ctx, lp, l.Topic, l.IssueKey)
		r.IssueHeld = &held
		r.PauseStopAfterMin = s.lanePauseStopAfter(ctx, stopAfter, lp.tenant)
		out.Lanes = append(out.Lanes, r)
	}
	return out, nil
}

// lanePauseStopAfter is tenant's pause_stop_after_min, read once per answer
// (memo). A tenant that cannot be read answers the default, so the box still
// stops the lane, at 17 minutes.
func (s *Server) lanePauseStopAfter(ctx context.Context, memo map[string]int, tenant string) int {
	if n, ok := memo[tenant]; ok {
		return n
	}
	n := store.PauseStopMinutesDefault
	if t, err := s.o.Store.GetTenant(ctx, tenant); err == nil {
		n = t.Settings.Int(store.PauseStopKey)
	}
	memo[tenant] = n
	return n
}

// laneOneTopicPaused answers the pause of one topic, none when it is live or
// names no single topic.
func (s *Server) laneOneTopicPaused(ctx context.Context, sc *laneScope, topic string) (laneAnswer, *issueErr) {
	st, ae := s.laneTopicPausedState(ctx, sc, topic)
	if ae != nil {
		return laneAnswer{}, ae
	}
	return laneAnswer{Fleet: sc.fleet, Lanes: []LaneRow{}, Topic: st.Full,
		TopicPausedAt: st.TopicPausedAt, TopicPausedBy: st.TopicPausedBy, TopicPauseReason: st.TopicPauseReason}, nil
}

// laneTopicPausedState is one topic's pause answer, the one code of the topic
// and the topics read: the full id it resolves to ("" for none or two) and
// its pause, if any.
func (s *Server) laneTopicPausedState(ctx context.Context, sc *laneScope, topic string) (laneTopicState, *issueErr) {
	full, ae := s.laneTopic(ctx, sc.tenant, topic)
	if ae != nil {
		return laneTopicState{}, ae
	}
	if !uuidRe.MatchString(full) {
		return laneTopicState{Topic: topic}, nil
	}
	lp, err := s.laneTopicPauseRead(ctx, sc, full)
	if err != nil {
		s.o.Log.Error().Err(err).Str("fleet", sc.fleet).Msg("fleet topic pause read")
		return laneTopicState{}, &issueErr{http.StatusInternalServerError, "internal", "lane map unavailable"}
	}
	st := laneTopicState{Topic: topic, Full: full}
	if lp.p.Paused() {
		st.TopicPausedAt, st.TopicPausedBy, st.TopicPauseReason = lp.p.PausedAt.UTC().Format(time.RFC3339), lp.p.PausedBy, lp.p.Reason
	}
	return st, nil
}

// laneTopicPauseRead is laneTopicPause, read once more when the database
// connection broke while it ran (SPL-9388: prd 2026-12-24, `unexpected EOF`
// as the instance dropped connections, and the box got 500).
func (s *Server) laneTopicPauseRead(ctx context.Context, sc *laneScope, topic string) (lanePause, error) {
	return retryPureReadOnBrokenConn(ctx, func() (lanePause, error) { return s.laneTopicPause(ctx, sc, topic) })
}

// retryPureReadOnBrokenConn runs read, and once more when its connection
// broke (connBroke) and ctx has not ended. ONLY for a read with no side
// effect: unlike retryRead (relay_loops.go) it retries an error that may have
// reached the server, so a write passed here could run twice.
func retryPureReadOnBrokenConn[T any](ctx context.Context, read func() (T, error)) (T, error) {
	v, err := read()
	if err != nil && ctx.Err() == nil && connBroke(err) {
		return read()
	}
	return v, err
}

// connBroke: err is the connection failing, not an answer of the database
// (a SQL error) or the caller's context ending.
func connBroke(err error) bool {
	var pe *pgconn.PgError
	if errors.As(err, &pe) || errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded) {
		return false
	}
	return pgconn.SafeToRetry(err) || errors.Is(err, io.ErrUnexpectedEOF) || errors.Is(err, io.EOF) ||
		errors.Is(err, syscall.ECONNRESET) || errors.Is(err, syscall.EPIPE)
}

// laneTopicPause is topic's pause, none for a live or unknown topic: in the
// scope's tenant, else (the tenant the operator workspace, and the topic not
// one of its own) in the first other live workspace that paused it
// (laneTopicArchivedAt's walk).
func (s *Server) laneTopicPause(ctx context.Context, sc *laneScope, topic string) (lanePause, error) {
	ps, ok := s.o.Store.(store.TopicPauseStore)
	if !ok {
		return lanePause{}, nil
	}
	p, paused, err := ps.AnyTopicPaused(ctx, sc.tenant, topic)
	if err != nil || paused {
		return lanePause{sc.tenant, p}, err
	}
	if d, ok := s.issueDiscussionStore(); ok {
		own, err := d.TopicsByPrefix(ctx, sc.tenant, topic[:8], 2)
		if err != nil || slices.Contains(own, topic) {
			return lanePause{}, err
		}
	}
	others, err := sc.elsewhere(ctx)
	if err != nil {
		return lanePause{}, err
	}
	for _, w := range others {
		if p, paused, err = ps.AnyTopicPaused(ctx, w, topic); err != nil || paused {
			return lanePause{w, p}, err
		}
	}
	return lanePause{}, nil
}

// laneIssueHeld: key is an issue of the paused topic's workspace that links
// the topic and is onhold. A read that fails answers false: the box then
// ends the issue itself, the status the pause would have set.
func (s *Server) laneIssueHeld(ctx context.Context, lp lanePause, topic, key string) bool {
	is, ie := s.issueStore()
	if ie != nil || key == "" {
		return false
	}
	prefix, err := is.IssuePrefix(ctx, lp.tenant)
	if err != nil {
		return false
	}
	n, ok := issueNumberOfKey(prefix, key)
	if !ok {
		return false
	}
	nums, err := is.IssueNumbersByDiscussion(ctx, lp.tenant, topic)
	if err != nil || !slices.Contains(nums, n) {
		return false
	}
	i, err := is.GetIssue(ctx, lp.tenant, n)
	return err == nil && i.Status == store.IssueOnHold
}

// issueNumberOfKey is the number of key, an issue key <prefix>-<n> of the
// workspace whose prefix is prefix (any case).
func issueNumberOfKey(prefix, key string) (int, bool) {
	p, num, ok := strings.Cut(key, "-")
	if !ok || !strings.EqualFold(p, prefix) {
		return 0, false
	}
	n, err := strconv.Atoi(num)
	return n, err == nil && n > 0
}
