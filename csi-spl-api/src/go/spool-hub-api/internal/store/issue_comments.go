// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"encoding/json"
	"slices"
	"strings"

	"github.com/jackc/pgx/v5"
)

// The comments of an issue with the messages that name it (spec 212 section
// 5.1, row M4 part (a), SPL-9441): the messages of the issue's own topic and
// every other message tagged with the issue's key, in one list, each message
// once. A mirrored message is read where it is, never copied, so an edit or a
// delete of it shows at the next read. The whole read door is in the read,
// not after it (the per-message rule of rdb 0028, a topic that touches a box
// locked to someone else, a message a moderator hid), so a page is never
// short and its cursor never names a message the reader may not see.

// IssueCommentQuery pages one issue's feed: TopicMsgQuery's window (After*,
// or Desc with Before*) and reader, on the issue's topic TaskID.
type IssueCommentQuery struct {
	TopicMsgQuery
	Slug      string   // the issue's tag, spl-12
	HideBoxes []string // boxes locked to someone else: their topics are absent
	HideMsgs  []string // messages hidden from this reader (specs/077)
	Lobby     string   // the shared lobby task: a lock or an archive takes its messages, not the topic
}

// IssueComment is one message of the feed with its place: SourceTask is its
// topic (the issue's own, or a mirrored message's), RowChannel its channel
// ("" = a DM). TopicTitle is filled on a mirrored message: the key and title
// in another issue's topic, else the body of the first message of the topic
// this reader may read, "" in the lobby. The hub cuts it to a subject.
type IssueComment struct {
	ViewMsg
	SourceTask string
	TopicTitle string
}

// IssueCommentReader is implemented by Memory and Postgres.
type IssueCommentReader interface {
	ViewIssueComments(ctx context.Context, tenant string, q IssueCommentQuery) ([]IssueComment, error)
}

var (
	_ IssueCommentReader = (*Memory)(nil)
	_ IssueCommentReader = (*Postgres)(nil)
)

// ---- Memory driver -----------------------------------------------------------

// ViewIssueComments implements IssueCommentReader.
func (s *Memory) ViewIssueComments(_ context.Context, tenant string, q IssueCommentQuery) ([]IssueComment, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	live, out := s.liveLocked(tenant, q.Now), []IssueComment{} // oldest first
	page := slices.Clone(live)
	if q.Desc {
		slices.Reverse(page)
	}
	for _, m := range page {
		if !s.inIssueFeedLocked(tenant, m, q) || !s.issueFeedDoorLocked(tenant, m, q) || issueFeedLockHides(live, m, q) {
			continue
		}
		c := IssueComment{ViewMsg: s.viewMsgLocked(tenant, m), SourceTask: m.TaskID}
		if m.TaskID != q.TaskID {
			c.TopicTitle = s.issueFeedTitleLocked(tenant, live, m.TaskID, q)
		}
		if out = append(out, c); q.Limit > 0 && len(out) == q.Limit {
			break
		}
	}
	return out, nil
}

// inIssueFeedLocked: m is on the asked side of the cursor and is a message of
// the issue's topic, or one tagged with the issue that is not archived.
func (s *Memory) inIssueFeedLocked(tenant string, m *Message, q IssueCommentQuery) bool {
	switch {
	case !q.AfterAt.IsZero() && !newer(m.ReceivedAt, m.MsgID, q.AfterAt, q.AfterID):
		return false
	case !q.BeforeAt.IsZero() && !newer(q.BeforeAt, q.BeforeID, m.ReceivedAt, m.MsgID):
		return false
	case m.TaskID == q.TaskID:
		return true
	}
	_, tagged := s.topicTagsLocked().msg.links[[2]string{tenant, strings.ToLower(m.MsgID)}][q.Slug]
	return tagged && m.ArchivedAt.IsZero() && !s.topicArchivedLocked(tenant, m.TaskID, q.Lobby)
}

// issueFeedDoorLocked is the per-message door: no loop prompt (spec 182 5.2),
// no hidden message, and rdb 0028's rule.
func (s *Memory) issueFeedDoorLocked(tenant string, m *Message, q IssueCommentQuery) bool {
	return m.LoopID == "" && !slices.Contains(q.HideMsgs, m.MsgID) &&
		(q.Reader == "" || s.readableLocked(tenant, m, q.Reader, q.ReaderChannels))
}

// issueFeedLockHides: a message of m's topic (in the lobby: m itself) is from
// or to a hidden box.
func issueFeedLockHides(live []*Message, m *Message, q IssueCommentQuery) bool {
	return len(q.HideBoxes) > 0 && slices.ContainsFunc(live, func(x *Message) bool {
		return x.TaskID == m.TaskID && (m.TaskID != q.Lobby || x.MsgID == m.MsgID) &&
			(slices.Contains(q.HideBoxes, x.FromBox) || slices.Contains(q.HideBoxes, x.ToBox))
	})
}

