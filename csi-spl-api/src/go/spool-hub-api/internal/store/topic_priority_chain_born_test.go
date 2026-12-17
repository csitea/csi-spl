package store

import (
	"context"
	"testing"
	"time"
)

// SPL-8291 (rdb 0397, the gap of 0390; spec 153 3.34): an issue whose own
// priority was never set (priority_set_at NULL) counts its creation as its
// own change, at created_at, only when it was created at a priority its
// creator chose (not IssuePriorityDefault) and its priority has not changed
// since. At the default it follows its topics. prd 2026-12-17 (n=3): SPL-8258
// created at 1 after its lane topic was set to 2 would go 1 -> 2; SPL-8280
// created at the default 5 after its topic was set to 1 by the owner must
// go to 1 (c-001 ruling f6c3db50, replacing f7dced1e).
//
// The set below is written after the issues exist but carries an older
// set_at (an operator copy or an inherit does), so the chain weighs it
// against issues created after it.
//
// RED CONTROL: on master (0390 alone; Memory chainIssuesLocked unchanged)
// "after the set, chosen" is lowered 1 -> 2.
func TestTopicPriorityChainBornAfterSet(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 16, 16, 24, 0, 0, time.UTC)
	const topic = "4439b8b8-0000-4000-8000-000000000001"
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, st)
			is := st.(Issues)
			mk := func(prio int, at time.Time) Issue {
				t.Helper()
				i, err := is.CreateIssue(ctx, Issue{TenantID: tid, Title: "born", TaskID: uuid4(), CreatedBy: "c-002",
					Priority: prio, Discussions: []string{topic}}, at)
				if err != nil {
					t.Fatal(err)
				}
				return i
			}
			after, before := t0.Add(5*time.Hour), t0.Add(-5*time.Hour)
			cases := []struct {
				name string
				i    Issue
				want int
			}{
				{"after the set, default (SPL-8280)", mk(IssuePriorityDefault, after), 2},
				{"after the set, chosen (SPL-8258)", mk(1, after), 1},
				{"before the set, default", mk(IssuePriorityDefault, before), 2},
				{"before the set, chosen", mk(1, before), 2},
				{"after the set, chosen, then moved unstamped", mk(3, after), 2},
			}
			one := 1 // a change that is not the issue's own (no PriorityOwn): its priority is no longer the creator's
			if _, err := is.UpdateIssue(ctx, tid, cases[4].i.Number, IssuePatch{Priority: &one}, "c-1", after.Add(time.Minute)); err != nil {
				t.Fatal(err)
			}
			if _, err := st.(TopicPriorityStore).SetTopicPriority(ctx, tid, topic, 2, "HUM-10", t0); err != nil {
				t.Fatal(err)
			}
			for _, c := range cases {
				got, err := is.GetIssue(ctx, tid, c.i.Number)
				if err != nil {
					t.Fatal(err)
				}
				if got.Priority != c.want {
					t.Errorf("%s: issue %d at %d, want %d", c.name, c.i.Number, got.Priority, c.want)
				}
			}
		})
	}
}
