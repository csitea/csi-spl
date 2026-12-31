package store

import (
	"context"
	"errors"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

// Issue history (rdb 0181, owner HUM-10 t1 62e48cef): the Jira-like History
// tab of one issue. Field changes, create, delete and archive come from
// issue_events, written by a trigger on issues; comments are the messages of
// the issue's topic, read here, never copied; so is each comment edit
// (SPL-6480: message_revisions past the first, who and when, no old text).
// A topic loop's row (loop_id set) is no comment (spec 182 5.2, SPL-7689).
// A comment and its edits follow the read rules of the issue's comments
// (SPL-10291): rdb 0028's per-message rule, a box owner lock and a message a
// moderator hid; what the reader may not read is absent.

// The events of an issue's history.
const (
	IssueEventCreated   = "created"
	IssueEventChanged   = "changed"
	IssueEventCommented = "commented"
	// IssueEventCommentEdited is a comment's author changing it (SPL-6480,
	// owner HUM-10 t1 66f4500c): one row per saved edit.
	IssueEventCommentEdited = "comment_edited"
	IssueEventDeleted       = "deleted"
	IssueEventRestored      = "restored"
	IssueEventArchived      = "archived"
	IssueEventUnarchived    = "unarchived"
)

// IssueHistoryCap bounds one read: the oldest rows win, the tab is
// oldest-first.
const IssueHistoryCap = 2000

// issueCommentExcerpt is how much of a comment's body the history repeats.
const issueCommentExcerpt = 280

// IssueEvent is one row of an issue's history. Old / New are nil where a
// value does not apply (a create, a comment's old value, a description).
type IssueEvent struct {
	At    time.Time
	Actor string // created_by / updated_by / the comment's author
	Event string // IssueEvent*
	Field string // the changed field for IssueEventChanged, else ""
	Old   *string
	New   *string // a comment's excerpt for IssueEventCommented
	MsgID string  // the comment's message, else ""
}

// IssueHistoryReader is who reads a history: the member and the created
// channels it is in, as TopicMsgQuery's, and what a box owner lock or a
// moderator hides from it, as IssueCommentQuery's. Reader "" = no door (the
// door-off rig and the store's own tests).
type IssueHistoryReader struct {
	Reader         string
	ReaderChannels []string
	HideBoxes      []string // boxes locked to someone else: their topics are absent
	HideMsgs       []string // messages hidden from this reader (specs/077)
	Lobby          string   // the shared lobby task: a lock takes its message, not the topic
}

// feedQuery is by as the comments' query on task, for their shared door.
func (by IssueHistoryReader) feedQuery(task string, now time.Time) IssueCommentQuery {
	return IssueCommentQuery{TopicMsgQuery: TopicMsgQuery{TaskID: task, Reader: by.Reader, ReaderChannels: by.ReaderChannels, Now: now},
		HideBoxes: by.HideBoxes, HideMsgs: by.HideMsgs, Lobby: by.Lobby}
}

// IssueHistories reads an issue's history. Both drivers implement it.
type IssueHistories interface {
	// IssueHistory is the issue's events and the comments by may read, oldest
	// first, at most IssueHistoryCap. ErrNotFound for no such issue or a
	// deleted one.
	IssueHistory(ctx context.Context, tenantID string, number int, by IssueHistoryReader) ([]IssueEvent, error)
}

// issueHistorySQL is the history's statement and its args: the issue's
// events, then its topic's live comments and their edits behind the comments'
// door (readerDoorSQL, lockHideSQL).
func issueHistorySQL(tenant string, number int, task string, by IssueHistoryReader, now time.Time) (string, []any) {
	c := &sqlc{}
	tn, num, tk, at := c.arg(tenant), c.arg(number), c.arg(task), c.arg(now)
	door := " AND m.expires_at > " + at + readerDoorSQL(c, by.HideMsgs, TopicMsgQuery{Reader: by.Reader, ReaderChannels: by.ReaderChannels})
	if len(by.HideBoxes) > 0 {
		door += lockHideSQL(c, tn, at, by.HideBoxes, by.Lobby)
	}
	return `
	SELECT at, actor, event, field, old_value, new_value, '' AS msg_id, 1 AS tie, id
	FROM issue_events WHERE tenant_id = ` + tn + ` AND number = ` + num + `
	UNION ALL
	SELECT m.ts, coalesce(nullif(m.typed_by, ''), m.from_id), 'commented', '', NULL, left(m.body, ` + strconv.Itoa(issueCommentExcerpt) + `),
		m.msg_id::text, 2, 0
	FROM messages m
	WHERE m.tenant_id = ` + tn + ` AND m.task_id = ` + tk + ` AND m.archived_at IS NULL AND m.loop_id IS NULL` + door + `
	UNION ALL
	SELECT r.edited_at, r.edited_by, 'comment_edited', '', NULL, NULL, r.msg_id::text, 3, r.revision
	FROM message_revisions r JOIN messages m ON m.tenant_id = r.tenant_id AND m.msg_id = r.msg_id
	WHERE r.tenant_id = ` + tn + ` AND m.task_id = ` + tk + ` AND m.archived_at IS NULL AND m.loop_id IS NULL AND r.revision > 1` + door + `
	ORDER BY 1, 8, 9
	LIMIT ` + strconv.Itoa(IssueHistoryCap), c.args
}

func (s *Postgres) IssueHistory(ctx context.Context, tenant string, number int, by IssueHistoryReader) ([]IssueEvent, error) {
	out := []IssueEvent{}
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		var task string
		err := tx.QueryRow(ctx, `SELECT task_id::text FROM issues WHERE tenant_id = $1 AND number = $2 AND deleted_at IS NULL`,
			tenant, number).Scan(&task)
		if errors.Is(err, pgx.ErrNoRows) {
			return ErrNotFound
		}
		if err != nil {
			return err
		}
		sql, args := issueHistorySQL(tenant, number, task, by, time.Now())
		rows, err := tx.Query(ctx, sql, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var e IssueEvent
			var tie int
			var id int64
			if err := rows.Scan(&e.At, &e.Actor, &e.Event, &e.Field, &e.Old, &e.New, &e.MsgID, &tie, &id); err != nil {
				return err
			}
			e.At = e.At.UTC()
			out = append(out, e)
		}
		return rows.Err()
	})
	return out, err
}

