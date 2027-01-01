package hub

import (
	"context"
	"net/http"
	"slices"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// No queue row without a live discussion and an issue (spec 153 3.44,
// SPL-9351; owner HUM-10, t1 3830d600). The store refuses a row that lacks
// either link (store.ErrAskUnlinked); this file judges what the store cannot
// see. A NEW queue row on a discussion the hub holds nowhere is refused. A
// queue op on an archived discussion, new row or old, is parked (paused) as
// the archive parks a row in line, and the unarchive puts it back: the same
// end whether the archive came just before or just after the op.

// askUnlinkedToken is the refusal of a queue row without its links: final, a
// retry of the same call changes nothing.
const askUnlinkedToken = "ask_unlinked"

// askUnlinked names the link a refused queue row lacks.
func askUnlinked(a store.FleetAsk, issueKey string) *issueErr {
	why := "an issue (issue_key)"
	if a.Discussion == "" {
		why = "a discussion (put the ask again with one)"
		if a.IssueKey == "" && issueKey == "" {
			why += " and an issue (issue_key)"
		}
	}
	return &issueErr{http.StatusConflict, askUnlinkedToken, "a queue row needs " + why}
}

// askTopicGate runs before a pause or a queue op is applied. A pause of a
// declined row needs its topic paused (askPauseTopicGate); a row that was
// never in the queue enters it only on a discussion the hub holds.
func (s *Server) askTopicGate(ctx context.Context, x *session, f wire.Frame, askID string) *issueErr {
	if f.AskOp == store.AskPause {
		return s.askPauseTopicGate(ctx, x, f.Fleet, askID)
	}
	if f.AskOp != store.AskQueue {
		return nil
	}
	as, err := s.o.Store.ListFleetAsks(ctx, x.tenant, f.Fleet, "", false, s.o.Now())
	if err != nil {
		s.o.Log.Error().Err(err).Str("fleet", f.Fleet).Str("ask", askID).Msg("fleet ask queue: read")
		return &issueErr{http.StatusInternalServerError, "internal", "asks unavailable"}
	}
	i := slices.IndexFunc(as, func(a store.FleetAsk) bool { return a.AskID == askID })
	if i < 0 || as[i].Discussion == "" || !as[i].EnqueuedAt.IsZero() {
		return nil // the store answers: no such ask, no link, or a row back in line
	}
	held, ae := s.topicHeld(ctx, x.tenant, as[i].Discussion)
	if ae == nil && !held {
		ae = &issueErr{http.StatusConflict, askUnlinkedToken, "not queued: the hub holds no discussion " + as[i].Discussion + ": name a live one"}
	}
	return ae
}

// topicHeld reports whether topic is a topic of tenant or, when tenant is the
// operator workspace, of another live workspace (laneTopicIsElsewhere). It
// answers held or not, nothing of the workspace or the topic.
func (s *Server) topicHeld(ctx context.Context, tenant, topic string) (bool, *issueErr) {
	d, ok := s.issueDiscussionStore()
	if !ok {
		return true, nil // no topic index to judge by: the store's link check only
	}
	own, err := d.TopicsByPrefix(ctx, tenant, topic[:8], laneTopicPrefixScan)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("fleet ask queue: topic read")
		return false, &issueErr{http.StatusInternalServerError, "internal", "asks unavailable"}
	}
	if slices.Contains(own, topic) {
		return true, nil
	}
	other, ae := s.laneTopicIsElsewhere(ctx, tenant, topic)
	return other != "", ae
}

// askQueuedAnswer answers a queue op that left the row queued: with its
// position, or parked when its discussion is archived. The archive is read
// after the write: an archive before the read is seen here, one after it
// parks the row itself (archiveTopicAsks), so the row ends parked either way.
func (s *Server) askQueuedAnswer(ctx context.Context, x *session, fleet string, a store.FleetAsk) AskRow {
	if why := s.askParkArchived(ctx, x, fleet, a); why != "" {
		a.State = "paused"
		r := askRow(a)
		r.Parked = why
		return r
	}
	return askRow(s.askQueuePosition(ctx, x.tenant, fleet, a))
}

// askParkArchived parks the rows of a's discussion when it is archived, with
// the archive's own write (pauseTopicAsks: the operator workspace's queued
// rows, which the unarchive puts back), and says why; "" = not parked. A row
// of another workspace is left as the archive leaves it.
func (s *Server) askParkArchived(ctx context.Context, x *session, fleet string, a store.FleetAsk) string {
	ps, ok := s.o.Store.(store.TopicPauseStore)
	if !ok || a.Discussion == "" {
		return ""
	}
	op, err := s.operatorTenant(ctx)
	if err != nil || op == "" || op != x.tenant {
		return ""
	}
	at, err := s.laneTopicArchivedAt(ctx, &laneScope{s: s, tenant: x.tenant, fleet: fleet}, a.Discussion)
	if err != nil || at.IsZero() {
		if err != nil {
			s.o.Log.Warn().Err(err).Str("fleet", fleet).Str("ask", a.AskID).Msg("fleet ask queue: archive read")
		}
		return ""
	}
	n, err := ps.PauseTopicAsks(ctx, op, a.Discussion, s.o.Now().UTC(), true)
	if err != nil || n == 0 {
		s.o.Log.Warn().Err(err).Int("asks", n).Str("fleet", fleet).Str("ask", a.AskID).Msg("fleet ask queue: not parked")
		return ""
	}
	s.o.Log.Info().Str("fleet", fleet).Str("ask", a.AskID).Str("topic", a.Discussion).Int("asks", n).Msg("fleet ask parked: its discussion is archived")
	return "its discussion " + a.Discussion + " is archived: parked until it is unarchived"
}
