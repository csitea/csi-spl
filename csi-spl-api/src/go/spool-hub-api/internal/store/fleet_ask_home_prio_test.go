package store

import (
	"context"
	"testing"
	"time"
)

// SPL-8677 (owner HUM-10, t1 5f8f3c32, msg 801c58c3): a queued ask's
// discussion priority is the row of the workspace that holds the topic, not
// a row the ask's own workspace keeps for the same uuid. Run on Memory and
// Postgres.
//
//   - C1: the topic lives in another workspace set to 1; the ask's workspace
//     keeps a stale 5 for that uuid: the ask reads 1 from its discussion.
//     CONTROL: origin/master 75c9c4de87 reads the ask's workspace only, so
//     it reads the stale 5.
//   - C2: the topic is also held in the ask's own workspace: its own row
//     wins (the other workspace's 1 is not read).
//   - C3: an operator PUT of the ask's own priority later still wins.
func TestFleetAskQueueHomePriority(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 20, 13, 0, 0, 0, time.UTC)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			op, home := newTenant(t, st), newTenant(t, st)
			ps := st.(TopicPriorityStore)
			disc, ask := uuid4(), uuid4()
			topicMsg(t, st, home, disc, "**a discussion of the home workspace**")
			for tn, p := range map[string]int{home: 1, op: 5} {
				if _, err := ps.SetTopicPriority(ctx, tn, disc, p, "HUM-10", t0); err != nil {
					t.Fatal(err)
				}
			}
			if _, _, err := st.PutFleetAsk(ctx, op, FleetAsk{Fleet: "main", AskID: ask, Role: "orch", Kind: "task", From: "c-002@box-b",
				Topic: "dispatch-5f8f3c32", Discussion: disc, Summary: "SPAWN REQUEST home prio"}, "box-b", t0); err != nil {
				t.Fatal(err)
			}
			if _, err := st.UpdateFleetAsk(ctx, op, AskUpdate{Fleet: "main", AskID: ask, Op: AskQueue, By: "c-001@sat", Class: "bug"}, "sat", t0); err != nil {
				t.Fatal(err)
			}
			read := func(at time.Time) FleetAsk {
				t.Helper()
				as, err := st.ListFleetAsks(ctx, op, "main", "orch", false, at)
				if err != nil || len(as) != 1 {
					t.Fatalf("list: %+v %v", as, err)
				}
				return as[0]
			}
			if a := read(t0.Add(time.Minute)); a.Priority != 1 || a.PrioritySource != AskPrioDiscussion {
				t.Fatalf("C1: priority %d from %q, want 1 from the home workspace's discussion row (stale 5 of the ask's workspace read)", a.Priority, a.PrioritySource)
			}
			topicMsg(t, st, op, disc, "the same uuid, a topic of the ask's workspace too")
			if a := read(t0.Add(time.Minute)); a.Priority != 5 || a.PrioritySource != AskPrioDiscussion {
				t.Fatalf("C2: priority %d from %q, want 5: the ask's own workspace holds the topic", a.Priority, a.PrioritySource)
			}
			o, ok := st.(FleetAskOrder)
			if !ok {
				t.Fatal("store has no FleetAskOrder")
			}
			if _, err := o.SetFleetAskPriority(ctx, op, AskPrioritySet{Fleet: "main", AskID: ask, Priority: 2, By: "HUM-10"}, t0.Add(2*time.Minute)); err != nil {
				t.Fatal(err)
			}
			if a := read(t0.Add(3 * time.Minute)); a.Priority != 2 || a.PrioritySource != AskPrioOwn {
				t.Fatalf("C3: priority %d from %q, want the ask's own 2", a.Priority, a.PrioritySource)
			}
		})
	}
}
