package store

import (
	"context"
	"slices"

	"github.com/jackc/pgx/v5"
)

// Whether a person chose an issue's priority (SPL-10195 part 6, spec 175
// section 3.5): a priority change in its history (rdb 0181 issue_events)
// whose actor is a member (HUM-<n>). priority_set_at cannot tell: every own
// change stamps it, an agent's too (the alert tick's own set to 3). The alert
// tick raises an open alert issue to a worse alert's priority only when no
// person chose it.

// IssuePriorityMembers reads those issues. Both drivers implement it.
type IssuePriorityMembers interface {
	// IssuePriorityByMember answers the issues of numbers whose priority a
	// member changed at least once; any other issue is absent.
	IssuePriorityByMember(ctx context.Context, tenantID string, numbers []int) (map[int]bool, error)
}

var (
	_ IssuePriorityMembers = (*Memory)(nil)
	_ IssuePriorityMembers = (*Postgres)(nil)
)

// IssuePriorityByMember reads issue_events; see IssuePriorityMembers.
func (s *Postgres) IssuePriorityByMember(ctx context.Context, tenant string, numbers []int) (map[int]bool, error) {
	out := map[int]bool{}
	if len(numbers) == 0 {
		return out, nil
	}
	err := s.queryTenant(ctx, tenant, `SELECT DISTINCT number FROM issue_events
		WHERE tenant_id = $1 AND number = ANY ($2::int[]) AND event = 'changed' AND field = 'priority'
		  AND actor ~ '^HUM-[0-9]+$'`,
		[]any{tenant, numbers}, func(r pgx.Rows) error {
			var n int
			err := r.Scan(&n)
			out[n] = true
			return err
		})
	if err != nil {
		return nil, err
	}
	return out, nil
}

// IssuePriorityByMember reads the in-memory history; see IssuePriorityMembers.
func (s *Memory) IssuePriorityByMember(_ context.Context, tenant string, numbers []int) (map[int]bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := map[int]bool{}
	for n, evs := range s.iss.history[tenant] {
		if !slices.Contains(numbers, n) {
			continue
		}
		for _, e := range evs {
			if e.Event == IssueEventChanged && e.Field == "priority" && humanIDRe.MatchString(e.Actor) {
				out[n] = true
				break
			}
		}
	}
	return out, nil
}
