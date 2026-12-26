package store

import (
	"context"
	"errors"
	"testing"
	"time"
)

// testDisc is a discussion nobody set a priority on: a queue row always names
// one (SPL-9351).
const testDisc = "7e57d15c-0000-4000-8000-000000009351"

// rdb 0180 (owner HUM-10, t1 c9beaa77): a spawn request waits in a queue.
// queue takes an open ask to queued with enqueued_at and a position; the
// placer acks the head (placing), and either closes it done or, when the
// placement stalled, queues it again at the SAME place (enqueued_at is set
// once). Every later ask moves up when the head leaves. A queued ask stays in
// the open list whatever its age, and another tenant neither sees nor queues
// it. Run on Memory and Postgres.
func TestFleetAskQueue(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 10, 12, 2, 0, 0, 0, time.UTC)
	const (
		a1 = "a1a1a1a1-0000-4000-8000-000000000001"
		a2 = "a2a2a2a2-0000-4000-8000-000000000002"
		a3 = "a3a3a3a3-0000-4000-8000-000000000003"
	)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, st)
			other := newTenant(t, st)
			for i, id := range []string{a1, a2, a3} {
				if _, _, err := st.PutFleetAsk(ctx, tid, FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task", From: "c-002@box-b",
					Discussion: testDisc, Summary: "SPAWN REQUEST lane " + id[:2]}, "box-b", t0.Add(time.Duration(i)*time.Minute)); err != nil {
					t.Fatal(err)
				}
			}
			upd := func(id, op, place string, at time.Time) (FleetAsk, error) {
				u := AskUpdate{Fleet: "main", AskID: id, Op: op, By: "c-001@sat", Placement: place}
				if op == AskQueue {
					u.Class, u.IssueKey = "bug", "SPL-1"
				}
				return st.UpdateFleetAsk(ctx, tid, u, "sat", at)
			}
			queue := func(at time.Time) map[string]FleetAsk {
				t.Helper()
				as, err := st.ListFleetAsks(ctx, tid, "main", "orch", false, at)
				if err != nil {
					t.Fatal(err)
				}
				out := map[string]FleetAsk{}
				for _, a := range as {
					out[a.AskID] = a
				}
				return out
			}

			// a2 is queued first, then a1: the position is the queue's order, not the ask's age
			got, err := upd(a2, AskQueue, "claude:hub-pg-split", t0.Add(10*time.Minute))
			if err != nil || got.State != "queued" || !got.EnqueuedAt.Equal(t0.Add(10*time.Minute)) || got.Placement != "claude:hub-pg-split" || !got.Open() {
				t.Fatalf("queue a2: %+v %v", got, err)
			}
			if _, err = upd(a1, AskQueue, "", t0.Add(11*time.Minute)); err != nil {
				t.Fatal(err)
			}
			q := queue(t0.Add(12 * time.Minute))
			if q[a2].Position != 1 || q[a1].Position != 2 || q[a2].QueueLen != 2 || q[a3].Position != 0 || q[a3].State != "open" {
				t.Fatalf("positions: a2 %+v a1 %+v a3 %+v", q[a2], q[a1], q[a3])
			}
			// a day later a queued ask is still in the open list, still queued
			if q = queue(t0.Add(26 * time.Hour)); q[a2].State != "queued" || q[a1].State != "queued" || q[a1].Age < 24*time.Hour {
				t.Fatalf("a queued ask ages in place: %+v", q)
			}

			// the placer takes the head: a2 placing, a1 moves up to 1 of 1
			if got, err = upd(a2, AskAck, "", t0.Add(20*time.Minute)); err != nil || got.State != "acked" || got.EnqueuedAt.IsZero() {
				t.Fatalf("placing: %+v %v", got, err)
			}
			if q = queue(t0.Add(21 * time.Minute)); q[a1].Position != 1 || q[a1].QueueLen != 1 || q[a2].Position != 0 {
				t.Fatalf("head left: a1 %+v a2 %+v", q[a1], q[a2])
			}
			// the placement stalled: queued again, back at the head, placement kept
			if got, err = upd(a2, AskQueue, "", t0.Add(50*time.Minute)); err != nil || !got.EnqueuedAt.Equal(t0.Add(10*time.Minute)) || got.Placement != "claude:hub-pg-split" {
				t.Fatalf("re-queue: %+v %v", got, err)
			}
			if q = queue(t0.Add(51 * time.Minute)); q[a2].Position != 1 || q[a1].Position != 2 {
				t.Fatalf("a stalled placement keeps its place: a2 %+v a1 %+v", q[a2], q[a1])
			}
			// placed: done with the agent id, a1 is next
			if _, err = upd(a2, AskAck, "", t0.Add(52*time.Minute)); err != nil {
				t.Fatal(err)
			}
			got, err = st.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: a2, Op: AskDone, By: "c-001@sat", Reason: "placed: c-281@box-b"}, "sat", t0.Add(53*time.Minute))
			if err != nil || got.State != "done" || got.Reason != "placed: c-281@box-b" {
				t.Fatalf("placed: %+v %v", got, err)
			}
			if q = queue(t0.Add(54 * time.Minute)); q[a1].Position != 1 || q[a1].QueueLen != 1 {
				t.Fatalf("next: %+v", q[a1])
			}
			if _, err = upd(a2, AskQueue, "", t0.Add(55*time.Minute)); !errors.Is(err, ErrConflict) {
				t.Fatalf("a placed ask is not queued again: %v", err)
			}

			// another tenant: no rows, no queue op
			if as, _ := st.ListFleetAsks(ctx, other, "main", "", true, t0.Add(time.Hour)); len(as) != 0 {
				t.Fatalf("other tenant sees the queue: %+v", as)
			}
			if _, err := st.UpdateFleetAsk(ctx, other, AskUpdate{Fleet: "main", AskID: a1, Op: AskQueue, By: "c-001", Class: "bug"}, "x", t0.Add(time.Hour)); !errors.Is(err, ErrNotFound) {
				t.Fatalf("other tenant queues an ask: %v", err)
			}
		})
	}
}

