package hub

import (
	"context"
	"net/http"
	"slices"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// No queue row and no lane without a live discussion and an issue (spec 153
// 3.44, SPL-9351; owner HUM-10, t1 3830d600). The store and rdb 0429 refuse a
// row that lacks either link; this file judges what they cannot see: whether
// the discussion is one the hub holds, and not archived. Only a NEW queue row
// or lane is judged so. One that was there before the archive is never
// refused (its writer would retry for ever): the queue row is parked, as the
// archive parks it, and the lane keeps its row until it is closed.

// askUnlinkedToken is the refusal of a queue row without its links: final, a
// retry of the same call changes nothing.
const askUnlinkedToken = "ask_unlinked"

// topicLive reports whether the hub holds topic, in the scope's tenant or
// (for the operator workspace) another live one, and whether it is archived.
func (s *Server) topicLive(ctx context.Context, sc *laneScope, topic string) (held, archived bool, err error) {
	if !uuidRe.MatchString(topic) {
		return false, false, nil
	}
	at, err := s.laneTopicArchivedAt(ctx, sc, topic)
	if err != nil || !at.IsZero() {
		return err == nil, err == nil, err
	}
	d, ok := s.issueDiscussionStore()
	if !ok {
		return true, false, nil
	}
	others, err := sc.elsewhere(ctx)
	if err != nil {
		return false, false, err
	}
	for _, w := range append([]string{sc.tenant}, others...) {
		ids, err := d.TopicsByPrefix(ctx, w, topic[:8], laneTopicPrefixScan)
		if err != nil || slices.Contains(ids, topic) {
			return err == nil, false, err
		}
	}
	return false, false, nil
}

// topicNotLive says why topic can carry no new row, "" when it can.
func topicNotLive(topic string, held, archived bool) string {
	switch {
	case archived:
		return "its discussion " + topic + " is archived: name a live one"
	case !held:
		return "the hub holds no discussion " + topic + ": name a live one"
	}
	return ""
}

// askTopicGate runs before a pause or a queue op is applied. A pause of a
// declined row needs its topic paused (askPauseTopicGate); a row that was
// never in the queue enters it only on a live discussion.
func (s *Server) askTopicGate(ctx context.Context, x *session, f wire.Frame, askID string) *issueErr {
	if f.AskOp == store.AskPause {
		return s.askPauseTopicGate(ctx, x, f.Fleet, askID)
	}
	if f.AskOp != store.AskQueue {
		return nil
	}
	as, err := s.o.Store.ListFleetAsks(ctx, x.tenant, f.Fleet, "", false, s.o.Now())
	i := slices.IndexFunc(as, func(a store.FleetAsk) bool { return a.AskID == askID })
	if err == nil && (i < 0 || as[i].Discussion == "" || !as[i].EnqueuedAt.IsZero()) {
		return nil // the store answers: no such ask, no link, or a row back in line
	}
	var why string
	if err == nil {
		var held, archived bool
		held, archived, err = s.topicLive(ctx, &laneScope{s: s, tenant: x.tenant, fleet: f.Fleet}, as[i].Discussion)
		why = topicNotLive(as[i].Discussion, held, archived)
	}
	if err != nil {
		s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Str("ask", askID).Msg("fleet ask queue: discussion read")
		return &issueErr{http.StatusInternalServerError, "internal", "asks unavailable"}
	}
	if why != "" {
		return &issueErr{http.StatusConflict, askUnlinkedToken, "not queued: " + why}
	}
	return nil
}

// askUnlinked names the link a refused queue row lacks.
func askUnlinked(a store.FleetAsk, issueKey string) *issueErr {
	why := "an issue (issue_key)"
	if a.Discussion == "" {
		why = "a discussion (put the ask again with one)"
		if a.IssueKey == "" && issueKey == "" {
			why += " and an issue (issue_key)"
		}
	}
	return &issueErr{http.StatusConflict, askUnlinkedToken, "a queue row needs " + why + " (rdb 0429)"}
}

// askQueuedAnswer is the answer of a queue op: the row with its position, or
// parked (paused) when its discussion is archived. The read comes after the
// write, so an archive that ran in between is seen by one of the two.
func (s *Server) askQueuedAnswer(ctx context.Context, x *session, u store.AskUpdate, a store.FleetAsk) store.FleetAsk {
	_, archived, err := s.topicLive(ctx, &laneScope{s: s, tenant: x.tenant, fleet: u.Fleet}, a.Discussion)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("fleet", u.Fleet).Str("ask", a.AskID).Msg("fleet ask queue: archive read")
	}
	if archived {
		p, err := s.o.Store.UpdateFleetAsk(ctx, x.tenant, store.AskUpdate{Fleet: u.Fleet, AskID: a.AskID, Op: store.AskPause, By: u.By}, x.box, s.o.Now())
		if err == nil {
			s.o.Log.Info().Str("fleet", u.Fleet).Str("ask", a.AskID).Str("topic", a.Discussion).Msg("fleet ask parked: its discussion is archived")
			return p
		}
		s.o.Log.Warn().Err(err).Str("fleet", u.Fleet).Str("ask", a.AskID).Msg("fleet ask queue: not parked")
	}
	return s.askQueuePosition(ctx, x.tenant, u.Fleet, a)
}

// laneLinkGate refuses an open put of l that starts a lane on a discussion the
// hub does not hold or that is archived. A done write, a box row and a role
// seat pass, and so does a re-put of an open lane that stands on l's topic.
// An unknown link is the store's refusal (ErrLaneUnlinked).
func (s *Server) laneLinkGate(ctx context.Context, tenant string, l store.FleetLane) *issueErr {
	if l.State == store.LaneDone || store.LaneIsNotLane(l) || l.Topic == store.LaneUnknown {
		return nil
	}
	held, archived, err := s.topicLive(ctx, &laneScope{s: s, tenant: tenant, fleet: l.Fleet}, l.Topic)
	why := topicNotLive(l.Topic, held, archived)
	if err == nil && why != "" {
		var rows []store.FleetLane
		rows, err = s.o.Store.ListFleetLanes(ctx, tenant, l.Fleet, time.Time{})
		if slices.ContainsFunc(rows, func(r store.FleetLane) bool {
			return r.AgentID == l.AgentID && r.AgentBox == l.AgentBox && r.Topic == l.Topic && store.LaneOpen(r.State)
		}) {
			return nil
		}
	}
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Str("agent", l.AgentID).Msg("fleet lane put: discussion read")
		return &issueErr{http.StatusInternalServerError, "internal", "lane map unavailable"}
	}
	if why != "" {
		return &issueErr{http.StatusConflict, "lane_unlinked", "no lane without a live discussion: " + why}
	}
	return nil
}
