package hub

import (
	"context"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// countDoorOpen is who may read a tail count (rsp_count, agent_count) of a
// task: a box that holds something of it (holds, the tail door), or, for an
// agent_count only, a box that may carry the topic's channel (SPL-8216).
//
// SPL-8216 (t1 457d4cd2, 2026-12-16): the desk's first-reply gate
// (spl-desk-lease-gate.func.sh, SPL-4444) asks the hub's agent count exactly
// when its own box tail holds no agent post, and a desk box that was never
// sent anything of the topic held nothing at all: the count read 0 although
// c-002 had answered there 5 times from another box, and the gate refused
// the routed seat. A box may post into a channel topic when the channel's
// box pins admit it, so it may also learn how many agents answered there.
// The door stays shut for a DM topic (no channel), a hidden channel, a
// channel whose agents do not hear (SPL-1684, SPL-2423), a channel pinned
// to other boxes (spec 164 5.3) and a topic in a private scope (spec 144).
// A store that cannot say so keeps it shut (fail closed), as the card door
// (boxMemberReadsCard) does.
func (s *Server) countDoorOpen(ctx context.Context, x *session, task string, holds, agentCount bool) bool {
	if holds {
		return true
	}
	if !agentCount {
		return false
	}
	ch, err := s.o.Store.TopicChannel(ctx, x.tenant, task)
	if err != nil {
		return false
	}
	ch = store.NormalizeChannel(ch)
	if ch == "" || store.ChannelHidden(ch) || !s.channelAgentsHear(ctx, x.tenant, ch) {
		return false
	}
	if allowed, err := s.channelBoxAllowed(ctx, x.tenant, ch, x.box); err != nil || !allowed {
		return false
	}
	ds, ok := s.o.Store.(store.DedicatedStore)
	if !ok {
		return false
	}
	private, err := ds.IsPrivateScope(ctx, x.tenant, store.ScopeTopic, task)
	return err == nil && !private
}
