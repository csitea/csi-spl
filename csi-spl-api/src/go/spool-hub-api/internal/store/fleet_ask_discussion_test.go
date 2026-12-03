package store

import (
	"context"
	"slices"
	"strings"
	"testing"
	"time"
)

// TestFleetsWithDiscussionAsks (spec 186 7.1.9 definition 4, SPL-7064): the
// fleets holding an open or queued ask of a discussion; an acked, a closed
// or an od ask, another discussion's and another workspace's never count.
func TestFleetsWithDiscussionAsks(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 2, 15, 0, 0, 0, time.UTC)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid, other := newTenant(t, st), newTenant(t, st)
			d, e := uuid4(), uuid4()
			ds := st.(AskDiscussionFleets)
			put := func(tenant, fleet, role, disc string) string {
				t.Helper()
				id := uuid4()
				if _, _, err := st.PutFleetAsk(ctx, tenant, FleetAsk{Fleet: fleet, AskID: id, Role: role, Kind: "task", From: "c-002@box-b",
					Summary: "SPAWN REQUEST " + id[:8], Discussion: disc}, "box-b", t0); err != nil {
					t.Fatal(err)
				}
				return id
			}
			op := func(fleet, id, o string) {
				t.Helper()
				u := AskUpdate{Fleet: fleet, AskID: id, Op: o, By: "c-001@box-b", Reason: "r"}
				if o == AskQueue {
					u.Class = "bug"
				}
				if _, err := st.UpdateFleetAsk(ctx, tid, u, "box-b", t0.Add(time.Minute)); err != nil {
					t.Fatalf("%s %s: %v", o, id, err)
				}
			}
			if got, err := ds.FleetsWithDiscussionAsks(ctx, tid, d); err != nil || len(got) != 0 {
				t.Fatalf("no ask yet: %v %v", got, err)
			}
			put(tid, "main", "orch", d)                       // open
			op("west", put(tid, "west", "orch", d), AskQueue) // queued
			op("acked", put(tid, "acked", "orch", d), AskAck) // acked: not a discard's
			op("done", put(tid, "done", "orch", d), AskDone)  // closed
			put(tid, "pool", OdRole, d)                       // an od job
			put(tid, "else", "orch", e)                       // another discussion
			put(other, "theirs", "orch", d)                   // another workspace
			got, err := ds.FleetsWithDiscussionAsks(ctx, tid, strings.ToUpper(d))
			if err != nil {
				t.Fatal(err)
			}
			if want := []string{"main", "west"}; !slices.Equal(got, want) {
				t.Fatalf("fleets %v, want %v", got, want)
			}
			as, err := st.ListFleetAsks(ctx, tid, "west", "", false, t0.Add(2*time.Minute))
			if err != nil {
				t.Fatal(err)
			}
			if n := len(DiscardableAsks(as, d)); n != 1 {
				t.Fatalf("west discardable %d, want 1", n)
			}
			if got, err = ds.FleetsWithDiscussionAsks(ctx, tid, "dispatch-12345678"); err != nil || len(got) != 0 {
				t.Fatalf("a non-uuid discussion: %v %v", got, err)
			}
		})
	}
}
