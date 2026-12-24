// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"encoding/json"
	"slices"
	"strings"
	"time"
)

// Message reads by tag (spec 212 section 5.1, row M3, SPL-9440): the messages
// that carry ANY of the asked tags, in one topic or across every topic the
// reader may read, oldest first. The whole door is in the read, not after it:
// the per-message rule (rdb 0028), a topic that touches a box locked to
// someone else, a message a moderator hid. So a page is never short, and its
// next cursor never names a message the reader may not see.

// TaggedMsgQuery pages the messages carrying any of Tags, strictly after
// (AfterAt, AfterID) when AfterAt is set.
type TaggedMsgQuery struct {
	Tags []string // normalised slugs, OR-combined; none = every message
	// TaskID reads one topic, as ViewTopic does: it answers while archived.
	// "" reads every topic, without the archived messages and topics.
	TaskID         string
	Reader         string // "" = no door (the door-off rig), as TopicMsgQuery
	ReaderChannels []string
	HideBoxes      []string // boxes locked to someone else: their topics are absent
	HideMsgs       []string // messages hidden from this reader (specs/077)
	Lobby          string   // the shared lobby task: a lock or an archive takes its messages, not the topic
	AfterAt        time.Time
	AfterID        string
	Limit          int
	Now            time.Time
}

// TaggedMsg is one message of a tag read with its place: RowChannel is its
// channel ("" = a DM). TopicTitle is filled across topics only: the issue's
// key and title in an issue's topic, else the body of the first message of
// the topic this reader may read, "" in the lobby. The hub cuts it as it cuts
// a topic row's subject.
type TaggedMsg struct {
	ViewMsg
	TaskID     string
	TopicTitle string
}

// TaggedMessageReader is implemented by Memory and Postgres.
type TaggedMessageReader interface {
	ViewTaggedMessages(ctx context.Context, tenant string, q TaggedMsgQuery) ([]TaggedMsg, error)
}

var (
	_ TaggedMessageReader = (*Memory)(nil)
	_ TaggedMessageReader = (*Postgres)(nil)
)

// ---- Memory driver -----------------------------------------------------------

// slugs is the sorted tag slugs of one message; nil when untagged.
func (m memMsgTags) slugs(tenant, msgID string) []string {
	var out []string
	for _, t := range m.msgTags([2]string{tenant, strings.ToLower(msgID)}) {
		out = append(out, t.Slug)
	}
	return out
}

// ViewTaggedMessages implements TaggedMessageReader.
func (s *Memory) ViewTaggedMessages(_ context.Context, tenant string, q TaggedMsgQuery) ([]TaggedMsg, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	live, out := s.liveLocked(tenant, q.Now), []TaggedMsg{} // oldest first
	for _, m := range live {
		if !s.taggedLocked(tenant, m, q) || !s.taggedDoorLocked(tenant, m, q) || s.taggedLockHides(live, m, q) {
			continue
		}
		v := TaggedMsg{ViewMsg: s.viewMsgLocked(tenant, m), TaskID: m.TaskID}
		if q.TaskID == "" {
			v.TopicTitle = s.taggedTitleLocked(tenant, live, m.TaskID, q)
		}
		if out = append(out, v); q.Limit > 0 && len(out) == q.Limit {
			break
		}
	}
	return out, nil
}

// taggedLocked: m is on the asked page's side of the cursor, in the asked
// topic, not archived (TaggedMsgQuery.TaskID) and carries one of the tags.
func (s *Memory) taggedLocked(tenant string, m *Message, q TaggedMsgQuery) bool {
	switch {
	case !q.AfterAt.IsZero() && !newer(m.ReceivedAt, m.MsgID, q.AfterAt, q.AfterID):
		return false
	case q.TaskID != "" && m.TaskID != q.TaskID:
		return false
	case !m.ArchivedAt.IsZero() && (q.TaskID == "" || q.TaskID == q.Lobby):
		return false
	case q.TaskID == "" && s.topicArchivedLocked(tenant, m.TaskID, q.Lobby):
		return false
	}
	return len(q.Tags) == 0 || slices.ContainsFunc(s.topicTagsLocked().msg.slugs(tenant, m.MsgID),
		func(slug string) bool { return slices.Contains(q.Tags, slug) })
}

// taggedDoorLocked is the per-message door: no loop prompt (spec 182 5.2),
// no hidden message, and rdb 0028's rule.
func (s *Memory) taggedDoorLocked(tenant string, m *Message, q TaggedMsgQuery) bool {
	return m.LoopID == "" && !slices.Contains(q.HideMsgs, m.MsgID) &&
		(q.Reader == "" || s.readableLocked(tenant, m, q.Reader, q.ReaderChannels))
}

// taggedLockHides: a message of m's topic (in the lobby: m itself) is from or
// to a hidden box.
func (s *Memory) taggedLockHides(live []*Message, m *Message, q TaggedMsgQuery) bool {
	return len(q.HideBoxes) > 0 && slices.ContainsFunc(live, func(x *Message) bool {
		return x.TaskID == m.TaskID && (m.TaskID != q.Lobby || x.MsgID == m.MsgID) &&
			(slices.Contains(q.HideBoxes, x.FromBox) || slices.Contains(q.HideBoxes, x.ToBox))
	})
}

// taggedTitleLocked is TaggedMsg.TopicTitle of task.
func (s *Memory) taggedTitleLocked(tenant string, live []*Message, task string, q TaggedMsgQuery) string {
	if task == q.Lobby {
		return ""
	}
	for _, rows := range []map[int]Issue{s.iss.rows[tenant], s.iss.archived[tenant]} {
		for n, i := range rows {
			if i.TaskID == task {
				return IssueKey(s.iss.prefix[tenant], n) + " " + i.Title
			}
		}
	}
	for _, m := range live {
		if m.TaskID == task && s.taggedDoorLocked(tenant, m, q) {
			var first struct {
				Body string `json:"body"`
			}
			_ = json.Unmarshal(m.Msg, &first) // no body reads as no title, as a topic row's subject
			return first.Body
		}
	}
	return ""
}
