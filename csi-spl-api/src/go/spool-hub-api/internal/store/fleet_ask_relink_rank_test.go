package store

import (
	"context"
	"slices"
	"testing"
	"time"
)

// SPL-10313 (spec 153 3.45, 3.22.7): the rows that follow their issue to
// another discussion keep their dragged place when their effective priority
// stays the same, and lose the rank when it changes. Four rows of discussion
// from (P3 since minute 1); at minute 10 row 3 is dragged to place 2, which
// ranks row 0 and row 3 (own P3). The relink is at minute 30. Memory and
// Postgres.
func TestRelinkTopicAsksKeepsRank(t *testing.T) {
	ctx, t0 := context.Background(), time.Date(2027, 1, 1, 9, 0, 0, 0, time.UTC)
	at := func(m int) time.Time { return t0.Add(time.Duration(m) * time.Minute) }
	type set struct{ prio, min int }
	for name, st := range drivers(t) {
		for _, c := range []struct {
			name     string
			from, to []set // decisions of the old and the new discussion, beyond P3 at minute 1
			after    []set // the new discussion's, after the relink
			byTopic  bool  // the rows have no discussion yet, only the topic
			claim    bool  // row 0 is claimed before the relink and put back after it
			paused   bool  // the new discussion is paused
			order    []int // the rows by their place in the queue
			ranked   []int // the rows a list shows ranked
		}{
			{"same priority, newer decision", nil, []set{{3, 20}}, nil, false, false, false, []int{0, 3, 1, 2}, []int{0, 3}},
			{"same priority, older decision", nil, []set{{3, 5}}, nil, false, false, false, []int{0, 3, 1, 2}, []int{0, 3}},
			{"no priority set", nil, nil, nil, false, false, false, []int{0, 3, 1, 2}, []int{0, 3}},
			{"found by its topic", nil, []set{{3, 20}}, nil, true, false, false, []int{0, 3, 1, 2}, []int{0, 3}},
			{"claimed and put back", nil, []set{{3, 20}}, nil, false, true, false, []int{0, 3, 1, 2}, []int{0, 3}},
			{"paused target", nil, []set{{3, 20}}, nil, false, false, true, []int{}, []int{0, 3}},
			{"another priority, newer", nil, []set{{4, 20}}, nil, false, false, false, []int{0, 1, 2, 3}, []int{}},
			{"another priority, older than the own", nil, []set{{4, 5}}, nil, false, false, false, []int{3, 0, 1, 2}, []int{3}},
			{"hidden before the move", []set{{3, 20}}, []set{{3, 5}}, nil, false, false, false, []int{0, 1, 2, 3}, []int{}},
			{"changed later", nil, []set{{3, 20}}, []set{{4, 40}}, false, false, false, []int{0, 1, 2, 3}, []int{}},
		} {
			t.Run(name+"/"+c.name, func(t *testing.T) {
				tid, from, to := newTenant(t, st), uuid4(), uuid4()
				ids := []string{uuid4(), uuid4(), uuid4(), uuid4()}
				decide := func(disc string, sets []set) {
					t.Helper()
					for _, s := range sets {
						if _, err := st.(TopicPriorityStore).SetTopicPriority(ctx, tid, disc, s.prio, "c-001", at(s.min)); err != nil {
							t.Fatal(err)
						}
					}
				}
				upd := func(id, op string, m int) {
					t.Helper()
					if _, err := st.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: id, Op: op, By: "c-001@box-a", Class: "bug", IssueKey: "SPL-1"}, "box-a", at(m)); err != nil {
						t.Fatalf("%s: %v", op, err)
					}
				}
				decide(from, []set{{3, 1}})
				for i, id := range ids {
					if _, _, err := st.PutFleetAsk(ctx, tid, FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task", From: "c-002@box-b",
						Topic: from, Summary: "SPAWN REQUEST", Discussion: from, IssueKey: "SPL-1"}, "box-b", at(i)); err != nil {
						t.Fatal(err)
					}
					upd(id, AskQueue, i)
					if c.byTopic {
						unlinkOldAsk(t, st, tid, id)
					}
				}
				if _, err := st.(FleetAskOrder).MoveFleetAsk(ctx, tid, AskMove{Fleet: "main", AskID: ids[3], Before: ids[0], After: ids[1], By: "c-001"}, at(10)); err != nil {
					t.Fatal(err)
				}
				decide(from, c.from)
				decide(to, c.to)
				if c.claim {
					upd(ids[0], AskAck, 25)
				}
				if got, err := st.(FleetAskRelinker).RelinkTopicAsks(ctx, AskRelink{AskTenant: tid, From: from, To: to, IssueKeys: []string{"SPL-1"}, Paused: c.paused, At: at(30)}); err != nil || len(got) != 4 {
					t.Fatalf("relinked %v: %v", got, err)
				}
				if c.claim {
					upd(ids[0], AskQueue, 35)
				}
				decide(to, c.after)
				as, err := st.ListFleetAsks(ctx, tid, "main", "orch", false, at(90))
				if err != nil {
					t.Fatal(err)
				}
				order, ranked := make([]int, len(c.order)), []int{}
				for i, id := range ids {
					a := as[slices.IndexFunc(as, func(a FleetAsk) bool { return a.AskID == id })]
					if a.Discussion != to {
						t.Errorf("row %d on %s, want %s", i, a.Discussion, to)
					}
					if a.QueueRank > 0 {
						ranked = append(ranked, i)
					}
					if a.Position > 0 && a.Position <= len(order) {
						order[a.Position-1] = i
					}
				}
				if !slices.Equal(order, c.order) || !slices.Equal(ranked, c.ranked) {
					t.Errorf("order %v ranked %v, want %v ranked %v", order, ranked, c.order, c.ranked)
				}
			})
		}
	}
}