// rdb 0195 (SPL-1817, owner HUM-10 t1 3209f8b8 msg 8cb6cc7d): the queue
// orders by class, ci, a flagged row (urgent bug, bypass feature), refactor,
// bug, feature, and only then by enqueued_at. The rows sit in a discussion
// set to 4: inside priority 3 the queue is strict FIFO since spec 150 row
// B15a (Q6 = A, TestFleetAskQueuePrio3NoClassJump). CONTROL: the rows are
// queued oldest-feature-first, so FIFO would put the feature at 1. A queue
// op with no class (none stored) is ErrAskClass, a re-queue with none keeps
// the stored one, and a flag its class does not take is refused. The bypass
// records who set it and when. Run on Memory and Postgres.
func TestFleetAskQueueClassOrder(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 10, 14, 8, 0, 0, 0, time.UTC)
	const (
		owner = "8cb6cc7d-7628-4ac3-be00-86e427bb3487"
		dP4   = "8cb6cc7d-90fa-4341-989e-ec3675da3744" // a discussion set to 4: the class order holds outside 3
	)
	ids := map[string]string{
		"feature": "f0f0f0f0-0000-4000-8000-000000000001", "bug": "b0b0b0b0-0000-4000-8000-000000000002",
		"refactor": "a0a0a0a0-0000-4000-8000-000000000003", "ci": "c0c0c0c0-0000-4000-8000-000000000004",
		"bypass": "e0e0e0e0-0000-4000-8000-000000000005", "none": "d0d0d0d0-0000-4000-8000-000000000006",
	}
	order := []string{"feature", "bug", "refactor", "ci", "bypass", "none"}
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, st)
			if _, err := st.(TopicPriorityStore).SetTopicPriority(ctx, tid, dP4, 4, "HUM-10", t0); err != nil {
				t.Fatal(err)
			}
			for i, k := range order {
				if _, _, err := st.PutFleetAsk(ctx, tid, FleetAsk{Fleet: "main", AskID: ids[k], Role: "orch", Kind: "task", From: "c-002@box-b",
					Topic: "dispatch-8cb6cc7d", Discussion: dP4, Summary: "SPAWN REQUEST " + k}, "box-b", t0.Add(time.Duration(i)*time.Minute)); err != nil {
					t.Fatal(err)
				}
			}
			q := func(k string, u AskUpdate, at time.Time) (FleetAsk, error) {
				u.Fleet, u.AskID, u.Op, u.By, u.IssueKey = "main", ids[k], AskQueue, "c-001@sat", "SPL-1"
				return st.UpdateFleetAsk(ctx, tid, u, "sat", at)
			}
			if got, err := q("none", AskUpdate{}, t0.Add(9*time.Minute)); !errors.Is(err, ErrAskClass) || got.State != "open" {
				t.Fatalf("a queue with no class: %+v %v", got, err)
			}
			if _, err := q("bug", AskUpdate{Class: "bug", Flag: "bypass", FlagMsg: owner}, t0.Add(9*time.Minute)); !errors.Is(err, ErrAskClass) {
				t.Fatalf("a bypass on a bug: %v", err)
			}
			for i, k := range []string{"feature", "bug", "refactor", "ci", "bypass"} {
				u := AskUpdate{Class: k}
				if k == "bypass" {
					u = AskUpdate{Class: "feature", Flag: "bypass", FlagMsg: owner}
				}
				if _, err := q(k, u, t0.Add(time.Duration(10+i)*time.Minute)); err != nil {
					t.Fatalf("queue %s: %v", k, err)
				}
			}
			pos := func() map[string]FleetAsk {
				t.Helper()
				as, err := st.ListFleetAsks(ctx, tid, "main", "orch", false, t0.Add(time.Hour))
				if err != nil {
					t.Fatal(err)
				}
				out := map[string]FleetAsk{}
				for k, id := range ids {
					for _, a := range as {
						if a.AskID == id {
							out[k] = a
						}
					}
				}
				return out
			}
			p := pos()
			for k, want := range map[string]int{"ci": 1, "bypass": 2, "refactor": 3, "bug": 4, "feature": 5, "none": 0} {
				if p[k].Position != want {
					t.Fatalf("%s at %d, want %d (FIFO would be feature first): %+v", k, p[k].Position, want, p)
				}
			}
			if b := p["bypass"]; b.Class != "feature" || b.Flag != "bypass" || b.FlagMsg != owner || b.FlagBy != "c-001@sat" || !b.FlagAt.Equal(t0.Add(14*time.Minute)) {
				t.Fatalf("the bypass record: %+v", b)
			}
			// the placer's stalled re-queue sends no class: the stored one stays
			if _, err := st.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: ids["refactor"], Op: AskAck, By: "c-001@sat"}, "sat", t0.Add(time.Hour)); err != nil {
				t.Fatal(err)
			}
			if got, err := q("refactor", AskUpdate{}, t0.Add(2*time.Hour)); err != nil || got.Class != "refactor" {
				t.Fatalf("re-queue keeps the class: %+v %v", got, err)
			}
			if p = pos(); p["refactor"].Position != 3 {
				t.Fatalf("re-queued refactor at %d", p["refactor"].Position)
			}
		})
	}
}