// issueFeedTitleLocked is IssueComment.TopicTitle of task.
func (s *Memory) issueFeedTitleLocked(tenant string, live []*Message, task string, q IssueCommentQuery) string {
	if task == q.Lobby {
		return ""
	}
	for _, rows := range []map[int]Issue{s.iss.rows[tenant], s.iss.archived[tenant]} {
		for n, i := range rows {
			if i.TaskID == task {
				return IssueKey(s.iss.prefixOf(tenant), n) + " " + i.Title
			}
		}
	}
	for _, m := range live {
		if m.TaskID == task && s.issueFeedDoorLocked(tenant, m, q) {
			var first struct {
				Body string `json:"body"`
			}
			_ = json.Unmarshal(m.Msg, &first) // no body reads as no title, as a topic row's subject
			return first.Body
		}
	}
	return ""
}

// ---- Postgres driver ---------------------------------------------------------

// issueFeedSQL builds the two statements of one IssueCommentQuery.
type issueFeedSQL struct {
	c       sqlc
	q       IssueCommentQuery
	tn, now string
}

func newIssueFeedSQL(tenant string, q IssueCommentQuery) *issueFeedSQL {
	b := &issueFeedSQL{q: q}
	b.tn, b.now = b.c.arg(tenant), b.c.arg(q.Now)
	return b
}

// door is the per-message door on m: live, no loop prompt (spec 182 5.2), not
// hidden from the reader, and rdb 0028's rule (newTopicPage's).
func (b *issueFeedSQL) door() string {
	return "m.tenant_id = " + b.tn + " AND m.expires_at > " + b.now + " AND m.loop_id IS NULL" + readerDoorSQL(&b.c, b.q.HideMsgs, b.q.TopicMsgQuery)
}

// readerDoorSQL is " AND " the door on m for one reader: not hidden from it
// (specs/077), and rdb 0028's rule when q names a reader; "" for neither.
// The comments and the issue history (SPL-10291) share it.
func readerDoorSQL(c *sqlc, hideMsgs []string, q TopicMsgQuery) string {
	w := ""
	if len(hideMsgs) > 0 {
		w += " AND m.msg_id <> ALL(" + c.arg(hideMsgs) + "::uuid[])"
	}
	if q.Reader != "" {
		rd := c.arg(q.Reader)
		w += " AND ((m.channel IS NULL AND (m.from_id = " + rd + " OR m.to_id = " + rd + ")) OR m.channel = ANY(" +
			c.arg(PublicChannels) + "::text[]) OR m.channel = ANY(" + c.arg(q.ReaderChannels) + "::text[]) OR " + dmAgentDoorSQL("m", rd) + ")"
	}
	return w
}

// lock leaves out a topic that touches a hidden box; in the lobby only the
// message itself (the hub's topicLockHidden).
func (b *issueFeedSQL) lock() string {
	return lockHideSQL(&b.c, b.tn, b.now, b.q.HideBoxes, b.q.Lobby)
}

// lockHideSQL is lock's clause on m: tn and now are the $n of the tenant and
// the read time; "" when no box is hidden. The comments and the issue history
// (SPL-10291) share it.
func lockHideSQL(c *sqlc, tn, now string, hideBoxes []string, lobby string) string {
	if len(hideBoxes) == 0 {
		return ""
	}
	boxes := c.arg(hideBoxes)
	return " AND NOT EXISTS (SELECT 1 FROM messages x WHERE x.tenant_id = " + tn + " AND x.task_id = m.task_id AND x.expires_at > " + now +
		" AND (x.from_box = ANY(" + boxes + "::text[]) OR x.to_box = ANY(" + boxes + "::text[]))" +
		" AND (x.task_id::text <> " + c.arg(lobby) + " OR x.msg_id = m.msg_id))"
}

