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

// TestRelinkTopicAsksKeepsHandPause (SPL-9351): a row paused by hand moves with
// its issue at its place but stays paused with its mark, under a live and under
// a paused discussion, until a queue op; a row that a topic parked and an old
// paused row with no mark are queued by the move. RED CONTROL: drop
// askPausedByHand from RelinkTopicAsks and pgRelinkAsks.
func TestRelinkTopicAsksKeepsHandPause(t *testing.T) {
	ctx, t0 := context.Background(), time.Date(2026, 12, 28, 10, 0, 0, 0, time.UTC)
	const hand, unhand, park, off, on, move, moveOff, back = "hand", "unhand", "park", "off", "on", "move", "move to a paused one", "back"
	cases := []struct {
		name, want string
		steps      []string
	}{
		{"by hand", "paused", []string{hand, move}},
		{"by hand, the old topic paused too", "paused", []string{hand, off, move}},
		{"by hand, to a paused one that is resumed", "paused", []string{hand, moveOff, on}},
		{"by hand, moved twice", "paused", []string{hand, move, back, move}},
		{"by hand, moved back", "paused", []string{hand, move, back}},
		{"by hand, queued by hand after the move", "queued", []string{hand, move, unhand}},
		{"parked by the topic, to a paused one that is resumed", "queued", []string{off, moveOff, on}},
		{"parked by the park action (no mark, as an old row)", "queued", []string{park, move}},
	}
	for name, st := range drivers(t) {
		for _, c := range cases {
			t.Run(name+"/"+c.name, func(t *testing.T) {
				op, id, at, here, there := newTenant(t, st), uuid4(), t0, uuid4(), uuid4()
				must := func(_ any, err error) {
					t.Helper()
					if err != nil {
						t.Fatal(err)
					}
				}
				upd := func(o, reason string) {
					t.Helper()
					must(st.UpdateFleetAsk(ctx, op, AskUpdate{Fleet: "main", AskID: id, Op: o, By: "c-001@box-a", Class: "feature", IssueKey: "SPL-1", Reason: reason}, "box-a", at))
				}
				read := func() FleetAsk {
					t.Helper()
					as, err := st.ListFleetAsks(ctx, op, "main", "orch", false, at)
					if err != nil || len(as) != 1 {
						t.Fatalf("list = %+v, err=%v", as, err)
					}
					return as[0]
				}
				_, _, err := st.PutFleetAsk(ctx, op, FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task", From: "c-001@box-a",
					Topic: "dispatch-x", Discussion: here, IssueKey: "SPL-1", Summary: "ask"}, "box-a", at)
				must(nil, err)
				upd(AskQueue, "")
				must(st.(FleetAskOrder).SetFleetAskPriority(ctx, op, AskPrioritySet{Fleet: "main", AskID: id, By: "c-001@box-a", Priority: 2}, at))
				for _, step := range c.steps {
					at = at.Add(time.Minute)
					switch step {
					case hand:
						upd(AskPause, "")
					case park:
						upd(AskPause, AskParkReason)
					case unhand:
						upd(AskQueue, "")
					case off, on:
						must(st.(TopicPauseStore).PauseTopicAsks(ctx, op, here, at, step == off))
					default:
						was := placeOf(read())
						ids, err := st.(FleetAskRelinker).RelinkTopicAsks(ctx, AskRelink{AskTenant: op, From: here, To: there, IssueKeys: []string{"SPL-1"}, Paused: step == moveOff, At: at})
						must(nil, err)
						here, there = there, here
						got := read()
						was.Pos = int64(got.Position)
						if len(ids) != 1 || got.Discussion != here || placeOf(got) != was {
							t.Errorf("%s: moved %v to %s at %+v, want %s at %+v", step, ids, got.Discussion, placeOf(got), here, was)
						}
					}
				}
				if a := read(); a.State != c.want || (a.HoldReason == AskHandPaused) != (c.want == "paused") {
					t.Errorf("state = %s (hold %q), want %s", a.State, a.HoldReason, c.want)
				}
			})
		}
	}
}