func TestCheckAskClass(t *testing.T) {
	const m = "8cb6cc7d-7628-4ac3-be00-86e427bb3487"
	for _, c := range [][3]string{{"", "", ""}, {"ci", "", ""}, {"refactor", "", ""}, {"bug", "urgent", ""}, {"feature", "bypass", m}} {
		if why := CheckAskClass(c[0], c[1], c[2]); why != "" {
			t.Fatalf("%v refused: %s", c, why)
		}
	}
	for _, c := range [][3]string{{"chore", "", ""}, {"Bug", "", ""}, {"feature", "fast", ""}, {"feature", "bypass", ""}, {"feature", "bypass", "8cb6cc7d"}, {"bug", "", m}} {
		if CheckAskClass(c[0], c[1], c[2]) == "" {
			t.Fatalf("%v accepted", c)
		}
	}
}

func TestCheckFleetAskQueue(t *testing.T) {
	if why := CheckFleetAskOp(AskQueue, "c-001@sat", ""); why != "" {
		t.Fatalf("queue refused: %s", why)
	}
	for _, p := range []string{"", "claude:hub-pg-split", "mistral:perf5-m1", "grok:a.b_c"} {
		if !AskPlacementRe.MatchString(p) {
			t.Fatalf("placement %q refused", p)
		}
	}
	for _, p := range []string{"claude", "Claude:x", "claude:", "claude:-x", "claude:x y", "claude:x;rm"} {
		if AskPlacementRe.MatchString(p) {
			t.Fatalf("placement %q accepted", p)
		}
	}
}

