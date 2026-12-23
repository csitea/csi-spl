package store

import (
	"context"
	"sort"
	"time"

	"github.com/jackc/pgx/v5"
)

// The default #issues channel (SPL-9231, specs/039 "The default #issues
// channel"): every issue's discussion is a topic of the channel `issues`, one
// topic per issue, on the issue's own data. The topic IS the issue's task_id
// topic and its comments are the messages stored under `issues`: no copy, no
// second table. The opening line "<KEY> <title>" is derived from the issue row
// at each read and never stored.

// issueChannelRow makes st the #issues row of the channel list: a default
// channel the hub owns, never unread for anyone (delivery does not change:
// listing it rings nobody). Count, last and posters stay as counted: they
// come from the messages under `issues`, the only rows that move the channel
// list's change stamp (rdb 0196: an issues row never does).
func issueChannelRow(st *ChannelStat) {
	st.Default, st.CreatedBy, st.Unread = true, "hub", 0
}

// IssueChannelStats is the channel list with the #issues row; only
// GET /v1/view/channels reads it. Every other reader of ViewChannelStats
// (search, settings, hours) keeps the list without it.
type IssueChannelStats interface {
	ViewChannelStatsIssues(ctx context.Context, tenant string, now time.Time, reads map[string]ReadMark, reader, lobby string) ([]ChannelStat, error)
}

// IssueTopicRow is one topic of #issues: one live issue and its comments.
type IssueTopicRow struct {
	TaskID    string
	Key       string // <PREFIX>-<n>
	Title     string
	Status    string
	CreatedBy string
	CreatedAt time.Time
	// LastAt is the topic's activity: the later of the issue's updated_at and
	// its newest comment.
	LastAt   time.Time
	Comments int
	Authors  []string // the comment authors (from_id), distinct, sorted
}

// IssueTopicQuery pages the #issues topics newest activity first. BeforeAt /
// BeforeTask is the cursor of the last row of the previous page; Limit is the
// most rows read (the hub asks one past its page).
type IssueTopicQuery struct {
	BeforeAt   time.Time
	BeforeTask string
	Limit      int
	Now        time.Time
}

// IssueTopicLister lists the #issues topics: every live (not archived, not
// deleted) issue, one with no comment included.
type IssueTopicLister interface {
	IssueTopics(ctx context.Context, tenant string, q IssueTopicQuery) ([]IssueTopicRow, error)
	// IssueTopic is the issue whose topic is task, live or archived (a
	// deleted one is ErrNotFound, as is a task no issue has): the topic read
	// derives its opening from it. Comments, LastAt and Authors stay zero.
	IssueTopic(ctx context.Context, tenant, task string) (IssueTopicRow, error)
}

// issueTopicsSQL: c is each issue topic's comments (one GROUP BY on the
// messages of the channel `issues`), joined to the live issues; the activity
// and the cursor are computed in t so the page is cut in SQL.
const issueTopicsSQL = `WITH c AS (
		SELECT m.task_id, max(m.received_at) AS last_at, count(*)::int AS n, array_agg(DISTINCT m.from_id) AS authors
		FROM messages m
		WHERE m.tenant_id = $1 AND m.channel = '` + ChannelIssues + `' AND m.expires_at > $2 AND m.loop_id IS NULL
		GROUP BY m.task_id),
	t AS (
		SELECT i.task_id::text AS task_id, i.number, i.title, i.status, i.created_by, i.created_at,
			GREATEST(i.updated_at, COALESCE(c.last_at, i.created_at)) AS act, COALESCE(c.n, 0) AS n,
			COALESCE(c.authors, '{}'::text[]) AS authors
		FROM issues i LEFT JOIN c ON c.task_id = i.task_id
		WHERE i.tenant_id = $1 AND i.deleted_at IS NULL AND i.archived_at IS NULL)
	SELECT task_id, number, title, status, created_by, created_at, act, n, authors FROM t
	WHERE $3::timestamptz IS NULL OR (act, task_id) < ($3::timestamptz, $4::text)
	ORDER BY act DESC, task_id DESC LIMIT $5`

// IssueTopics is IssueTopicLister on Postgres: issueTopicsSQL in one batch with the
// tenant's key prefix, one round trip.
func (s *Postgres) IssueTopics(ctx context.Context, tenant string, q IssueTopicQuery) ([]IssueTopicRow, error) {
	var before any
	if !q.BeforeAt.IsZero() {
		before = q.BeforeAt
	}
	prefix := IssuePrefixDefault
	out := []IssueTopicRow{}
	var nums []int
	err := s.queryTenantBatch(ctx, tenant,
		tenantRead{sql: `SELECT prefix FROM issue_counters WHERE tenant_id = $1`, args: []any{tenant},
			each: func(r pgx.Rows) error { return r.Scan(&prefix) }},
		tenantRead{sql: issueTopicsSQL, args: []any{tenant, q.Now, before, q.BeforeTask, pgLimit(q.Limit)},
			each: func(r pgx.Rows) error {
				var t IssueTopicRow
				var n int
				if err := r.Scan(&t.TaskID, &n, &t.Title, &t.Status, &t.CreatedBy, &t.CreatedAt, &t.LastAt, &t.Comments, &t.Authors); err != nil {
					return err
				}
				sort.Strings(t.Authors)
				out, nums = append(out, t), append(nums, n)
				return nil
			}})
	for k := range out {
		out[k].Key = IssueKey(prefix, nums[k])
	}
	return out, err
}

