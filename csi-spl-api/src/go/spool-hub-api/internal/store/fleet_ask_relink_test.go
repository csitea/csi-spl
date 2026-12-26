package store

import (
	"context"
	"errors"
	"slices"
	"testing"
	"time"
)

// C243 (SPL-9351, spec 153 3.45): the queue rows of a moved issue are linked
// to the new discussion and keep their place; a parked one is back in the
// queue at its old place. TWINS: another issue's row, another topic's row and
// an ask that never was in the queue stay. Memory and Postgres.
func TestRelinkTopicAsks(t *testing.T) {
	ctx, t0 := context.Background(), time.Date(2026, 12, 26, 10, 0, 0, 0, time.UTC)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			op, from, to, other := newTenant(t, st), uuid4(), uuid4(), uuid4()
			n := 0
			put := func(disc, key string, ops ...string) string {
				t.Helper()
				n++
				id, at := uuid4(), t0.Add(time.Duration(n)*time.Minute)
				if _, _, err := st.PutFleetAsk(ctx, op, FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task",
					From: "c-001@box-a", Topic: "dispatch-x", Discussion: disc, IssueKey: key, Summary: "ask"}, "box-a", at); err != nil {
					t.Fatal(err)
				}
				for _, o := range ops {
					if _, err := st.UpdateFleetAsk(ctx, op, AskUpdate{Fleet: "main", AskID: id, Op: o, By: "c-001@box-a", Class: "feature", IssueKey: key}, "box-a", at); err != nil {
						t.Fatalf("%s: %v", o, err)
					}
				}
				return id
			}
			queued, stays := put(from, "SPL-1", AskQueue), put(other, "SPL-1", AskQueue)
			second, claimed := put(from, "SPL-1", AskQueue), put(from, "SPL-1", AskQueue, AskAck)
			issue2, message := put(from, "SPL-2", AskQueue), put(from, "SPL-1", AskAck)
			read := func(id string) FleetAsk {
				t.Helper()
				as, err := st.ListFleetAsks(ctx, op, "main", "", false, t0.Add(time.Hour))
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
			move := func(f, to string, paused bool, want ...string) {
				t.Helper()
				slices.Sort(want)
				got, err := st.(FleetAskRelinker).RelinkTopicAsks(ctx, AskRelink{AskTenant: op, From: f, To: to, IssueKeys: []string{"SPL-1"}, Paused: paused, At: t0.Add(time.Hour)})
				if err != nil || !slices.Equal(got, want) {
					t.Errorf("moved %v (%v), want %v", got, err, want)
				}
			}
			if _, err := st.(TopicPauseStore).PauseTopicAsks(ctx, op, from, t0.Add(time.Hour), true); err != nil {
				t.Fatal(err)
			}
			move(from, to, false, queued, second, claimed)
			check("moved", queued, "queued", to, 1)
			check("twin topic", stays, "queued", other, 2)
			check("moved", second, "queued", to, 3)
			check("claimed", claimed, "acked", to, 0)
			check("twin issue", issue2, "paused", from, 0)
			check("message", message, "acked", from, 0)
			move(from, to, false)
			move(to, from, true, queued, second, claimed)
			check("to a paused one", queued, "paused", from, 0)
			if _, err := st.(FleetAskRelinker).RelinkTopicAsks(ctx, AskRelink{AskTenant: op, From: from, To: from}); !errors.Is(err, ErrBadTopicTask) {
				t.Errorf("the same topic: %v", err)
			}
		})
	}
}
