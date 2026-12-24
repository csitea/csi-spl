// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"

	"github.com/jackc/pgx/v5"
)

// Postgres side of message_tag_reads.go (spec 212 5.1, row M3). A tag read is
// two round trips whatever its size: the page, then its deliveries,
// reactions, tags and topic titles in one batch.

// messageTagSlugsRead is the tag slugs of ids as a tenantRead, so they ride
// the batch that reads the page's deliveries: no round trip and no query per
// message.
func messageTagSlugsRead(tenant string, ids []string, row func(id string) *ViewMsg) tenantRead {
	return tenantRead{sql: messageTagsSQL, args: []any{tenant, ids}, each: func(rows pgx.Rows) error {
		var id, slug, source string
		if err := rows.Scan(&id, &slug, &source); err != nil {
			return err
		}
		if v := row(id); v != nil {
			v.Tags = append(v.Tags, slug)
		}
		return nil
	}}
}

// pgScopeTenantTagged is the tenant scope of the page: no full scan while an
// index serves, whatever the statistics say of messages (stale ones make a
// scan that stops at its first hit look cheaper than the key), planned for
// its own arguments, and no JIT, which cost 100 ms on such an estimate.
const pgScopeTenantTagged = `SELECT set_config('app.tenant_id', $1, true), set_config('jit', 'off', true),
	set_config('enable_seqscan', 'off', true), set_config('plan_cache_mode', 'force_custom_plan', true)`

// taggedSQL builds the statements of one TaggedMsgQuery.
type taggedSQL struct {
	c       *sqlc
	q       TaggedMsgQuery
	tn, now string
}

func newTaggedSQL(tenant string, q TaggedMsgQuery) *taggedSQL {
	b := &taggedSQL{c: &sqlc{}, q: q}
	b.tn, b.now = b.c.arg(tenant), b.c.arg(q.Now)
	return b
}

// door is the per-message door on m: live, no loop prompt (spec 182 5.2), not
// hidden from the reader, and rdb 0028's rule (newTopicPage's).
func (b *taggedSQL) door() string {
	w := "m.tenant_id = " + b.tn + " AND m.expires_at > " + b.now + " AND m.loop_id IS NULL"
	if len(b.q.HideMsgs) > 0 {
		w += " AND m.msg_id::text <> ALL(" + b.c.arg(b.q.HideMsgs) + "::text[])"
	}
	if b.q.Reader != "" {
		rd := b.c.arg(b.q.Reader)
		w += " AND ((m.channel IS NULL AND (m.from_id = " + rd + " OR m.to_id = " + rd + ")) OR m.channel = ANY(" +
			b.c.arg(PublicChannels) + "::text[]) OR m.channel = ANY(" + b.c.arg(b.q.ReaderChannels) + "::text[]) OR " + dmAgentDoorSQL("m", rd) + ")"
	}
	return w
}

// lobbyLock leaves out a lobby message from or to a hidden box: the lobby is
// no topic, so a lock there takes the message only (hub topicLockHidden).
func (b *taggedSQL) lobbyLock() string {
	if len(b.q.HideBoxes) == 0 {
		return ""
	}
	boxes := b.c.arg(b.q.HideBoxes) + "::text[]"
	return " AND (m.task_id::text <> " + b.c.arg(b.q.Lobby) + " OR NOT (m.from_box = ANY(" + boxes + ") OR m.to_box = ANY(" + boxes + ")))"
}

// topicOpen is the topic's part of the door on t: across topics it is not
// archived, and no message of it is from or to a hidden box (the lobby:
// lobbyLock). The lock reads the topic's own messages by its index and no
// others: behind OFFSET 0 (see matches) the box and the expiry offer the
// planner no other index.
func (b *taggedSQL) topicOpen() string {
	w := "true"
	if b.q.TaskID == "" {
		w += archivedTopicHideSQL("t", b.tn, b.c.arg(b.q.Lobby))
	}
	if len(b.q.HideBoxes) > 0 {
		boxes := b.c.arg(b.q.HideBoxes) + "::text[]"
		w += " AND (t.task_id::text = " + b.c.arg(b.q.Lobby) + " OR (SELECT 1 FROM (SELECT x.expires_at, x.from_box, x.to_box FROM messages x WHERE x.tenant_id = " + b.tn +
			" AND x.task_id = t.task_id OFFSET 0) x WHERE x.expires_at > " + b.now + " AND (x.from_box = ANY(" + boxes + ") OR x.to_box = ANY(" + boxes + ")) LIMIT 1) IS NULL)"
	}
	return w
}

// scope is the asked topic, the archived message and the cursor.
func (b *taggedSQL) scope() string {
	w := ""
	if b.q.TaskID != "" {
		w = " AND m.task_id = " + b.c.arg(b.q.TaskID) + "::uuid"
	}
	if b.q.TaskID == "" || b.q.TaskID == b.q.Lobby {
		w += " AND m.archived_at IS NULL"
	}
	if !b.q.AfterAt.IsZero() {
		w += " AND (m.received_at, m.msg_id::text) > (" + b.c.arg(b.q.AfterAt) + "::timestamptz, " + b.c.arg(b.q.AfterID) + "::text)"
	}
	return w
}

