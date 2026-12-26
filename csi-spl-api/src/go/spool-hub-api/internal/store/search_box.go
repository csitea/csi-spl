package store

import "slices"

// SearchBox makes a search read for an agent's box instead of a person (spec
// 209 row C2, SPL-9573; owner: an agent's search shows what its machine may
// read). The answer is what the box's tail of the same topic returns
// (BoxTaskEnvelopes under WithTailChannel, hub tailChannelDoor), never more:
//
//   - a row the box sent, got or was delivered (every agent's of the box);
//   - a row of a channel in Channels, in a topic of that channel with no
//     private-scope row;
//   - never a private-scope row, even one delivered to the box.
//
// A public channel is public to people only: a box reads #lobby by the same
// two rules. An empty box, the browsers' box-wui, or a Viewer set as well,
// reads nothing: an unknown reader is never "no filter".
type SearchBox struct {
	ID string
	// Channels are the channels the box may tail: an agent of it is seated
	// there, the channel's agents hear and its box pins admit the box.
	Channels []string
	// FileChannels are those of them whose files it may open: the file door
	// (hub boxMemberReadsFile) also asks for a seated agent that is dedicated
	// to no other scope. A file needs both doors, so one missing here is found
	// only on a row the box holds.
	FileChannels []string
}

// boxKnown reports a box that may read at all.
func (q SearchQuery) boxKnown() bool {
	return q.Box != nil && q.Box.ID != "" && q.Box.ID != wuiBox && q.Viewer == ""
}

// boxChannels is the channels q's box reads rows (or files) of, normalized,
// without the hidden ones, which no tail opens.
func (q SearchQuery) boxChannels(files bool) []string {
	out := []string{}
	for _, ch := range q.Box.Channels {
		ch = NormalizeChannel(ch)
		if ch != "" && !ChannelHidden(ch) && (!files || slices.Contains(q.Box.FileChannels, ch)) {
			out = append(out, ch)
		}
	}
	return out
}

// readsLocked is the read door of one row, or of a file on it: a box's, else
// the person's (readable). s.mu must be held.
func (s *Memory) readsLocked(tenant string, q SearchQuery, m *Message, files bool) bool {
	if q.Box == nil {
		return q.readable(m)
	}
	if !q.boxKnown() || s.privateMsgLocked(tenant, m) {
		return false
	}
	if _, got := s.deliveries[[3]string{tenant, m.MsgID, q.Box.ID}]; got || m.FromBox == q.Box.ID || m.ToBox == q.Box.ID {
		return true
	}
	ch := NormalizeChannel(m.Channel)
	return slices.Contains(q.boxChannels(files), ch) && s.topicOpenLocked(tenant, m.TaskID, ch)
}

// topicOpenLocked: the topic is one of channel ch (TopicChannel) and has no
// private-scope row (IsPrivateScope).
func (s *Memory) topicOpenLocked(tenant, task, ch string) bool {
	var root *Message
	for k, m := range s.messages {
		if k[0] != tenant || m.TaskID != task {
			continue
		}
		if s.privateMsgLocked(tenant, m) {
			return false
		}
		if m.IsParent == 1 && (root == nil || newer(root.ReceivedAt, root.MsgID, m.ReceivedAt, m.MsgID)) {
			root = m
		}
	}
	return root != nil && NormalizeChannel(root.Channel) == ch
}

// boxDoor is readsLocked in SQL on the messages row alias a ($n t: the tenant).
func (c *sqlc) boxDoor(a, t string, q SearchQuery, files bool) string {
	if !q.boxKnown() {
		return "false"
	}
	box, chs := c.arg(q.Box.ID), c.arg(q.boxChannels(files))
	norm := func(col string) string {
		return "CASE WHEN " + col + " = '" + ChannelGeneralAlias + "' THEN '" + ChannelLobby + "' ELSE " + col + " END"
	}
	// the private channels are one uncorrelated read, not one per row (a DM's
	// NULL channel is in none)
	private := func(r string) string {
		return "(" + r + ".is_private_scope OR COALESCE(" + r + ".channel = ANY(ARRAY(SELECT pc.channel_id FROM channels pc WHERE pc.tenant_id = " +
			t + " AND pc.is_private_scope)), false))"
	}
	inTopic := " WHERE r.tenant_id = " + t + " AND r.task_id = " + a + ".task_id"
	return "(NOT " + private(a) + " AND (" + a + ".from_box = " + box + " OR " + a + ".to_box = " + box +
		" OR EXISTS (SELECT 1 FROM deliveries d WHERE d.tenant_id = " + t + " AND d.msg_id = " + a + ".msg_id AND d.to_box = " + box + ")" +
		" OR (" + norm(a+".channel") + " = ANY(" + chs + "::text[])" +
		" AND " + norm(a+".channel") + " = (SELECT " + norm("r.channel") + " FROM messages r" + inTopic +
		" AND r.is_parent = 1 ORDER BY r.received_at, r.msg_id LIMIT 1)" +
		" AND NOT EXISTS (SELECT 1 FROM messages r" + inTopic + " AND " + private("r") + "))))"
}

// boxScope turns JIT off for a box's search: the door's cost estimate is over
// jit_above_cost, and compiling took 1.8 s of a 2 s topic search (20,000
// messages, PostgreSQL 16). A person's search keeps its settings.
func (q SearchQuery) boxScope() string {
	if q.Box == nil {
		return ""
	}
	return ", set_config('jit', 'off', true)"
}
