package store

import (
	"context"
	"testing"
	"time"
)

// SPL-10195 part 6: a member's priority change marks the issue, an agent's
// does not, nor a creation at a chosen priority. Memory always, Postgres
// with a DSN. RED CONTROL: drop the actor test and the agent's issue reads
// as set by a member.
func TestIssuePriorityByMember(t *testing.T) {
	ctx := context.Background()
	t0 := time.Now().UTC().Truncate(time.Microsecond)
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			is, pm := s.(Issues), s.(IssuePriorityMembers)
			tid := newTenant(t, s)
			mk := func(title string, prio int) Issue {
				i, err := is.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: tid, Title: title, Priority: prio, TaskID: uuid4(), CreatedBy: "c-001"}, t0)
				if err != nil {
					t.Fatal(err)
				}
				return i
			}
			person, agent, born := mk("person", 3), mk("agent", 3), mk("born", 2)
			four := 4
			if _, err := is.UpdateIssue(ctx, tid, person.Number, IssuePatch{Priority: &four, PriorityOwn: true}, "HUM-1", t0.Add(time.Second)); err != nil {
				t.Fatal(err)
			}
			if _, err := is.UpdateIssue(ctx, tid, agent.Number, IssuePatch{Priority: &four, PriorityOwn: true}, "c-001", t0.Add(time.Second)); err != nil {
				t.Fatal(err)
			}
			got, err := pm.IssuePriorityByMember(ctx, tid, []int{person.Number, agent.Number, born.Number})
			if err != nil || len(got) != 1 || !got[person.Number] {
				t.Fatalf("got %v %v, want only %d", got, err, person.Number)
			}
			if got, err = pm.IssuePriorityByMember(ctx, tid, nil); err != nil || len(got) != 0 {
				t.Fatalf("no numbers: %v %v, want none", got, err)
			}
		})
	}
}
