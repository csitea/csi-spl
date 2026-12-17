package store

import (
	"context"
	"slices"
	"time"

	"github.com/jackc/pgx/v5"
)

// An issue's creation as its own priority change (rdb 0397, spec 153 3.34,
// SPL-8291; c-001 ruling f6c3db50). With no own update stamped
// (priority_set_at NULL), an issue created at a priority other than
// IssuePriorityDefault whose priority never changed since made its own
// change at created_at: a topic set older than that never moves it. At the
// default it follows its topics. It counts for the follow only: it never
// sets a topic (the spread reads IssuePrioritySetAt alone).

// IssuePriorityBorns reads those creations. Both drivers implement it.
type IssuePriorityBorns interface {
	// IssuePriorityBornAt answers the issues of numbers (nil: every issue of
	// the tenant) with no own priority stamp whose creation is their own
	// change, with created_at; any other issue is absent.
	IssuePriorityBornAt(ctx context.Context, tenantID string, numbers []int) (map[int]time.Time, error)
}

var (
	_ IssuePriorityBorns = (*Memory)(nil)
	_ IssuePriorityBorns = (*Postgres)(nil)
)

// IssuePriorityBornAt reads rdb 0397 issue_priority_own_at for the
// unstamped issues; see IssuePriorityBorns.
func (s *Postgres) IssuePriorityBornAt(ctx context.Context, tenant string, numbers []int) (map[int]time.Time, error) {
	out := map[int]time.Time{}
	if numbers != nil && len(numbers) == 0 {
		return out, nil
	}
	err := s.queryTenant(ctx, tenant, `SELECT number, created_at FROM issues
		WHERE tenant_id = $1 AND priority_set_at IS NULL AND ($2::int[] IS NULL OR number = ANY ($2::int[]))
		  AND issue_priority_own_at(tenant_id, number, priority_set_at, priority, created_at) IS NOT NULL`,
		[]any{tenant, numbers}, func(r pgx.Rows) error {
			var n int
			var at time.Time
			err := r.Scan(&n, &at)
			out[n] = at.UTC()
			return err
		})
	if err != nil {
		return nil, err
	}
	return out, nil
}

// IssuePriorityBornAt reads the in-memory rows; see IssuePriorityBorns.
func (s *Memory) IssuePriorityBornAt(_ context.Context, tenant string, numbers []int) (map[int]time.Time, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := map[int]time.Time{}
	for n, row := range s.iss.rows[tenant] {
		if numbers != nil && !slices.Contains(numbers, n) {
			continue
		}
		if at, ok := s.iss.bornAtLocked(tenant, row); ok {
			out[n] = at
		}
	}
	return out, nil
}

// ownPriorityAtLocked is rdb 0397 issue_priority_own_at on the Memory
// store: the issue's own stamp, else its creation when that counts. Caller
// holds Memory.mu.
func (m *memIssues) ownPriorityAtLocked(tenant string, row Issue) (time.Time, bool) {
	if at, ok := m.prioAt[tenant][row.Number]; ok {
		return at, true
	}
	return m.bornAtLocked(tenant, row)
}

// bornAtLocked: an unstamped issue's created_at when it was created at a
// chosen priority that has not changed since. Caller holds Memory.mu.
func (m *memIssues) bornAtLocked(tenant string, row Issue) (time.Time, bool) {
	if _, stamped := m.prioAt[tenant][row.Number]; stamped || row.Priority == IssuePriorityDefault {
		return time.Time{}, false
	}
	for _, e := range m.history[tenant][row.Number] {
		if e.Event == IssueEventChanged && e.Field == "priority" {
			return time.Time{}, false
		}
	}
	return row.CreatedAt.UTC(), true
}
