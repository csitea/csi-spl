package store

import (
	"context"
	"slices"
	"testing"
	"time"
)

// SPL-9217 (spec 153 3.22.7): binding a queued, dragged row to a discussion
// keeps its rank when its effective priority stays as it was, also when the
// discussion's priority was set after the rank (prd ask 6b528ccb fell from
// 26/80 to 58/80, its P3 kept). A bind that changes the priority clears the
// rank, and a discussion decision older than the drag's own priority does not
// win at all; a later
// change of the discussion's priority still clears it; a discussion nobody
// set and a row with no rank change nothing. Run on Memory and Postgres.
// CONTROL: on origin/master 70a489a45e the "same priority" case reads
// position 4, rank 0.
func TestFleetAskBindKeepsRank(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 31, 9, 0, 0, 0, time.UTC)
	at := func(m int) time.Time { return t0.Add(time.Duration(m) * time.Minute) }
	ids := []string{"9217a5c0-0000-4000-8000-000000000001", "9217a5c0-0000-4000-8000-000000000002",
		"9217a5c0-0000-4000-8000-000000000003", "9217a5c0-0000-4000-8000-000000000004"}
	const (
		dSame  = "9217d15c-0000-4000-8000-000000000003" // P3, set after the drag
		dNew2  = "9217d15c-0000-4000-8000-000000000002" // P2, set after the drag
		dOld2  = "9217d15c-0000-4000-8000-000000000012" // P2, set before the drag
		dUnset = "9217d15c-0000-4000-8000-000000000009" // nobody set it
	)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			// setup: four queued rows, the last dragged to the top at minute 10
			setup := func(t *testing.T) string {
				t.Helper()
				tid := newTenant(t, st)
				for i, id := range ids {
					if _, _, err := st.PutFleetAsk(ctx, tid, FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task",
						From: "c-002@box-b", Topic: "spawn-9217", Summary: "SPAWN REQUEST"}, "box-b", at(i)); err != nil {
						t.Fatal(err)
					}
					if _, err := st.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: id, Op: AskQueue, By: "c-001@sat", Class: "bug"}, "sat", at(i)); err != nil {
						t.Fatal(err)
					}
				}
				prio := st.(TopicPriorityStore)
				if _, err := prio.SetTopicPriority(ctx, tid, dOld2, 2, "HUM-10", at(5)); err != nil {
					t.Fatal(err)
				}
				if _, err := st.(FleetAskOrder).MoveFleetAsk(ctx, tid, AskMove{Fleet: "main", AskID: ids[3], After: ids[0], By: "HUM-1"}, at(10)); err != nil {
					t.Fatal(err)
				}
				for d, p := range map[string]int{dSame: 3, dNew2: 2} {
					if _, err := prio.SetTopicPriority(ctx, tid, d, p, "HUM-10", at(20)); err != nil {
						t.Fatal(err)
					}
				}
				return tid
			}
			read := func(t *testing.T, tid, id string) FleetAsk {
				t.Helper()
				as, err := st.ListFleetAsks(ctx, tid, "main", "orch", false, at(90))
				i := slices.IndexFunc(as, func(a FleetAsk) bool { return a.AskID == id })
				if err != nil || i < 0 {
					t.Fatalf("ask %s: %v", id, err)
				}
				return as[i]
			}
			bind := func(t *testing.T, tid, id, disc string, m int) {
				t.Helper()
				if _, _, err := st.PutFleetAsk(ctx, tid, FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task",
					From: "c-002@box-b", Topic: "spawn-9217", Summary: "SPAWN REQUEST", Discussion: disc}, "box-b", at(m)); err != nil {
					t.Fatal(err)
				}
			}
			for _, c := range []struct {
				name, disc string
				prio, pos  int
				ranked     bool
			}{
				{"same priority, newer decision: keeps its place", dSame, 3, 1, true},
				{"a discussion nobody set: keeps its place", dUnset, 3, 1, true},
				{"newer P2: rank cleared", dNew2, 2, 1, false},
				{"older P2: the drag's own priority is newer, keeps its place", dOld2, 3, 1, true},
			} {
				t.Run(c.name, func(t *testing.T) {
					tid := setup(t)
					if a := read(t, tid, ids[3]); a.Position != 1 || a.QueueRank == 0 {
						t.Fatalf("set up: position %d rank %d", a.Position, a.QueueRank)
					}
					bind(t, tid, ids[3], c.disc, 30)
					bind(t, tid, ids[3], c.disc, 31) // the same bind twice
					a := read(t, tid, ids[3])
					if a.Priority != c.prio || a.Position != c.pos || (a.QueueRank > 0) != c.ranked || (a.RankBy == "HUM-1") != c.ranked {
						t.Errorf("priority %d position %d rank %d by %q, want %d %d ranked %v",
							a.Priority, a.Position, a.QueueRank, a.RankBy, c.prio, c.pos, c.ranked)
					}
					bind(t, tid, ids[0], c.disc, 32) // a row with no rank
					if r := read(t, tid, ids[0]); r.QueueRank != 0 {
						t.Errorf("unranked row bound: rank %d", r.QueueRank)
					}
				})
			}
			t.Run("a later priority change clears it", func(t *testing.T) {
				tid := setup(t)
				bind(t, tid, ids[3], dSame, 30)
				prio := st.(TopicPriorityStore)
				for i, p := range []int{2, 3} {
					if _, err := prio.SetTopicPriority(ctx, tid, dSame, p, "HUM-10", at(40+i)); err != nil {
						t.Fatal(err)
					}
				}
				if a := read(t, tid, ids[3]); a.Priority != 3 || a.QueueRank != 0 || a.Position != 4 {
					t.Errorf("priority %d rank %d position %d, want 3, 0, 4", a.Priority, a.QueueRank, a.Position)
				}
			})
			// review W1: a change in the same instant as the bind clears it too
			t.Run("a priority change in the same instant as the bind clears it", func(t *testing.T) {
				tid := setup(t)
				bind(t, tid, ids[3], dSame, 30)
				if _, err := st.(TopicPriorityStore).SetTopicPriority(ctx, tid, dSame, 2, "HUM-10", at(30)); err != nil {
					t.Fatal(err)
				}
				if a := read(t, tid, ids[3]); a.Priority != 2 || a.QueueRank != 0 || a.RankBy != "" {
					t.Errorf("priority %d rank %d by %q, want 2, no rank", a.Priority, a.QueueRank, a.RankBy)
				}
			})
		})
	}
}