// Spec 150 row B9 (rdb 0241, SPL-4193; owner HUM-10 prd t1 0344254d, poll Q5
// answer A: "priority first: a priority 1 feature goes before a priority 3
// bug"). The queue ranks by the discussion's priority (rdb 0214, none = 3,
// the owner's default, msg f5ed1396, SPL-4367),
// then by class (except inside 3, spec 150 row B15a, Q6 = A), then by
// enqueued_at. Run on Memory and Postgres.
//
//   - C401: of two queued bugs, the one whose discussion is priority 1 is
//     position 1 although it was queued later. CONTROL: the rank ignores
//     priority (FIFO puts the older bug first).
//   - C402: asks with no discussion, or a discussion nobody set, rank at 3
//     in enqueued_at order (Q6 = A: no class jump inside 3): after a
//     priority 2 bug. CONTROL: a default that ranks first, or the old 5.
//   - C403: a priority 1 feature goes before a priority 2 bug. CONTROL: class
//     first (poll Q5 B) puts the bug first.
//   - spec 153 C121 (H3 A, SPL-6396): a ci row ranks as priority 1, first by
//     its class rank, whatever its own priority reads (ciNone 3, ciP4 4), so
//     trunk red never waits behind priority 1 rows. CONTROL: askPrio without
//     its ci line puts ciNone at 4 and ciP4 at 8.
func TestFleetAskQueuePriority(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 10, 29, 8, 0, 0, 0, time.UTC)
	const (
		dP1    = "0344254d-90fa-4341-989e-ec3675da3741" // a discussion set to 1
		dP2    = "0344254d-90fa-4341-989e-ec3675da3742" // a discussion set to 2
		dP4    = "0344254d-90fa-4341-989e-ec3675da3744" // a discussion set to 4
		dUnset = "0344254d-90fa-4341-989e-ec3675da3745" // a discussion nobody set
	)
	type row struct{ key, class, disc string }
	rows := []row{ // queued in this order, one minute apart
		{"bugOld", "bug", testDisc}, {"ciNone", "ci", testDisc}, {"refUnset", "refactor", dUnset},
		{"bugP2", "bug", dP2}, {"featP1", "feature", dP1}, {"bugP1", "bug", dP1}, {"featNone", "feature", testDisc}, {"ciP4", "ci", dP4},
	}
	ids := map[string]string{}
	for i, r := range rows {
		ids[r.key] = "b9b9b9b9-0000-4000-8000-00000000000" + string(rune('1'+i))
	}
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, st)
			for p, d := range map[int]string{1: dP1, 2: dP2, 4: dP4} {
				if _, err := st.(TopicPriorityStore).SetTopicPriority(ctx, tid, d, p, "HUM-10", t0); err != nil {
					t.Fatal(err)
				}
			}
			for i, r := range rows {
				at := t0.Add(time.Duration(i) * time.Minute)
				got, _, err := st.PutFleetAsk(ctx, tid, FleetAsk{Fleet: "main", AskID: ids[r.key], Role: "orch", Kind: "task", From: "c-002@box-b",
					Topic: "dispatch-0344254d", Discussion: r.disc, Summary: "SPAWN REQUEST " + r.key}, "box-b", at)
				if err != nil || got.Discussion != r.disc {
					t.Fatalf("put %s: discussion %q, want %q: %v", r.key, got.Discussion, r.disc, err)
				}
				if _, err := st.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: ids[r.key], Op: AskQueue, By: "c-001@sat", Class: r.class, IssueKey: "SPL-1"}, "sat", at); err != nil {
					t.Fatalf("queue %s: %v", r.key, err)
				}
			}
			as, err := st.ListFleetAsks(ctx, tid, "main", "orch", false, t0.Add(time.Hour))
			if err != nil {
				t.Fatal(err)
			}
			got := map[string]FleetAsk{}
			for k, id := range ids {
				for _, a := range as {
					if a.AskID == id {
						got[k] = a
					}
				}
			}
			want := map[string][2]int{ // position, priority
				"ciNone": {1, 3}, "ciP4": {2, 4}, // C121: a ci row ranks as priority 1, its own priority still reads
				"bugP1": {3, 1}, "featP1": {4, 1}, // C401: the priority 1 bug before the older bugs; the class orders within 1
				"bugP2":  {5, 2},                                         // C403: a priority 2 bug after the priority 1 feature
				"bugOld": {6, 3}, "refUnset": {7, 3}, "featNone": {8, 3}, // C402: queue order at the unset 3, after a 2 (SPL-4367, Q6 = A)
			}
			for k, w := range want {
				if got[k].Position != w[0] || got[k].Priority != w[1] || got[k].QueueLen != len(rows) {
					t.Errorf("%s at %d priority %d, want %d priority %d", k, got[k].Position, got[k].Priority, w[0], w[1])
				}
			}
			// another tenant's priority on the same topic id moves nothing here
			other := newTenant(t, st)
			if _, err := st.(TopicPriorityStore).SetTopicPriority(ctx, other, dUnset, 1, "HUM-10", t0); err != nil {
				t.Fatal(err)
			}
			if as, _ = st.ListFleetAsks(ctx, tid, "main", "orch", false, t0.Add(time.Hour)); len(as) == 0 {
				t.Fatal("empty list")
			}
			for _, a := range as {
				if a.AskID == ids["refUnset"] && (a.Priority != unsetTopicPriority || a.Position != 7) {
					t.Fatalf("another workspace's priority leaked: %+v", a)
				}
			}
		})
	}
}

