package hub_test

import (
	"context"
	"encoding/json"
	"fmt"
	"sync"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 206 held-markers section 5 item 5, part 1 (SPL-8690): ask_op holds
// replaces the whole map, so two writers that each own different asks (the
// dispatch holder's holds_send and a box's own P1 hold, home_p1_send) wipe
// each other's holds: the later send wins. ask_op holds_merge writes only
// the asks it names. On the memory store and on Postgres under
// SPOOL_TEST_PG_DSN (PRE_PUSH_TIER=full).
//
// RED on origin/master: TestFleetAskHoldsWholeMapRace passes there (it pins
// the gap); TestFleetAskOpHoldsMerge fails (holds_merge is an unknown
// ask_op); TestFleetAskHoldsMergeTwoWriters fails (store.AskHolds has no
// Merge, so it does not build), and with Merge ignored in askPlanHolds each
// writer clears the other's asks.

func holdsSend(t *testing.T, r *orderRig, op string, holds map[string]string) ([]any, error) {
	t.Helper()
	raw, _ := json.Marshal(map[string]any{"by": "c-001", "holds": holds})
	out, err := r.b.c.Ask(context.Background(), op, "main", raw)
	got := map[string]any{}
	json.Unmarshal(out, &got) //nolint:errcheck
	asks, _ := got["asks"].([]any)
	return asks, err
}

func holdsNow(t *testing.T, r *orderRig) map[string]string {
	t.Helper()
	out := map[string]string{}
	for _, row := range getQueue(t, r, "").Rows {
		out[row.AskID] = row.HoldReason
	}
	return out
}

// The gap, pinned: two whole-map holds writers with different asks; the
// second send clears the first writer's hold.
func TestFleetAskHoldsWholeMapRace(t *testing.T) {
	r := newOrderRig(t)
	a, b := r.queue(t, "bug", ""), r.queue(t, "feature", "")
	if _, err := holdsSend(t, r, "holds", map[string]string{a: "held: waiting on SPL-1"}); err != nil {
		t.Fatal(err)
	}
	if _, err := holdsSend(t, r, "holds", map[string]string{b: "p1 hold"}); err != nil {
		t.Fatal(err)
	}
	if h := holdsNow(t, r); h[a] != "" || h[b] != "p1 hold" {
		t.Fatalf("holds is a whole map: the second send clears a; got %v", h)
	}
}

// holds_merge: a named ask gets its reason, an empty reason clears it, an
// ask the map leaves out keeps its reason; the same map again writes
// nothing; an unknown id is ignored; holds is unchanged.
func TestFleetAskOpHoldsMerge(t *testing.T) {
	r := newOrderRig(t)
	a, b, c := r.queue(t, "bug", ""), r.queue(t, "feature", ""), r.queue(t, "feature", "")
	ra, rb := "held: waiting on SPL-1", "p1 hold: SPL-2 first"
	if w, err := holdsSend(t, r, "holds", map[string]string{a: ra}); err != nil || len(w) != 1 {
		t.Fatalf("holder's whole map: wrote %d, %v; want 1", len(w), err)
	}
	if w, err := holdsSend(t, r, "holds_merge", map[string]string{b: rb}); err != nil || len(w) != 1 {
		t.Fatalf("box merge of b: wrote %d, %v; want 1", len(w), err)
	}
	if h := holdsNow(t, r); h[a] != ra || h[b] != rb || h[c] != "" {
		t.Fatalf("after the merge a keeps its hold: %v", h)
	}
	if w, err := holdsSend(t, r, "holds_merge", map[string]string{b: rb}); err != nil || len(w) != 0 {
		t.Fatalf("the same merge again: wrote %d, %v; want none", len(w), err)
	}
	if w, err := holdsSend(t, r, "holds_merge", map[string]string{uuidV4(): "not in line"}); err != nil || len(w) != 0 {
		t.Fatalf("an unknown key: wrote %d, %v; want none (ignored, nothing else cleared)", len(w), err)
	}
	if w, err := holdsSend(t, r, "holds_merge", map[string]string{b: ""}); err != nil || len(w) != 1 {
		t.Fatalf("clear b: wrote %d, %v; want 1", len(w), err)
	}
	if h := holdsNow(t, r); h[a] != ra || h[b] != "" {
		t.Fatalf("after clearing b, a keeps its hold: %v", h)
	}
	if w, err := holdsSend(t, r, "holds_merge", map[string]string{}); err != nil || len(w) != 0 {
		t.Fatalf("an empty merge: wrote %d, %v; want none", len(w), err)
	}
	for name, bad := range map[string]map[string]string{
		"a key that is no uuid": {"nope": "x"},
		"a two-line reason":     {a: "one\ntwo"},
	} {
		if _, err := holdsSend(t, r, "holds_merge", bad); err == nil {
			t.Errorf("%s was taken", name)
		}
	}
	if _, err := holdsSend(t, r, "holds", map[string]string{a: ""}); err == nil {
		t.Error("holds took an empty reason; only holds_merge clears by an empty reason")
	}
	if w, err := holdsSend(t, r, "holds", map[string]string{}); err != nil || len(w) != 1 {
		t.Fatalf("holds {} still clears every hold: wrote %d, %v; want 1 (a)", len(w), err)
	}
}

// Two writers at once (skill shared-state-two-writer-test): writers that
// merge disjoint asks of one line, started together, each keep their holds.
// The store reads the line and writes it in one transaction (Postgres: the
// line FOR UPDATE; Memory: under its mutex), and a merge writes only its own
// asks, so no writer clears another's.
func TestFleetAskHoldsMergeTwoWriters(t *testing.T) {
	r := newOrderRig(t)
	st, ok := r.e.st.(store.FleetAskHolder)
	if !ok {
		t.Fatal("the test store keeps no hold reasons")
	}
	const writers, each = 2, 4
	ids := make([][]string, writers)
	for w := range ids {
		for range each {
			ids[w] = append(ids[w], r.queue(t, "feature", ""))
		}
	}
	for round := range 3 {
		var wg sync.WaitGroup
		start := make(chan struct{})
		errs := make([]error, writers)
		for w := range writers {
			wg.Add(1)
			go func() {
				defer wg.Done()
				m := map[string]string{}
				for _, id := range ids[w] {
					m[id] = fmt.Sprintf("writer %d round %d", w, round)
				}
				<-start
				_, errs[w] = st.SetFleetAskHolds(context.Background(), r.op,
					store.AskHolds{Fleet: "main", Role: "orch", Holds: m, Merge: true}, time.Now().UTC())
			}()
		}
		close(start)
		wg.Wait()
		for w, err := range errs {
			if err != nil {
				t.Fatalf("round %d writer %d: %v", round, w, err)
			}
		}
		h := holdsNow(t, r)
		for w := range writers {
			for _, id := range ids[w] {
				if want := fmt.Sprintf("writer %d round %d", w, round); h[id] != want {
					t.Fatalf("round %d: ask %s of writer %d reads %q, want %q", round, id[:8], w, h[id], want)
				}
			}
		}
	}
}