// issueChanges is the memory twin of the rdb 0181 trigger's field diff, in
// its order.
func issueChanges(was, now Issue) []IssueEvent {
	itoa := func(n int) string { return strconv.Itoa(n) }
	parent := func(n int) *string {
		if n == 0 {
			return nil
		}
		v := itoa(n)
		return &v
	}
	deadline := func(t *time.Time) *string {
		if t == nil {
			return nil
		}
		v := t.UTC().Format("2006-01-02T15:04:05Z")
		return &v
	}
	str := func(v string) *string { return &v }
	type diff struct {
		field    string
		old, new *string
		changed  bool
	}
	ds := []diff{
		{"title", str(was.Title), str(now.Title), was.Title != now.Title},
		{"description", nil, nil, was.Description != now.Description},
		{"status", str(was.Status), str(now.Status), was.Status != now.Status},
		{"priority", str(itoa(was.Priority)), str(itoa(now.Priority)), was.Priority != now.Priority},
		{"level", str(itoa(was.Level)), str(itoa(now.Level)), was.Level != now.Level},
		{"assignee", str(was.Assignee), str(now.Assignee), was.Assignee != now.Assignee},
		{"kind", str(was.Kind), str(now.Kind), was.Kind != now.Kind},
		{"parent", parent(was.Parent), parent(now.Parent), was.Parent != now.Parent},
		{"deadline", deadline(was.Deadline), deadline(now.Deadline), !equalDeadline(was.Deadline, now.Deadline)},
		{"labels", str(strings.Join(was.Labels, ",")), str(strings.Join(now.Labels, ",")),
			strings.Join(was.Labels, ",") != strings.Join(now.Labels, ",")},
		{"reviewer", str(was.Reviewer), str(now.Reviewer), was.Reviewer != now.Reviewer}, // rdb 0347
	}
	// the 11 fields (rdb 0434), like description: that one changed and who
	// changed it, not the text (spec 135 14.2, the trigger of P2-01b)
	wf, nf := was.IssueFields.ptrs(), now.IssueFields.ptrs()
	for n, c := range IssueFieldNames {
		ds = append(ds, diff{c, nil, nil, *wf[n] != *nf[n]})
	}
	var out []IssueEvent
	for _, d := range ds {
		if d.changed {
			out = append(out, IssueEvent{At: now.UpdatedAt, Actor: now.UpdatedBy, Event: IssueEventChanged,
				Field: d.field, Old: d.old, New: d.new})
		}
	}
	return out
}

