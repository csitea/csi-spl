package store

import (
	"context"
	"slices"
	"strings"
	"testing"
	"time"
)

// SPL-9217 (spec 153 3.22.7): a discussion bound to a ranked queue row keeps
// the row's place when its effective priority stays the same, and clears the
// rank when it changes. Four P3 rows; at minute 10 row 3 is dragged to place 2,
// which ranks row 0 (no priority of its own) and row 3 (own P3). The bind is at
// minute 30, twice. Memory and Postgres.
func TestFleetAskBindKeepsRank(t *testing.T) {
	ctx, t0 := context.Background(), time.Date(2026, 12, 31, 9, 0, 0, 0, time.UTC)
	at := func(m int) time.Time { return t0.Add(time.Duration(m) * time.Minute) }
	type set struct{ prio, min int }
	for name, st := range drivers(t) {
		for _, c := range []struct {
			name   string
			row    int
			upper  bool  // the id comes in upper case
			before []set // the discussion's priority, before the bind
			rankAt int   // the stored rank time after the bind, 0: no rank
			after  []set // and after the bind
			prio   int
			pos    int
		}{
			{"same priority, newer decision", 0, false, []set{{3, 20}}, 20, nil, 3, 1},
			{"same priority, decision ahead of the bind", 0, false, []set{{3, 50}}, 50, nil, 3, 1},
			{"same priority, older decision", 0, false, []set{{3, 5}}, 10, nil, 3, 1},
			{"same priority, equal times", 0, false, []set{{3, 10}}, 10, nil, 3, 1},
			{"no priority set", 0, false, nil, 10, nil, 3, 1},
			{"own priority, same as a newer decision", 3, false, []set{{3, 20}}, 20, nil, 3, 2},
			{"own priority newer than another decision", 3, false, []set{{2, 5}}, 10, nil, 3, 2},
			{"own priority older than another decision", 3, false, []set{{2, 20}}, 0, nil, 2, 1},
			{"another priority, newer", 0, false, []set{{4, 20}}, 0, nil, 4, 4},
			{"another priority, older", 0, false, []set{{4, 5}}, 0, nil, 4, 4},
			{"another priority, id in upper case", 0, true, []set{{4, 20}}, 0, nil, 4, 4},
			{"no rank", 2, false, []set{{3, 20}}, 0, nil, 3, 4},
			{"changed in the instant of the bind", 0, false, []set{{3, 20}}, 20, []set{{4, 30}}, 4, 4},
			{"changed later and back", 0, false, []set{{3, 20}}, 20, []set{{2, 40}, {3, 41}}, 3, 2},
		} {
			t.Run(name+"/"+c.name, func(t *testing.T) {
				tid, disc, ids := newTenant(t, st), uuid4(), []string{uuid4(), uuid4(), uuid4(), uuid4()}
				put := func(id, disc string, m int) FleetAsk {
					t.Helper()
					a, _, err := st.PutFleetAsk(ctx, tid, FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task",
						From: "c-002@box-b", Topic: "spawn-x", Summary: "SPAWN REQUEST", Discussion: disc}, "box-b", at(m))
					if err != nil {
						t.Fatal(err)
					}
					return a
				}
				decide := func(sets []set) {
					t.Helper()
					for _, s := range sets {
						if _, err := st.(TopicPriorityStore).SetTopicPriority(ctx, tid, disc, s.prio, "c-001", at(s.min)); err != nil {
							t.Fatal(err)
						}
					}
				}
				for i, id := range ids {
					put(id, uuid4(), i)
					if _, err := st.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: id, Op: AskQueue, By: "c-001@box-a", Class: "bug", IssueKey: "SPL-1"}, "box-a", at(i)); err != nil {
						t.Fatal(err)
					}
					unlinkOldAsk(t, st, tid, id)
				}
				if _, err := st.(FleetAskOrder).MoveFleetAsk(ctx, tid, AskMove{Fleet: "main", AskID: ids[3], Before: ids[0], After: ids[1], By: "c-001"}, at(10)); err != nil {
					t.Fatal(err)
				}
				decide(c.before)
				in := disc
				if c.upper {
					in = strings.ToUpper(disc)
				}
				put(ids[c.row], in, 30)
				got, want := put(ids[c.row], in, 31), time.Time{}
				if c.rankAt > 0 {
					want = at(c.rankAt)
				}
				if got.Discussion != disc || (got.QueueRank > 0) != (c.rankAt > 0) || !got.RankAt.Equal(want) {
					t.Errorf("stored: discussion %s rank %d at %v, want %s at %v", got.Discussion, got.QueueRank, got.RankAt, disc, want)
				}
				decide(c.after)
				as, err := st.ListFleetAsks(ctx, tid, "main", "orch", false, at(90))
				i := slices.IndexFunc(as, func(a FleetAsk) bool { return a.AskID == ids[c.row] })
				if err != nil || i < 0 {
					t.Fatalf("list: %v", err)
				}
				ranked := c.rankAt > 0 && c.after == nil
				if a := as[i]; a.Priority != c.prio || a.Position != c.pos || (a.QueueRank > 0) != ranked {
					t.Errorf("listed: P%d at %d rank %d, want P%d at %d, ranked %v", a.Priority, a.Position, a.QueueRank, c.prio, c.pos, ranked)
				}
			})
		}
	}
}

// A rank that the row's own newer priority already hides stays hidden: no store
// call leaves such a row, so the rule is asked directly.
func TestAskBindRankHiddenStaysHidden(t *testing.T) {
	t0 := time.Date(2026, 12, 31, 9, 0, 0, 0, time.UTC)
	row := FleetAsk{QueueRank: 1024, RankAt: t0, OwnPriority: 3, PriorityAt: t0.Add(time.Minute)}
	got := askBindRank(row, "d", TopicPriority{Priority: 3, SetAt: t0.Add(time.Hour)})
	if got.Discussion != "d" || !got.RankAt.Equal(t0) {
		t.Errorf("discussion %q, rank time %v, want d, unchanged", got.Discussion, got.RankAt)
	}
}