// Spec 150 row B10b (SPL-4654, holder c-002 msg e9ef352f): an ask is on the hub
// before do_spl_spawn_enqueue names its discussion, so a put on an existing row
// fills discussion while it is NULL and never overwrites one; created stays
// false and nothing else of the row moves. CONTROLS: DO NOTHING leaves it
// empty; an unconditional update overwrites the first value. Memory and Postgres.
func TestFleetAskPutFillsDiscussion(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 11, 2, 8, 0, 0, 0, time.UTC)
	const (
		id     = "b10bb10b-0000-4000-8000-000000000001"
		first  = "59f725e4-08ca-4e6e-8490-1902a708eba3"
		second = "59f725e4-08ca-4e6e-8490-1902a708eba4"
	)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, st)
			base := FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task", From: "c-002@box-b", Topic: "spawn-x", Summary: "SPAWN REQUEST"}
			if got, created, err := st.PutFleetAsk(ctx, tid, base, "box-b", t0); err != nil || !created || got.Discussion != "" {
				t.Fatalf("first put: %+v created %v: %v", got, created, err)
			}
			for _, c := range []struct{ name, disc, want string }{
				{"no discussion leaves it NULL", "", ""},
				{"fills NULL", first, first},
				{"never overwrites", second, first},
				{"an empty put never clears", "", first},
			} {
				a := base
				a.Discussion, a.Summary = c.disc, "a replay never changes the rest"
				got, created, err := st.PutFleetAsk(ctx, tid, a, "box-c", t0.Add(time.Hour))
				if err != nil || created || got.Discussion != c.want {
					t.Errorf("%s: discussion %q created %v, want %q false: %v", c.name, got.Discussion, created, c.want, err)
				}
				if got.Summary != base.Summary || got.WriterBox != "box-b" || !got.UpdatedAt.Equal(t0) {
					t.Errorf("%s: the put moved the row: %+v", c.name, got)
				}
			}
		})
	}
}

