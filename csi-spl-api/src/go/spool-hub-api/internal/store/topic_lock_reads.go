package store

import (
	"context"
	"slices"
	"time"

	"github.com/jackc/pgx/v5"
)

// TopicLockReader is what a list of topics asks so that it hides the same
// topics as the topic page (spec 025 box-owner-lock.md row B5): the boxes of
// EVERY message of each listed topic, not only of the lines the list's own
// query selected, in one read a page; and the lobby's first line that no
// hidden box touches, whose subject is the lobby row's title for a reader
// the lock hides something from.
type TopicLockReader interface {
	// TopicsBoxes is TopicAccess.Boxes of each task, in one read; a task
	// with no live message has no key.
	TopicsBoxes(ctx context.Context, tenant string, tasks []string, now time.Time) (map[string][]string, error)
	// FirstOpenLine is the first live message of task that neither starts
	// nor ends on a box in hidden, as TopicRow.FirstMsg reads it; nil when
	// there is none.
	FirstOpenLine(ctx context.Context, tenant, task string, hidden []string, now time.Time) ([]byte, error)
}

var (
	_ TopicLockReader = (*Memory)(nil)
	_ TopicLockReader = (*Postgres)(nil)
)

// TopicsBoxes implements TopicLockReader on the Memory store.
func (s *Memory) TopicsBoxes(_ context.Context, tenant string, tasks []string, now time.Time) (map[string][]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := map[string][]string{}
	for _, m := range s.liveLocked(tenant, now) {
		if !slices.Contains(tasks, m.TaskID) {
			continue
		}
		bs := out[m.TaskID]
		for _, b := range []string{m.FromBox, m.ToBox} {
			if b != "" && !slices.Contains(bs, b) {
				bs = append(bs, b)
			}
		}
		out[m.TaskID] = bs
	}
	return out, nil
}

// FirstOpenLine implements TopicLockReader on the Memory store.
func (s *Memory) FirstOpenLine(_ context.Context, tenant, task string, hidden []string, now time.Time) ([]byte, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, m := range s.liveLocked(tenant, now) { // oldest first
		if m.TaskID == task && m.LoopID == "" && !slices.Contains(hidden, m.FromBox) && !slices.Contains(hidden, m.ToBox) {
			return m.Msg, nil
		}
	}
	return nil, nil
}

// TopicsBoxes implements TopicLockReader on the Postgres store.
func (s *Postgres) TopicsBoxes(ctx context.Context, tenant string, tasks []string, now time.Time) (map[string][]string, error) {
	out := map[string][]string{}
	ids := slices.DeleteFunc(slices.Clone(tasks), func(t string) bool { return !canonUUIDRe.MatchString(t) })
	if len(ids) == 0 {
		return out, nil
	}
	err := s.queryTenant(ctx, tenant, `SELECT task_id::text,
			COALESCE(array_agg(DISTINCT from_box) FILTER (WHERE from_box <> ''), '{}')
				|| COALESCE(array_agg(DISTINCT to_box) FILTER (WHERE to_box <> ''), '{}')
		FROM messages WHERE tenant_id = $1 AND task_id = ANY($2::uuid[]) AND expires_at > $3
		GROUP BY task_id`, []any{tenant, ids, now}, func(rows pgx.Rows) error {
		var task string
		var boxes []string
		if err := rows.Scan(&task, &boxes); err != nil {
			return err
		}
		slices.Sort(boxes)
		out[task] = slices.Compact(boxes)
		return nil
	})
	return out, err
}

// FirstOpenLine implements TopicLockReader on the Postgres store.
func (s *Postgres) FirstOpenLine(ctx context.Context, tenant, task string, hidden []string, now time.Time) ([]byte, error) {
	var out []byte
	if !canonUUIDRe.MatchString(task) {
		return nil, nil
	}
	err := s.queryTenant(ctx, tenant, `SELECT `+subjectSQL+` FROM messages m
		WHERE m.tenant_id = $1 AND m.task_id = $2::uuid AND m.expires_at > $3 AND m.loop_id IS NULL
			AND NOT (COALESCE(m.from_box, '') = ANY($4::text[])) AND NOT (COALESCE(m.to_box, '') = ANY($4::text[]))
		ORDER BY m.received_at, m.msg_id::text LIMIT 1`, []any{tenant, task, now, append([]string{}, hidden...)},
		func(rows pgx.Rows) error { return rows.Scan(&out) })
	return out, err
}
