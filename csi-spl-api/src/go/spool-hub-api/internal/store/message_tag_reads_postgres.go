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

// lock leaves out a topic that touches a hidden box; in the lobby only the
// message itself (hub topicLockHidden).
func (b *taggedSQL) lock() string {
	if len(b.q.HideBoxes) == 0 {
		return ""
	}
	boxes := b.c.arg(b.q.HideBoxes)
	return " AND NOT EXISTS (SELECT 1 FROM messages x WHERE x.tenant_id = " + b.tn + " AND x.task_id = m.task_id AND x.expires_at > " + b.now +
		" AND (x.from_box = ANY(" + boxes + "::text[]) OR x.to_box = ANY(" + boxes + "::text[]))" +
		" AND (x.task_id::text <> " + b.c.arg(b.q.Lobby) + " OR x.msg_id = m.msg_id))"
}

// scope is the topic, the archive rule, the tags and the cursor. The tagged
// ids are an array the statement computes first (topic_tag_links_by_kind_tag),
// so the page probes messages by key and never walks the workspace looking
// for a rare tag.
func (b *taggedSQL) scope() string {
	w := ""
	if b.q.TaskID != "" {
		w = " AND m.task_id = " + b.c.arg(b.q.TaskID) + "::uuid"
	}
	if b.q.TaskID == "" || b.q.TaskID == b.q.Lobby {
		w += " AND m.archived_at IS NULL"
	}
	if b.q.TaskID == "" {
		w += archivedTopicHideSQL("m", b.tn, b.c.arg(b.q.Lobby))
	}
	if len(b.q.Tags) > 0 {
		w += " AND m.msg_id = ANY(ARRAY(SELECT l.task_id FROM topic_tag_links l JOIN topic_tags t ON t.tenant_id = l.tenant_id AND t.tag_id = l.tag_id" +
			" WHERE l.tenant_id = " + b.tn + " AND l.kind = 'message' AND t.slug = ANY(" + b.c.arg(b.q.Tags) + "::text[])))"
	}
	if !b.q.AfterAt.IsZero() {
		w += " AND (m.received_at, m.msg_id::text) > (" + b.c.arg(b.q.AfterAt) + "::timestamptz, " + b.c.arg(b.q.AfterID) + "::text)"
	}
	return w
}

// page is the page's statement, in scanViewMsg's columns after the task id.
func (b *taggedSQL) page() string {
	return `SELECT m.task_id::text, m.msg_id::text, m.received_at, m.env, m.edited_at, m.edited_by,
			CASE WHEN m.edited_at IS NULL THEN 0 ELSE COALESCE((SELECT MAX(revision)
				FROM message_revisions r WHERE r.tenant_id = m.tenant_id AND r.msg_id = m.msg_id), 0) END,
			m.is_parent, m.typed_by, m.responsible, m.ref_task_id::text, m.mirror_of::text, m.kind, m.kind_set_at, m.kind_set_by, ` + moveCols("m") + `, m.note_to_self
		FROM messages m WHERE ` + b.door() + b.lock() + b.scope() + `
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
	err := s.queryTenant(ctx, tenant, b.page(), b.c.args, func(rows pgx.Rows) error {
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