func TestCheckFleetAskDiscussion(t *testing.T) {
	a := FleetAsk{Fleet: "main", AskID: "b9b9b9b9-0000-4000-8000-000000000001", Role: "orch", Kind: "task", From: "c-002", Topic: "dispatch-0344254d"}
	for _, d := range []string{"", "0344254d-90fa-4341-989e-ec3675da374d"} {
		if a.Discussion = d; CheckFleetAsk(a) != "" {
			t.Fatalf("discussion %q refused: %s", d, CheckFleetAsk(a))
		}
	}
	for _, d := range []string{"0344254d", "0344254D-90FA-4341-989E-EC3675DA374D", "dispatch-0344254d", "not a uuid"} {
		if a.Discussion = d; CheckFleetAsk(a) == "" {
			t.Fatalf("discussion %q accepted", d)
		}
	}
}

// R7 W2 (spec 153 Q2): a move plans over the role's locked queued rows; when
// the moved row is not among them (it left the queue before the lock) the
// plan is refused with ErrAskNotQueued and writes nothing. RED on 49e47aa76:
// askPlanMove planned with a zero moved row and ranked the block's first row.
func TestAskPlanMoveNotInQueue(t *testing.T) {
	t0 := time.Date(2026, 11, 24, 18, 0, 0, 0, time.UTC)
	queue := []FleetAsk{
		{AskID: "b1", Class: "feature", State: "queued", EnqueuedAt: t0},
		{AskID: "b2", Class: "feature", State: "queued", EnqueuedAt: t0.Add(time.Minute)},
	}
	w, err := askPlanMove(queue, AskMove{AskID: "gone", Before: "b1", After: "b2", By: "HUM-1"}, t0)
	if !errors.Is(err, ErrAskNotQueued) || len(w) != 0 {
		t.Fatalf("got %d writes, %v; want none, ErrAskNotQueued", len(w), err)
	}
}

