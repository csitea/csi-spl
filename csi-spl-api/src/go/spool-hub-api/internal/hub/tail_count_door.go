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
	_, open := s.channelCarryDoor(ctx, x, task)
	return open
}

// channelCarryDoor is the topic's channel when x's box may carry it: a
// channel topic (not a DM), not a hidden channel, its agents hear, its box
// pins admit the box and the topic is not in a private scope. Shared by the
// agent_count door (SPL-8216) and the tail door (tailChannelDoor, SPL-7917).
func (s *Server) channelCarryDoor(ctx context.Context, x *session, task string) (string, bool) {
	ch, err := s.o.Store.TopicChannel(ctx, x.tenant, task)
	if err != nil {
		return "", false
	}
	ch = store.NormalizeChannel(ch)
	if ch == "" || store.ChannelHidden(ch) || !s.channelAgentsHear(ctx, x.tenant, ch) {
		return "", false
	}
	if allowed, err := s.channelBoxAllowed(ctx, x.tenant, ch, x.box); err != nil || !allowed {
		return "", false
	}
	ds, ok := s.o.Store.(store.DedicatedStore)
	if !ok {
		return "", false
	}
	private, err := ds.IsPrivateScope(ctx, x.tenant, store.ScopeTopic, task)
	return ch, err == nil && !private
}

// tailChannelDoor is the channel whose rows of task x's box may tail beyond
// what it holds (SPL-7917, owner HUM-10 msg f9449d18, option B: "A desk may
// read every non-private message of a topic in a channel where one of its
// agents is a seated member (role seats included)"), or "". It widens the
// CLE-34986 tail door for reads only: delivery, fan-out and the role-seat
// lease rule (spec 059 S5) are unchanged, so a role agent on a box that
// does not hold its lease still seats the box here. The store keeps a DM, a
// row of another channel and a private-scope row out (store.WithTailChannel).
func (s *Server) tailChannelDoor(ctx context.Context, x *session, task string) string {
	if x.box == WUIBox {
		return ""
	}
	ch, open := s.channelCarryDoor(ctx, x, task)
	if !open {
		return ""
	}
	members, err := s.o.Store.ChannelMembers(ctx, x.tenant, ch)
	if err != nil || len(members[x.box]) == 0 {
		return ""
	}
	return ch
}
