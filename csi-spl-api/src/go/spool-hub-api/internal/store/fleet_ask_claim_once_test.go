package store

import (
	"context"
	"errors"
	"sync"
	"testing"
	"time"
)

// SPL-9991 (spec 157 4.19.6, row J6): a claim with OnlyQueued takes a row
// only while it is queued. Two claims by ONE id at the same moment: one wins,
// the other is refused ask_held; a later retry too. Without the field a
// second claim by the same id is still accepted (old callers). An open row
// refuses the conditioned claim (ErrAskRole), a closed one ErrConflict. Run
// on Memory and Postgres.
func TestFleetAskClaimOnce(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 29, 9, 0, 0, 0, time.UTC)
	const (
		q1 = "c1c1c1c1-0000-4000-8000-000000009991"
		q2 = "c2c2c2c2-0000-4000-8000-000000009991"
		op = "c3c3c3c3-0000-4000-8000-000000009991"
	)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, st)
			for _, id := range []string{q1, q2, op} {
				if _, _, err := st.PutFleetAsk(ctx, tid, FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task", From: "c-002@box-b",
					Discussion: testDisc, Summary: "SPAWN REQUEST " + id[:2]}, "box-b", t0); err != nil {
					t.Fatal(err)
				}
			}
			upd := func(id, o string, only bool) (FleetAsk, error) {
				u := AskUpdate{Fleet: "main", AskID: id, Op: o, By: "c-001@box-a", OnlyQueued: only}
				if o == AskQueue {
					u.Class, u.IssueKey = "feature", "SPL-1"
				}
				return st.UpdateFleetAsk(ctx, tid, u, "box-a", t0.Add(time.Minute))
			}
			for _, id := range []string{q1, q2} {
				if _, err := upd(id, AskQueue, false); err != nil {
					t.Fatal(err)
				}
			}
			// two claims by one id at once, the condition set: exactly one wins
			errs := make([]error, 2)
			var wg sync.WaitGroup
			for i := range errs {
				wg.Add(1)
				go func(i int) { defer wg.Done(); _, errs[i] = upd(q1, AskAck, true) }(i)
			}
			wg.Wait()
			won, held := 0, 0
			for _, err := range errs {
				switch {
				case err == nil:
					won++
				case errors.Is(err, ErrAskHeld):
					held++
				default:
					t.Fatalf("claim: %v", err)
				}
			}
			if won != 1 || held != 1 {
				t.Fatalf("two claims at once: %d won, %d refused; want 1 and 1", won, held)
			}
			// a retry after a lost answer is refused too; the row names its holder.
			// The same as N3 of the plan's review: the placer claims, then
			// spawn-window.sh claims again by the same id; with the condition on
			// that second claim refuses the box's own start, so a placer that
			// sets it launches with SPAWN_ASK_CLAIM=0 (spec 157 4.19.10 J6)
			if got, err := upd(q1, AskAck, true); !errors.Is(err, ErrAskHeld) || got.AckedBy != "c-001@box-a" {
				t.Fatalf("retry: %v acked_by %q", err, got.AckedBy)
			}
			// without the field: today's behaviour, the same id claims again
			if _, err := upd(q2, AskAck, false); err != nil {
				t.Fatal(err)
			}
			if _, err := upd(q2, AskAck, false); err != nil {
				t.Fatalf("old caller's second claim: %v, want accepted", err)
			}
			// an open (never queued) row refuses the conditioned claim
			if _, err := upd(op, AskAck, true); !errors.Is(err, ErrAskRole) {
				t.Fatalf("open row: %v, want ErrAskRole", err)
			}
			// a closed row: ErrConflict, as for every op
			if _, err := upd(q2, AskDone, false); err != nil {
				t.Fatal(err)
			}
			if _, err := upd(q2, AskAck, true); !errors.Is(err, ErrConflict) {
				t.Fatalf("closed row: %v, want ErrConflict", err)
			}
		})
	}
}