// R7 W2 on Postgres: the ask is placed (another transaction takes it off the
// queue) while a priority PUT or a move waits for its row lock. Both answer
// ErrAskNotQueued and write no priority, rank or rank_by on any row. RED on
// 49e47aa76: the set read the row unlocked and its UPDATE had no state guard
// (nil error, the placed row got a priority); the move planned without the
// moved row and wrote a rank_by onto a row nobody dragged.
func TestFleetAskOrderPlacedWhileWaiting(t *testing.T) {
	ctx := context.Background()
	t0 := time.Now().UTC().Add(-time.Hour)
	pg, ok := drivers(t)["postgres"].(*Postgres)
	if !ok {
		t.Skip("Postgres only: Memory runs an order op under one mutex (SPOOL_TEST_PG_DSN unset)")
	}
	for _, op := range []string{"priority", "move"} {
		t.Run(op, func(t *testing.T) {
			tid := newTenant(t, pg)
			ids := []string{"b1b1b1b1-0000-4000-8000-000000000001", "b2b2b2b2-0000-4000-8000-000000000002", "b3b3b3b3-0000-4000-8000-000000000003"}
			for i, id := range ids {
				at := t0.Add(time.Duration(i) * time.Minute)
				if _, _, err := pg.PutFleetAsk(ctx, tid, FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task",
					From: "c-002@box-b", Discussion: testDisc, Summary: "SPAWN REQUEST " + id}, "box-b", at); err != nil {
					t.Fatal(err)
				}
				if _, err := pg.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: id, Op: AskQueue, By: "c-001@sat",
					Class: "feature", IssueKey: "SPL-1"}, "sat", at.Add(time.Second)); err != nil {
					t.Fatal(err)
				}
			}
			moved := ids[2]
			tx, err := pg.pool.Begin(ctx)
			if err != nil {
				t.Fatal(err)
			}
			defer func() { _ = tx.Rollback(ctx) }()
			if _, err := tx.Exec(ctx, budgeted(ctx, pgScopeTenant), tid); err != nil {
				t.Fatal(err)
			}
			if _, err := tx.Exec(ctx, `UPDATE fleet_asks SET state = 'acked' WHERE tenant_id = $1 AND fleet = 'main' AND ask_id = $2`,
				tid, moved); err != nil {
				t.Fatal(err)
			}
			done := make(chan error, 1)
			go func() {
				var err error
				if op == "priority" {
					_, err = pg.SetFleetAskPriority(ctx, tid, AskPrioritySet{Fleet: "main", AskID: moved, By: "HUM-1", Priority: 1}, time.Now().UTC())
				} else {
					_, err = pg.MoveFleetAsk(ctx, tid, AskMove{Fleet: "main", AskID: moved, Before: ids[0], After: ids[1], By: "HUM-1"}, time.Now().UTC())
				}
				done <- err
			}()
			waitForAskLockWait(t, pg)
			if err := tx.Commit(ctx); err != nil {
				t.Fatal(err)
			}
			if err := <-done; !errors.Is(err, ErrAskNotQueued) {
				t.Fatalf("%s of an ask placed while it waited: %v, want ErrAskNotQueued", op, err)
			}
			as, err := pg.ListFleetAsks(ctx, tid, "main", "orch", true, time.Now().UTC())
			if err != nil {
				t.Fatal(err)
			}
			for _, a := range as {
				if a.OwnPriority != 0 || a.QueueRank != 0 || a.RankBy != "" {
					t.Errorf("%s: ask %s got priority %d rank %d by %q", op, a.AskID, a.OwnPriority, a.QueueRank, a.RankBy)
				}
			}
		})
	}
}

// waitForAskLockWait waits until a session waits for a fleet_asks row lock.
func waitForAskLockWait(t *testing.T, pg *Postgres) {
	t.Helper()
	for end := time.Now().Add(10 * time.Second); time.Now().Before(end); time.Sleep(20 * time.Millisecond) {
		var n int
		if err := pg.pool.QueryRow(context.Background(), `SELECT count(*) FROM pg_stat_activity
			WHERE datname = current_database() AND wait_event_type = 'Lock' AND query LIKE '%fleet_asks%'`).Scan(&n); err != nil {
			t.Fatal(err)
		}
		if n > 0 {
			return
		}
	}
	t.Fatal("no order op waited for the fleet_asks row lock within 10 s")
}