func equalDeadline(a, b *time.Time) bool {
	if a == nil || b == nil {
		return a == b
	}
	return a.Equal(*b)
}

// recordLocked appends events to an issue's memory history. Caller holds
// Memory.mu.
func (m *memIssues) recordLocked(tenant string, number int, evs ...IssueEvent) {
	if m.history == nil {
		m.history = map[string]map[int][]IssueEvent{}
	}
	if m.history[tenant] == nil {
		m.history[tenant] = map[int][]IssueEvent{}
	}
	m.history[tenant][number] = append(m.history[tenant][number], evs...)
}

func (s *Memory) IssueHistory(_ context.Context, tenant string, number int, by IssueHistoryReader) ([]IssueEvent, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.iss.init()
	row, ok := s.iss.rows[tenant][number]
	if !ok {
		row, ok = s.iss.archived[tenant][number]
	}
	if !ok {
		return nil, ErrNotFound
	}
	out := append([]IssueEvent{}, s.iss.history[tenant][number]...)
	now := time.Now()
	q, live := by.feedQuery(row.TaskID, now), s.liveLocked(tenant, now)
	for _, m := range live {
		if m.TaskID != row.TaskID || !m.ArchivedAt.IsZero() ||
			!s.issueFeedDoorLocked(tenant, m, q) || issueFeedLockHides(live, m, q) {
			continue
		}
		actor := m.FromID
		if m.TypedBy != "" {
			actor = m.TypedBy
		}
		body := m.Body
		if r := []rune(body); len(r) > issueCommentExcerpt {
			body = string(r[:issueCommentExcerpt])
		}
		out = append(out, IssueEvent{At: m.TS.UTC(), Actor: actor, Event: IssueEventCommented, New: &body, MsgID: m.MsgID})
		out = append(out, s.commentEditsLocked(tenant, m.MsgID)...)
	}
	sort.SliceStable(out, func(a, b int) bool {
		if !out[a].At.Equal(out[b].At) {
			return out[a].At.Before(out[b].At)
		}
		return issueEventTie(out[a].Event) < issueEventTie(out[b].Event)
	})
	if len(out) > IssueHistoryCap {
		out = out[:IssueHistoryCap]
	}
	return out, nil
}

// issueEventTie is the SQL's tie column: at one instant the issue's own
// events, then comments, then comment edits.
func issueEventTie(event string) int {
	switch event {
	case IssueEventCommented:
		return 2
	case IssueEventCommentEdited:
		return 3
	}
	return 1
}

// commentEditsLocked is one comment's edits, the memory twin of the SQL's
// message_revisions branch: every revision past the first. Caller holds s.mu.
func (s *Memory) commentEditsLocked(tenant, msgID string) []IssueEvent {
	var out []IssueEvent
	for _, r := range s.revisions[[2]string{tenant, msgID}] {
		if r.Revision > 1 {
			out = append(out, IssueEvent{At: r.EditedAt.UTC(), Actor: r.EditedBy, Event: IssueEventCommentEdited, MsgID: msgID})
		}
	}
	return out
}