// IssueTopics is IssueTopicLister in memory, the same rows and order as Postgres.
func (s *Memory) IssueTopics(_ context.Context, tenant string, q IssueTopicQuery) ([]IssueTopicRow, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.iss.init()
	type tally struct {
		last    time.Time
		n       int
		authors map[string]bool
	}
	byTask := map[string]*tally{}
	for _, m := range s.liveLocked(tenant, q.Now) {
		if m.Channel != ChannelIssues || m.LoopID != "" {
			continue
		}
		t := byTask[m.TaskID]
		if t == nil {
			t = &tally{authors: map[string]bool{}}
			byTask[m.TaskID] = t
		}
		t.n++
		t.authors[m.FromID] = true
		if m.ReceivedAt.After(t.last) {
			t.last = m.ReceivedAt
		}
	}
	prefix := s.iss.prefixOf(tenant)
	out := []IssueTopicRow{}
	for n, i := range s.iss.rows[tenant] {
		row := IssueTopicRow{TaskID: i.TaskID, Key: IssueKey(prefix, n), Title: i.Title, Status: i.Status,
			CreatedBy: i.CreatedBy, CreatedAt: i.CreatedAt, LastAt: i.UpdatedAt, Authors: []string{}}
		if row.LastAt.Before(i.CreatedAt) {
			row.LastAt = i.CreatedAt
		}
		if t := byTask[i.TaskID]; t != nil {
			row.Comments = t.n
			for a := range t.authors {
				row.Authors = append(row.Authors, a)
			}
			sort.Strings(row.Authors)
			if t.last.After(row.LastAt) {
				row.LastAt = t.last
			}
		}
		if q.BeforeAt.IsZero() || issueTopicBefore(row, q.BeforeAt, q.BeforeTask) {
			out = append(out, row)
		}
	}
	sort.Slice(out, func(a, b int) bool { return issueTopicBefore(out[b], out[a].LastAt, out[a].TaskID) })
	if q.Limit > 0 && len(out) > q.Limit {
		out = out[:q.Limit]
	}
	return out, nil
}

// issueTopicBefore reports whether row sorts after the cursor (at, task) in
// the newest-first order: (LastAt, TaskID) < (at, task).
func issueTopicBefore(row IssueTopicRow, at time.Time, task string) bool {
	if !row.LastAt.Equal(at) {
		return row.LastAt.Before(at)
	}
	return row.TaskID < task
}

// IssueTopic is IssueTopicLister.IssueTopic on Postgres: the issue row by task_id
// and the prefix in one batch.
func (s *Postgres) IssueTopic(ctx context.Context, tenant, task string) (IssueTopicRow, error) {
	if !canonUUIDRe.MatchString(task) {
		return IssueTopicRow{}, ErrNotFound
	}
	prefix := IssuePrefixDefault
	var out IssueTopicRow
	n, found := 0, false
	err := s.queryTenantBatch(ctx, tenant,
		tenantRead{sql: `SELECT prefix FROM issue_counters WHERE tenant_id = $1`, args: []any{tenant},
			each: func(r pgx.Rows) error { return r.Scan(&prefix) }},
		tenantRead{sql: `SELECT task_id::text, number, title, status, created_by, created_at FROM issues
			WHERE tenant_id = $1 AND task_id = $2::uuid AND deleted_at IS NULL`, args: []any{tenant, task},
			each: func(r pgx.Rows) error {
				found = true
				return r.Scan(&out.TaskID, &n, &out.Title, &out.Status, &out.CreatedBy, &out.CreatedAt)
			}})
	if err != nil {
		return IssueTopicRow{}, err
	}
	if !found {
		return IssueTopicRow{}, ErrNotFound
	}
	out.Key = IssueKey(prefix, n)
	return out, nil
}

// IssueTopic is IssueTopicLister.IssueTopic in memory: live then archived rows.
func (s *Memory) IssueTopic(_ context.Context, tenant, task string) (IssueTopicRow, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.iss.init()
	for _, rows := range []map[int]Issue{s.iss.rows[tenant], s.iss.archived[tenant]} {
		for n, i := range rows {
			if i.TaskID == task {
				return IssueTopicRow{TaskID: i.TaskID, Key: IssueKey(s.iss.prefixOf(tenant), n), Title: i.Title, Status: i.Status,
					CreatedBy: i.CreatedBy, CreatedAt: i.CreatedAt}, nil
			}
		}
	}
	return IssueTopicRow{}, ErrNotFound
}