// Spec 150 row B15a, case C412 store half (owner poll 42eb27c6 Q6 = A, msg
// 9b05df65): inside priority 3 the queue is strict FIFO, QueueRank then
// EnqueuedAt then AskID; the class rank (refactor, bug, feature, a flagged
// row) never lets a row jump another priority 3 row, whether its 3 is the
// default, an unset discussion or a discussion set to 3. Outside 3 the class
// order still holds: the priority 4 bug goes before the older priority 4
// feature. CONTROL: askBefore with its askQueueRank step for priority 3 (the
// code before B15a) puts the urgent bug at 1 and the oldest feature at 4.
// Memory and Postgres.
func TestFleetAskQueuePrio3NoClassJump(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 11, 26, 8, 0, 0, 0, time.UTC)
	const (
		dP3    = "c412c412-90fa-4341-989e-ec3675da3743" // a discussion set to 3
		dP4    = "c412c412-90fa-4341-989e-ec3675da3744" // a discussion set to 4
		dUnset = "c412c412-90fa-4341-989e-ec3675da3745" // a discussion nobody set
	)
	type row struct{ key, class, flag, disc string }
	rows := []row{ // queued in this order, one minute apart
		{"featOld", "feature", "", testDisc}, {"bugUnset", "bug", "", dUnset}, {"refP3", "refactor", "", dP3},
		{"urgentBug", "bug", "urgent", testDisc}, {"featP4", "feature", "", dP4}, {"bugP4", "bug", "", dP4},
	}
	ids := map[string]string{}
	for i, r := range rows {
		ids[r.key] = "c412c412-0000-4000-8000-00000000000" + string(rune('1'+i))
	}
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, st)
			for p, d := range map[int]string{3: dP3, 4: dP4} {
				if _, err := st.(TopicPriorityStore).SetTopicPriority(ctx, tid, d, p, "HUM-10", t0); err != nil {
					t.Fatal(err)
				}
			}
			for i, r := range rows {
				at := t0.Add(time.Duration(i) * time.Minute)
				if _, _, err := st.PutFleetAsk(ctx, tid, FleetAsk{Fleet: "main", AskID: ids[r.key], Role: "orch", Kind: "task", From: "c-002@box-b",
					Topic: "dispatch-c412c412", Discussion: r.disc, Summary: "SPAWN REQUEST " + r.key}, "box-b", at); err != nil {
					t.Fatalf("put %s: %v", r.key, err)
				}
				if _, err := st.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: ids[r.key], Op: AskQueue, By: "c-001@sat",
					Class: r.class, Flag: r.flag, IssueKey: "SPL-1"}, "sat", at); err != nil {
					t.Fatalf("queue %s: %v", r.key, err)
				}
			}
			as, err := st.ListFleetAsks(ctx, tid, "main", "orch", false, t0.Add(time.Hour))
			if err != nil {
				t.Fatal(err)
			}
			got := map[string]FleetAsk{}
			for k, id := range ids {
				for _, a := range as {
					if a.AskID == id {
						got[k] = a
					}
				}
			}
			want := map[string][2]int{ // position, priority
				"featOld": {1, 3}, "bugUnset": {2, 3}, "refP3": {3, 3}, "urgentBug": {4, 3}, // Q6 = A: queue order inside 3
				"bugP4": {5, 4}, "featP4": {6, 4}, // the class order still holds inside 4
			}
			for k, w := range want {
				if got[k].Position != w[0] || got[k].Priority != w[1] || got[k].QueueLen != len(rows) {
					t.Errorf("%s at %d priority %d, want %d priority %d", k, got[k].Position, got[k].Priority, w[0], w[1])
				}
			}
		})
	}
}

func TestFleetAskPauseOp(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 2, 11, 0, 0, 0, time.UTC)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, st)
			a1, a2 := uuid4(), uuid4()
			for i, id := range []string{a1, a2} {
				at := t0.Add(time.Duration(i) * time.Minute)
				if _, _, err := st.PutFleetAsk(ctx, tid, FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task",
					From: "c-001@box-a", Topic: "dispatch-deadbeef", Discussion: testDisc, Summary: "spawn"}, "box-a", at); err != nil {
					t.Fatal(err)
				}
				if _, err := st.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: id, Op: AskQueue, By: "c-001@box-a", Class: "feature", IssueKey: "SPL-1"}, "box-a", at); err != nil {
					t.Fatal(err)
				}
			}
			got, err := st.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: a1, Op: AskPause, By: "c-001@box-a"}, "box-a", t0.Add(5*time.Minute))
			if err != nil || got.State != "paused" {
				t.Fatalf("pause op = %+v, err=%v", got, err)
			}
			if _, err := st.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: a1, Op: AskAck, By: "c-001@box-a"}, "box-a", t0.Add(6*time.Minute)); !errors.Is(err, ErrAskRole) {
				t.Fatalf("ack paused err = %v, want ErrAskRole", err)
			}
			tRe := t0.Add(10 * time.Minute)
			re, err := st.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: a1, Op: AskQueue, By: "c-001@box-a"}, "box-a", tRe)
			if err != nil || re.State != "queued" || !re.EnqueuedAt.Equal(tRe) {
				t.Fatalf("requeue paused = %+v, err=%v", re, err)
			}
		})
	}
}