// askBindRank on rows no drag gave an own priority: a bind that changes the
// priority clears the rank even when the discussion's decision is older than
// the rank, which a list alone would keep. A kept rank takes the time of the
// decision that would hide it, also one ahead of the bind (review W1).
func TestAskBindRank(t *testing.T) {
	t0 := time.Date(2026, 12, 31, 9, 0, 0, 0, time.UTC)
	const d = "9217d15c-0000-4000-8000-000000000020"
	row := FleetAsk{AskID: "a", QueueRank: 2048, RankBy: "HUM-1", RankAt: t0}
	for _, c := range []struct {
		name string
		prio TopicPriority
		rank int64
		at   time.Time
	}{
		{"older P2: cleared", TopicPriority{Priority: 2, SetAt: t0.Add(-time.Hour)}, 0, time.Time{}},
		{"older P3: kept, time unchanged", TopicPriority{Priority: 3, SetAt: t0.Add(-time.Hour)}, 2048, t0},
		{"newer P3: kept, time moves to the decision", TopicPriority{Priority: 3, SetAt: t0.Add(time.Hour)}, 2048, t0.Add(time.Hour)},
		{"P3 decided ahead of the bind: kept, time moves to the decision", TopicPriority{Priority: 3, SetAt: t0.Add(3 * time.Hour)}, 2048, t0.Add(3 * time.Hour)},
	} {
		got := askBindRank(row, d, c.prio)
		if got.Discussion != d || got.QueueRank != c.rank || !got.RankAt.Equal(c.at) {
			t.Errorf("%s: discussion %q rank %d at %v, want %d at %v", c.name, got.Discussion, got.QueueRank, got.RankAt, c.rank, c.at)
		}
	}
}