// matches is the WITH of the page: m, the messages the per-message door and
// the scope let through. By tag each linked id (topic_tag_links_by_kind_tag)
// is probed by the primary key, and only then the door and the scope judge the
// row: OFFSET 0 keeps their conditions out of the probe. Inside it, or as a
// plain "msg_id = ANY(..)", they let the planner pick another index by its
// statistics (expires_at, received_at), and with stale ones a tag on 10
// messages read all 60000 of a workspace, once or once per id. Without a tag
// it is the oldest line of one topic, by the topic's index.
func (b *taggedSQL) matches() string {
	where := b.door() + b.lobbyLock() + b.scope()
	if len(b.q.Tags) == 0 {
		return "m AS (SELECT " + topicMsgCols + " FROM messages m WHERE " + where + ")"
	}
	return `k AS MATERIALIZED (SELECT DISTINCT l.task_id AS msg_id FROM topic_tag_links l
			WHERE l.tenant_id = ` + b.tn + ` AND l.kind = 'message' AND l.tag_id = ANY(ARRAY(
				SELECT g.tag_id FROM topic_tags g WHERE g.tenant_id = ` + b.tn + ` AND g.slug = ANY(` + b.c.arg(b.q.Tags) + `::text[])))),
		m AS MATERIALIZED (SELECT m.* FROM k CROSS JOIN LATERAL (
			SELECT ` + topicMsgCols + ` FROM (SELECT m.* FROM messages m
				WHERE m.tenant_id = ` + b.tn + ` AND m.msg_id = k.msg_id OFFSET 0) m WHERE ` + where + `) m),
		t AS MATERIALIZED (SELECT t.task_id FROM (SELECT DISTINCT m.task_id FROM m) t WHERE ` + b.topicOpen() + `)`
}

// page is the page's statement, in scanViewMsg's columns after the task id.
func (b *taggedSQL) page() string {
	with, open := b.matches(), "m.task_id IN (SELECT t.task_id FROM t)"
	if len(b.q.Tags) == 0 {
		open = "EXISTS (SELECT 1 FROM (SELECT m.task_id) t WHERE " + b.topicOpen() + ")"
	}
	return `WITH ` + with + ` SELECT m.task_id::text, m.msg_id::text, m.received_at, m.env, m.edited_at, m.edited_by,
			CASE WHEN m.edited_at IS NULL THEN 0 ELSE COALESCE((SELECT MAX(revision)
				FROM message_revisions r WHERE r.tenant_id = m.tenant_id AND r.msg_id = m.msg_id), 0) END,
			m.is_parent, m.typed_by, m.responsible, m.ref_task_id::text, m.mirror_of::text, m.kind, m.kind_set_at, m.kind_set_by, ` + moveCols("m") + `, m.note_to_self
		FROM m WHERE ` + open + `
		ORDER BY m.received_at, m.msg_id::text LIMIT ` + b.c.arg(pgLimit(b.q.Limit))
}

// titles is TaggedMsg.TopicTitle per topic of tasks.
func (b *taggedSQL) titles(tasks []string) string {
	return `SELECT k.id::text, CASE WHEN k.id::text = ` + b.c.arg(b.q.Lobby) + ` THEN '' ELSE COALESCE(
			(SELECT COALESCE(NULLIF(c.prefix, ''), '` + IssuePrefixDefault + `') || '-' || i.number || ' ' || i.title
				FROM issues i LEFT JOIN issue_counters c ON c.tenant_id = i.tenant_id
				WHERE i.tenant_id = ` + b.tn + ` AND i.task_id = k.id AND i.deleted_at IS NULL),
			(SELECT ` + subjectSQL + ` ->> 'body' FROM messages m WHERE ` + b.door() + ` AND m.task_id = k.id
				ORDER BY m.received_at, m.msg_id::text LIMIT 1), '') END
		FROM unnest(` + b.c.arg(tasks) + `::uuid[]) AS k (id)`
}

// ViewTaggedMessages implements TaggedMessageReader.
func (s *Postgres) ViewTaggedMessages(ctx context.Context, tenant string, q TaggedMsgQuery) ([]TaggedMsg, error) {
	if q.TaskID != "" && !canonUUIDRe.MatchString(q.TaskID) {
		return []TaggedMsg{}, nil
	}
	b, p := newTaggedSQL(tenant, q), &topicPage{idx: map[string]int{}}
	var tasks []string
	err := s.queryTenantUnder(ctx, pgScopeTenantTagged, tenant, b.page(), b.c.args, func(rows pgx.Rows) error {
		var task string
		v, err := scanViewMsg(rows, &task)
		if err != nil {
			return err
		}
		p.add(v)
		tasks = append(tasks, task)
		return nil
	})
	if err != nil {
		return nil, err
	}
	titles := map[string]string{}
	var more []tenantRead
	if q.TaskID == "" {
		tb := newTaggedSQL(tenant, q)
		sql := tb.titles(topicTagSet(tasks)) // each topic once
		more = append(more, tenantRead{sql: sql, args: tb.c.args, each: func(rows pgx.Rows) error {
			var task, title string
			err := rows.Scan(&task, &title)
			titles[task] = title
			return err
		}})
	}
	rows, err := p.finish(ctx, s, tenant, more...)
	if err != nil {
		return nil, err
	}
	out := make([]TaggedMsg, len(rows))
	for i := range rows {
		out[i] = TaggedMsg{ViewMsg: rows[i], TaskID: tasks[i], TopicTitle: titles[tasks[i]]}
	}
	return out, nil
}