// page reads the feed in scanViewMsg's columns after the task id. k is the
// feed's ids, by the topic's index and the tag's (topic_tag_links_by_kind_tag):
// UNION, not UNION ALL, so a comment that names its own issue comes once. The
// LIMIT 1 keeps the planner on one key probe per id: as a plain join it read
// every message for every id (3000 messages naming one issue: 620 ms a page).
func (b *issueFeedSQL) page() string {
	task, order, cursor := b.c.arg(b.q.TaskID)+"::uuid", "", ""
	if b.q.Desc {
		order = " DESC"
	}
	if !b.q.AfterAt.IsZero() {
		cursor += " AND (m.received_at, m.msg_id::text) > (" + b.c.arg(b.q.AfterAt) + "::timestamptz, " + b.c.arg(b.q.AfterID) + "::text)"
	}
	if !b.q.BeforeAt.IsZero() {
		cursor += " AND (m.received_at, m.msg_id::text) < (" + b.c.arg(b.q.BeforeAt) + "::timestamptz, " + b.c.arg(b.q.BeforeID) + "::text)"
	}
	return `WITH k AS (
			SELECT c.msg_id FROM messages c WHERE c.tenant_id = ` + b.tn + ` AND c.task_id = ` + task + `
			UNION
			SELECT l.task_id FROM topic_tag_links l WHERE l.tenant_id = ` + b.tn + ` AND l.kind = 'message'
				AND l.tag_id = (SELECT t.tag_id FROM topic_tags t WHERE t.tenant_id = ` + b.tn + ` AND t.slug = ` + b.c.arg(b.q.Slug) + `))
		SELECT m.task_id::text, m.msg_id::text, m.received_at, m.env, m.edited_at, m.edited_by,
			CASE WHEN m.edited_at IS NULL THEN 0 ELSE COALESCE((SELECT MAX(revision)
				FROM message_revisions r WHERE r.tenant_id = m.tenant_id AND r.msg_id = m.msg_id), 0) END,
			m.is_parent, m.typed_by, m.responsible, m.ref_task_id::text, m.mirror_of::text, m.kind, m.kind_set_at, m.kind_set_by, ` + moveCols("m") + `, m.note_to_self
		FROM k CROSS JOIN LATERAL (
			SELECT ` + topicMsgCols + ` FROM messages m WHERE m.msg_id = k.msg_id AND ` + b.door() + b.lock() + cursor + `
				AND (m.task_id = ` + task + ` OR (m.archived_at IS NULL` + archivedTopicHideSQL("m", b.tn, b.c.arg(b.q.Lobby)) + `))
			LIMIT 1) m
		ORDER BY m.received_at` + order + `, m.msg_id::text` + order + ` LIMIT ` + b.c.arg(pgLimit(b.q.Limit))
}

// titles is IssueComment.TopicTitle per topic of tasks.
func (b *issueFeedSQL) titles(tasks []string) string {
	return `SELECT k.id::text, CASE WHEN k.id::text = ` + b.c.arg(b.q.Lobby) + ` THEN '' ELSE COALESCE(
			(SELECT COALESCE(NULLIF(c.prefix, ''), '` + IssuePrefixDefault + `') || '-' || i.number || ' ' || i.title
				FROM issues i LEFT JOIN issue_counters c ON c.tenant_id = i.tenant_id
				WHERE i.tenant_id = ` + b.tn + ` AND i.task_id = k.id AND i.deleted_at IS NULL LIMIT 1),
			(SELECT ` + subjectSQL + ` ->> 'body' FROM messages m WHERE ` + b.door() + ` AND m.task_id = k.id
				ORDER BY m.received_at, m.msg_id::text LIMIT 1), '') END
		FROM unnest(` + b.c.arg(tasks) + `::uuid[]) AS k (id)`
}

// ViewIssueComments implements IssueCommentReader: the page, its deliveries
// (and reactions), then the mirrored topics' titles - three round trips
// whatever the page's size, two when nothing is mirrored.
func (s *Postgres) ViewIssueComments(ctx context.Context, tenant string, q IssueCommentQuery) ([]IssueComment, error) {
	if !canonUUIDRe.MatchString(q.TaskID) {
		return []IssueComment{}, nil
	}
	b, p := newIssueFeedSQL(tenant, q), &topicPage{idx: map[string]int{}}
	sql := b.page()
	var from, mirrored []string
	err := s.queryTenant(ctx, tenant, sql, b.c.args, func(rows pgx.Rows) error {
		var task string
		v, err := scanViewMsg(rows, &task)
		if err != nil {
			return err
		}
		p.idx[v.MsgID] = len(p.out)
		p.ids, p.out, from = append(p.ids, v.MsgID), append(p.out, v), append(from, task)
		if task != q.TaskID && !slices.Contains(mirrored, task) {
			mirrored = append(mirrored, task)
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	rows, err := p.finish(ctx, s, tenant)
	if err != nil {
		return nil, err
	}
	titles, err := s.issueFeedTitles(ctx, tenant, q, mirrored)
	if err != nil {
		return nil, err
	}
	out := make([]IssueComment, len(rows))
	for i := range rows {
		out[i] = IssueComment{ViewMsg: rows[i], SourceTask: from[i], TopicTitle: titles[from[i]]}
	}
	return out, nil
}

// issueFeedTitles is the titles of tasks, by task; no read for none.
func (s *Postgres) issueFeedTitles(ctx context.Context, tenant string, q IssueCommentQuery, tasks []string) (map[string]string, error) {
	out := map[string]string{}
	if len(tasks) == 0 {
		return out, nil
	}
	b := newIssueFeedSQL(tenant, q)
	sql := b.titles(tasks)
	err := s.queryTenant(ctx, tenant, sql, b.c.args, func(rows pgx.Rows) error {
		var task, title string
		err := rows.Scan(&task, &title)
		out[task] = title
		return err
	})
	return out, err
}
