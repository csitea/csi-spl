package hub

import (
	"context"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// relinkAsks moves the queue rows of tenant's topic from whose issue is one
// of keys to its topic to, in the operator workspace (spec 153 3.45), and
// answers their ask ids. They keep their place, and wait outside the queue
// while to is paused. A topic of another workspace never moves the rows of
// the operator's own topic with the same id. A failure is logged and answers
// none: the issues are moved already.
func (s *Server) relinkAsks(ctx context.Context, tenant, from, to string, keys []string) []string {
	rl, ok := s.o.Store.(store.FleetAskRelinker)
	d, okD := s.issueDiscussionStore()
	ps, okP := s.o.Store.(store.TopicPauseStore)
	op, err := s.operatorTenant(ctx)
	if !ok || !okD || !okP || err != nil || op == "" || len(keys) == 0 {
		return nil
	}
	if op != tenant {
		own, err := d.DiscussionStates(ctx, op, []string{from})
		if err != nil || own[from].State != store.DiscussionGone {
			return nil
		}
	}
	_, paused, err := ps.AnyTopicPaused(ctx, tenant, to)
	var ids []string
	if err == nil {
		ids, err = rl.RelinkTopicAsks(ctx, store.AskRelink{AskTenant: op, From: from, To: to, IssueKeys: keys, Paused: paused, At: s.o.Now()})
	}
	if err != nil {
		s.o.Log.Error().Err(err).Str("from", from).Str("to", to).Msg("queue rows not linked to the new discussion")
		return nil
	}
	if len(ids) > 0 {
		s.o.Log.Info().Str("from", from).Str("to", to).Int("asks", len(ids)).Msg("queue rows linked to the new discussion")
	}
	return ids
}
