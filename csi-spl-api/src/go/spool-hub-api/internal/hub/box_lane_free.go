package hub

import (
	"context"
	"slices"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// lane_op paused, the free-up rows (spec 186 7.1.9, SPL-7064): a live lane
// whose topic is NOT paused but has a free-up request younger than
// topicFreeWindow (topic_free.go) is answered too, with topic_free_at,
// topic_free_by and topic_free_scope and no topic_paused_at. The box action
// do_spl_paused_seats_free frees it with the pause's own verdict and drain,
// and keeps no Resume row. The request is found as the pause is
// (laneTopicPause's walk): in the scope's tenant first, else, for a topic
// that tenant does not hold, in the other live workspaces. A read that
// fails answers no row: a doubt never stops a lane.

// laneFreeRow is l's row when its topic has a fresh free-up request. seen
// caches each topic's request (nil: none) for one answer.
func (s *Server) laneFreeRow(ctx context.Context, sc *laneScope, l store.FleetLane, now time.Time, seen map[string]*store.TopicFree) (LaneRow, bool) {
	f, ok := seen[l.Topic]
	if !ok {
		var err error
		if f, err = s.laneTopicFree(ctx, sc, l.Topic); err != nil {
			s.o.Log.Warn().Err(err).Str("fleet", sc.fleet).Str("topic", l.Topic).Msg("fleet lane topic free read")
		}
		seen[l.Topic] = f
	}
	if f == nil || now.Sub(f.RequestedAt) >= topicFreeWindow || f.RequestedAt.After(now.Add(time.Minute)) {
		return LaneRow{}, false
	}
	r := laneRow(l)
	r.TopicFreeAt, r.TopicFreeBy, r.TopicFreeScope = f.RequestedAt.UTC().Format(time.RFC3339), f.RequestedBy, f.Scope
	return r, true
}

// laneTopicFree is topic's last free-up request, nil for none: in the
// scope's tenant, else (the topic not one of its own) in the first other
// live workspace that holds one.
func (s *Server) laneTopicFree(ctx context.Context, sc *laneScope, topic string) (*store.TopicFree, error) {
	fs, ok := s.o.Store.(store.TopicFreeStore)
	if !ok {
		return nil, nil
	}
	f, found, err := fs.TopicFreeRequest(ctx, sc.tenant, topic)
	if err != nil || found {
		return ptrIf(f, found), err
	}
	if d, ok := s.issueDiscussionStore(); ok {
		own, err := d.TopicsByPrefix(ctx, sc.tenant, topic[:8], 2)
		if err != nil || slices.Contains(own, topic) {
			return nil, err
		}
	}
	others, err := sc.elsewhere(ctx)
	if err != nil {
		return nil, err
	}
	for _, w := range others {
		if f, found, err = fs.TopicFreeRequest(ctx, w, topic); err != nil || found {
			return ptrIf(f, found), err
		}
	}
	return nil, nil
}

// ptrIf is &f when found, else nil.
func ptrIf(f store.TopicFree, found bool) *store.TopicFree {
	if !found {
		return nil
	}
	return &f
}
