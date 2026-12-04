package hub

import (
	"context"
	"errors"
	"net/http"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The join token seats the agent in its channels (spec 073 4.10, SPL-7289).
// The Connect-an-agent panel mints a token bound to a box id, an agent id
// and the channels the admin picked; the redeem that pins the box adds that
// agent on that box to each channel, as "Add to #lobby" does, so nobody has
// to press it afterwards. Nothing new is on the box: the token is the one
// secret, and no admin key is needed there.

// joinChannelsMax caps a token's channels (rdb 0355 CHECK).
const joinChannelsMax = 20

// joinSeatCheck validates the agent_id / channels half of a mint body and
// normalises it in place; false = it already answered 400 or 500. The minter
// must be allowed to add an agent to every channel by the rules of
// POST /v1/channels/{channel}/agents: channels.edit, the read door, and the
// owner or open-invite rule.
func (s *Server) joinSeatCheck(w http.ResponseWriter, r *http.Request, tenant string, a rbac.Access, in *joinMintBody) bool {
	if in.AgentID == "" && len(in.Channels) == 0 {
		return true
	}
	switch {
	case in.AgentID != "" && !isAgentID(in.AgentID):
		writeErr(w, http.StatusBadRequest, "bad_request", "agent_id is not an agent id")
		return false
	case len(in.Channels) > joinChannelsMax:
		writeErr(w, http.StatusBadRequest, "bad_request", "at most 20 channels")
		return false
	case len(in.Channels) > 0 && (in.AgentID == "" || in.BoxID == ""):
		writeErr(w, http.StatusBadRequest, "bad_request", "channels need agent_id and box_id")
		return false
	case len(in.Channels) > 0 && !a.Can(rbac.ChannelsEdit):
		writeForbidden(w, rbac.ChannelsEdit, "your role in this tenant does not grant "+rbac.ChannelsEdit)
		return false
	}
	seen := map[string]bool{}
	out := make([]string, 0, len(in.Channels))
	for _, raw := range in.Channels {
		ch := store.NormalizeChannel(raw)
		if seen[ch] {
			continue
		}
		seen[ch] = true
		ok, err := s.mayAddAgentTo(r.Context(), tenant, ch, a.HumanID)
		if err != nil {
			writeErrCause(w, http.StatusInternalServerError, "internal", "channel lookup failed", err)
			return false
		}
		if !ok {
			writeErr(w, http.StatusBadRequest, "join_token_channel",
				"you cannot add an agent to channel "+raw+"; pick a channel you may add agents to")
			return false
		}
		out = append(out, ch)
	}
	in.Channels = out
	return true
}

// mayAddAgentTo is handleAddChannelAgent's door for one channel, without a
// request: the channel exists, hum may read it and may invite into it.
func (s *Server) mayAddAgentTo(ctx context.Context, tenant, ch, hum string) (bool, error) {
	if !store.ValidChannelID(ch) || store.ChannelHidden(ch) {
		return false, nil
	}
	if known, err := s.o.Store.ChannelKnown(ctx, tenant, ch); err != nil || !known {
		return false, err
	}
	if may, err := s.canReadChannel(ctx, tenant, ch, hum); err != nil || !may {
		return false, err
	}
	row, err := s.o.Store.Channel(ctx, tenant, ch)
	if errors.Is(err, store.ErrNotFound) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	return mayInviteChannel(row.CreatedBy, hum, row.MembersOpenInvite), nil
}

// joinSeatChannels adds the token's agent on box to the token's channels,
// after the redeem pinned the box; it answers the channels it added. A
// channel that is gone since the mint is skipped and logged: the seat stands.
func (s *Server) joinSeatChannels(ctx context.Context, tenant, box string, jt store.JoinToken) []string {
	added := []string{}
	if jt.AgentID == "" {
		return added
	}
	now := s.o.Now()
	for _, ch := range jt.Channels {
		if err := s.o.Store.InviteChannelAgent(ctx, tenant, ch, box, jt.AgentID, now); err != nil {
			s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("channel", ch).Str("agent", jt.AgentID).
				Str("box", box).Str("join_token", jt.ID()).Msg("join: agent not added to channel")
			continue
		}
		s.clearHumansOnly(ctx, tenant, ch, jt.CreatedBy, now) // as Add to #lobby (SPL-2423)
		added = append(added, ch)
	}
	if len(added) > 0 {
		s.o.Log.Info().Str("tenant", tenant).Str("agent", jt.AgentID).Str("box", box).
			Strs("channels", added).Str("join_token", jt.ID()).Msg("join: agent added to channels")
		go s.backfillBox(context.WithoutCancel(ctx), tenant, box) // SPL-987, as Add to #lobby
	}
	return added
}
