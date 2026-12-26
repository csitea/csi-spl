package store

import (
	"context"
	"errors"
	"slices"
	"testing"
	"time"
)

// askPlace is what a move keeps of a row: when it entered the queue, its own
// priority, its dragged rank and its place in the line.
type askPlace struct {
	Prio, Rank, Pos       int64
	PrioBy, RankBy        string
	PrioAt, RankAt, EnqAt int64
}

func placeOf(a FleetAsk) askPlace {
	return askPlace{int64(a.OwnPriority), a.QueueRank, int64(a.Position), a.PriorityBy, a.RankBy,
		a.PriorityAt.UnixMicro(), a.RankAt.UnixMicro(), a.EnqueuedAt.UnixMicro()}
}

// C243 (SPL-9351, spec 153 3.45): the queue rows of a moved issue are linked
// to the new discussion and keep their place, priority and dragged rank; a
// parked one is back in the queue at its old place; a released claim is back
// in the queue under the new discussion at its place. TWINS: another issue's
// row, another topic's row, an ask that never was in the queue and a finished
// row stay; no issue key and an unknown discussion move nothing. Memory and
// Postgres.
func TestRelinkTopicAsks(t *testing.T) {
	ctx, t0 := context.Background(), time.Date(2026, 12, 26, 10, 0, 0, 0, time.UTC)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			op, from, to, other := newTenant(t, st), uuid4(), uuid4(), uuid4()
			n, by, later := 0, "c-001@box-a", t0.Add(time.Hour)
			upd := func(id, key, o string, at time.Time) {
				t.Helper()
				if _, err := st.UpdateFleetAsk(ctx, op, AskUpdate{Fleet: "main", AskID: id, Op: o, By: by, Class: "feature", IssueKey: key, Reason: "r"}, "box-a", at); err != nil {
					t.Fatalf("%s: %v", o, err)
				}
			}
			put := func(disc, key string, ops ...string) string {
				t.Helper()
				n++
				id, at := uuid4(), t0.Add(time.Duration(n)*time.Minute)
				if _, _, err := st.PutFleetAsk(ctx, op, FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task",
					From: by, Topic: "dispatch-x", Discussion: disc, IssueKey: key, Summary: "ask"}, "box-a", at); err != nil {
					t.Fatal(err)
				}
				for _, o := range ops {
					upd(id, key, o, at)
				}
				return id
			}
			queued, stays := put(from, "SPL-1", AskQueue), put(other, "SPL-1", AskQueue)
			second, claimed := put(from, "SPL-1", AskQueue), put(from, "SPL-1", AskQueue)
			issue2, message := put(from, "SPL-2", AskQueue), put(from, "SPL-1", AskAck)
			done, declined, dead := put(from, "SPL-1", AskQueue, AskDone), put(from, "SPL-1", AskQueue, AskDecline), put(from, "SPL-1", AskQueue, AskDead)
			read := func(id string) FleetAsk {
				t.Helper()
				as, err := st.ListFleetAsks(ctx, op, "main", "", true, later)
				i := slices.IndexFunc(as, func(a FleetAsk) bool { return a.AskID == id })
				if err != nil || i < 0 {
					t.Fatalf("ask %s: %v", id, err)
				}
				return as[i]
			}
			check := func(step, id, state, disc string, pos int) {
				t.Helper()
				if a := read(id); a.State != state || a.Discussion != disc || a.Position != pos {
					t.Errorf("%s: %s at %d on %s, want %s at %d on %s", step, a.State, a.Position, a.Discussion, state, pos, disc)
				}
			}
			kept := func(step, id string, was askPlace) {
				t.Helper()
				if got := placeOf(read(id)); got != was {
					t.Errorf("%s: place %+v, want %+v", step, got, was)
				}
			}
			relink := func(r AskRelink, want ...string) {
				t.Helper()
				slices.Sort(want)
				r.AskTenant, r.At = op, later
				got, err := st.(FleetAskRelinker).RelinkTopicAsks(ctx, r)
				if err != nil || len(got) != len(want) || (len(want) > 0 && !slices.Equal(got, want)) {
					t.Errorf("moved %v (%v), want %v", got, err, want)
				}
			}
			move := func(f, to string, paused bool, want ...string) {
				t.Helper()
				relink(AskRelink{From: f, To: to, IssueKeys: []string{"SPL-1"}, Paused: paused}, want...)
			}
			order := st.(FleetAskOrder)
			if _, err := order.SetFleetAskPriority(ctx, op, AskPrioritySet{Fleet: "main", AskID: second, By: by, Priority: 2}, later); err != nil {
				t.Fatal(err)
			}
			if _, err := order.MoveFleetAsk(ctx, op, AskMove{Fleet: "main", AskID: queued, Before: stays, After: claimed, By: by}, later); err != nil {
				t.Fatal(err)
			}
			was := map[string]askPlace{}
			for _, id := range []string{queued, second, claimed} {
				was[id] = placeOf(read(id))
			}
			if w := was[queued]; w.Pos != 3 || w.Rank == 0 || was[second].Prio != 2 || was[second].Pos != 1 || was[claimed].Pos != 4 {
				t.Fatalf("set up: %+v", was)
			}
			upd(claimed, "SPL-1", AskAck, later)
			if _, err := st.(TopicPauseStore).PauseTopicAsks(ctx, op, from, later, true); err != nil {
				t.Fatal(err)
			}
			for _, keys := range [][]string{nil, {}} {
				relink(AskRelink{From: from, To: to, IssueKeys: keys})
			}
			relink(AskRelink{From: uuid4(), To: to, IssueKeys: []string{"SPL-1"}})
			move(from, to, false, queued, second, claimed)
			check("moved", queued, "queued", to, 3)
			kept("moved", queued, was[queued])
			check("moved", second, "queued", to, 1)
			kept("moved", second, was[second])
			check("twin topic", stays, "queued", other, 2)
			check("claimed", claimed, "acked", to, 0)
			check("twin issue", issue2, "paused", from, 0)
			check("message", message, "acked", from, 0)
			for id, state := range map[string]string{done: "done", declined: "declined", dead: "dead"} {
				check("finished", id, state, from, 0)
			}
			upd(claimed, "SPL-1", AskQueue, later)
			check("released", claimed, "queued", to, 4)
			kept("released", claimed, was[claimed])
			move(from, to, false)
			move(to, from, true, queued, second, claimed)
			check("to a paused one", queued, "paused", from, 0)
			if _, err := st.(FleetAskRelinker).RelinkTopicAsks(ctx, AskRelink{AskTenant: op, From: from, To: from}); !errors.Is(err, ErrBadTopicTask) {
				t.Errorf("the same topic: %v", err)
			}
		})
	}
}
