package store

import "slices"

// SearchBox makes a search read for an agent's box instead of a person (spec
// 209 row C2, SPL-9573; owner: an agent's search shows what its machine may
// read): what its tail returns (BoxTaskEnvelopes, hub tailChannelDoor), never
// more. That is a row the box sent, got or was delivered, or one in a topic of
// Channels that holds no private-scope row; never a private-scope row, and
// #lobby is public to people only. An empty box, the browsers' box-wui, or a
// Viewer set as well reads nothing: an unknown reader is never "no filter".
// The message, topic and file searches open to a box. A topic is aggregated
// from the rows the box reads, so its title, parties and count are of those
// rows only. A file is found only through a message the box reads, one row per
// such message; by its channel alone only when that is in FileChannels too.
// The box owner's lock is not known here: the caller applies it.
type SearchBox struct {
	ID       string
	Channels []string // those it may tail: a seated agent, agents hear, box pins admit it
	// FileChannels are those of Channels whose files it may open: the file door
	// (hub boxMemberReadsFile) also asks for a seated agent dedicated to no
	// other scope. One that is not in Channels as well opens nothing.
	FileChannels []string
}

func (q SearchQuery) boxKnown() bool { // a box that may read at all
	return q.Box != nil && q.Box.ID != "" && q.Box.ID != wuiBox && q.Viewer == ""
}

// boxChannels is Channels normalized, less the hidden ones no tail opens; for
// files, only those in FileChannels as well.
func (q SearchQuery) boxChannels(files bool) []string {
	inFiles := func(ch string) bool {
		return slices.ContainsFunc(q.Box.FileChannels, func(f string) bool { return NormalizeChannel(f) == ch })
	}
	out := []string{}
	for _, ch := range q.Box.Channels {
		if ch = NormalizeChannel(ch); ch != "" && !ChannelHidden(ch) && (!files || inFiles(ch)) {
			out = append(out, ch)
		}
	}
	return out
}

// readsLocked is the read door of one row, or of the files on it, a box's or a
// person's; s.mu is held.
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
	// the private channels are one uncorrelated read; a DM's NULL channel is in none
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

// boxScope turns JIT off for a box's search only: the box door's cost estimate
// is over jit_above_cost, so PostgreSQL compiles the statement, and that costs
// more than the search. Measured 2026-12-27, PostgreSQL 16, a box's from: topic
// search over 20,000 messages in 2,000 topics, n=3 each: 1.04 to 1.13 s with
// JIT, 0.087 to 0.090 s without. A person's search keeps its settings. It
// joins the tenant scope's one SELECT.
func (q SearchQuery) boxScope() string {
	if q.Box == nil {
		return ""
	}
	return ", set_config('jit', 'off', true)"
}
