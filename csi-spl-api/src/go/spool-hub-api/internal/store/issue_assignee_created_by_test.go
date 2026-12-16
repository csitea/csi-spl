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
// named assignee is kept. The reporter made assignee watches the issue's
// topic like a named one (spec 130 section 3).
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
			task := uuid4()
			if _, err := is.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: tid, Title: "w", TaskID: task, CreatedBy: "HUM-7"}, now); err != nil {
				t.Fatal(err)
			}
			m := msgFor(tid, task, "box-a", now.Add(time.Second), now.Add(time.Second), "env-"+uuid4())
			m.FromID, m.ToID, m.Channel, m.Body = "c-009", "", "lobby", "a reply"
			if _, err := s.InsertMessage(ctx, m); err != nil {
				t.Fatal(err)
			}
			p, err := s.(FlowEvents).FlowRead(ctx, FlowQuery{Tenant: tid, Member: "HUM-7", Limit: 10, Now: now.Add(time.Hour)})
			if err != nil {
				t.Fatal(err)
			}
			if len(p.Events) != 1 || p.Events[0].Kind != "reply" || p.Events[0].Body != "a reply" {
				t.Fatalf("the reporter made assignee watches the topic: %+v", p.Events)
			}
		})
	}
}
