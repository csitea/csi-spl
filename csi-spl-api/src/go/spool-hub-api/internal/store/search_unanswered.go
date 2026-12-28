package store

import (
	"slices"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/search"
)

// is:unanswered (spec 209 section 4.10, row A4, SPL-8762): a message to the
// reader (Q9 = A: a DM, an @mention, or a channel post to everyone) after
// which the reader has not posted in its topic. A poll answer ("Poll: <id>")
// is such a post, so no text is read for it. The read door is not here: it
// is every search's own (readable, priv). With no reader nothing matches. A
// poll form past its end time waits for nobody (SPL-9830).

// unanswered answers is:unanswered on the live messages of the tenant.
func (q SearchQuery) unanswered(live []*Message) func(*Message) bool {
	last := map[string]time.Time{} // the reader's last post by topic
	for _, m := range live {
		if m.FromID == q.Viewer && m.ReceivedAt.After(last[m.TaskID]) {
			last[m.TaskID] = m.ReceivedAt
		}
	}
	return func(m *Message) bool {
		return q.Viewer != "" && m.FromID != q.Viewer && addressedTo(m, q.Viewer) && !last[m.TaskID].After(m.ReceivedAt) &&
			!search.PollEnded(m.Body, q.Now)
	}
}

// addressedTo: m is to member by its recipient, by an @mention of a seat, or
// as a channel post to everyone.
func addressedTo(m *Message, member string) bool {
	return m.ToID == member || (m.Channel != "" && (m.ToID == "" || m.ToID == "ALL-0")) ||
		(IsFlowMember(member) && slices.Contains(MentionedIDs(m.Body), member))
}

// unanswered is the same test in SQL on alias m. The mention pattern is
// MentionedIDs for one seat id (letters, digits and '-' only, so nothing in
// it needs escaping): the id not followed by a word character, so @HUM-1 is
// not @HUM-10. The later post is one probe of messages_task_received.
func (c *sqlc) unanswered() string {
	if c.who == "" {
		return "false"
	}
	to := "m.to_id = " + c.viewer + " OR (m.channel IS NOT NULL AND m.to_id IN ('', 'ALL-0'))"
	if IsFlowMember(c.who) {
		to += " OR m.body ~ " + c.arg("@"+c.who+"(?![0-9A-Za-z_])")
	}
	return "m.from_id <> " + c.viewer + " AND (" + to + ") AND NOT EXISTS (SELECT 1 FROM messages r WHERE r.tenant_id = " + c.tn +
		" AND r.task_id = m.task_id AND r.received_at > m.received_at AND r.from_id = " + c.viewer + " AND r.expires_at > " + c.now + ")" +
		" AND NOT (m.has_poll AND COALESCE(replace(substring(m.body from " + c.arg(search.PollEndsRE) + "), ' ', 'T') COLLATE \"C\" <= " +
		"to_char(" + c.now + "::timestamptz AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS'), false))"
}

// pollScope repeats a top-level has:poll as the bare column: the planner
// takes the partial index messages_with_polls (rdb 0420) only for a plain
// has_poll, not for the COALESCE that cond wraps each leaf in.
func pollScope(root *search.Node) string {
	kids := []*search.Node{root}
	if root != nil && root.Kind == search.And {
		kids = root.Kids
	}
	for _, k := range kids {
		if k != nil && k.Kind == search.Leaf && k.Term.Op == search.OpHas && k.Term.Enum == "poll" {
			return " AND m.has_poll"
		}
	}
	return ""
}
