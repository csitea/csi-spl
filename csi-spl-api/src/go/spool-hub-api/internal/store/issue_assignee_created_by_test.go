package store

import (
	"context"
	"testing"
	"time"
)

// rdb 0395 (SPL-7967, owner HUM-10 msgs fa1c4990, 5eed8c23: "until it has an
// assignee the reporter is the assignee") on memory and, with
// SPOOL_TEST_PG_DSN, Postgres: an issue filed with no assignee is its
// reporter's, a member or an agent; a 'hub' reporter stays unassigned; a
// named assignee is kept. The reporter is read back from the store too.
func TestIssueAssigneeFromCreatedBy(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx, is := context.Background(), s.(Issues)
			tid := newTenant(t, s)
			now := time.Now().UTC().Truncate(time.Microsecond)
			for _, c := range []struct{ by, given, want string }{
				{"HUM-9", "", "HUM-9"},
				{"c-123", "", "c-123"},
				{"c-123@box-a", "", "c-123@box-a"},
				{"hub", "", ""},
				{"HUM-9", "c-456", "c-456"},
			} {
				iss, err := is.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: tid, Title: "t", TaskID: uuid4(),
					CreatedBy: c.by, Assignee: c.given}, now)
				if err != nil || iss.Assignee != c.want {
					t.Fatalf("by %s, given %q: %v assignee %q, want %q", c.by, c.given, err, iss.Assignee, c.want)
				}
				got, err := is.GetIssue(ctx, tid, iss.Number)
				if err != nil || got.Assignee != c.want {
					t.Fatalf("by %s, given %q, read back: %v assignee %q, want %q", c.by, c.given, err, got.Assignee, c.want)
				}
			}
		})
	}
}
