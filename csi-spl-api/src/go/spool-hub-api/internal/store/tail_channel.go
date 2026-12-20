package store

import (
	"context"
	"slices"
)

type tailChannelKey struct{}

// WithTailChannel returns ctx under which BoxTaskEnvelopes also returns the
// task's rows posted in channel (SPL-7917, owner msg f9449d18, option B): a
// box with a seated member in the topic's channel reads its non-private
// history, not only what it sent, was sent or was delivered (CLE-34986).
// Non-private is a row whose channel is channel - never a DM (channel NULL)
// nor a row in another channel - and that is outside a private scope (the
// boxTaskDedicatedSQL rule, unchanged). The caller decides the box may read
// channel (hub tailChannelDoor); "" returns ctx unchanged.
func WithTailChannel(ctx context.Context, channel string) context.Context {
	if channel == "" {
		return ctx
	}
	return context.WithValue(ctx, tailChannelKey{}, channel)
}

// tailChannelList is the channel WithTailChannel put on ctx with its alias
// (#general is #lobby, NormalizeChannel), or an empty list.
func tailChannelList(ctx context.Context) []string {
	ch, _ := ctx.Value(tailChannelKey{}).(string)
	switch ch {
	case "":
		return []string{}
	case ChannelLobby, ChannelGeneralAlias:
		return []string{ChannelLobby, ChannelGeneralAlias}
	}
	return []string{ch}
}

// tailChannelOK is tailChannelList's test for one row's channel.
func tailChannelOK(ctx context.Context, channel string) bool {
	return channel != "" && slices.Contains(tailChannelList(ctx), channel)
}
