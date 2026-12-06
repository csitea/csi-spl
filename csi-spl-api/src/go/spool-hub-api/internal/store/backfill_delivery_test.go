package store

import (
	"context"
	"testing"
	"time"
)

// TestRecordBackfillDeliveries (SPL-7368): a back-filled post gets a sent,
// acked delivery row for the box it went to, so that box's tail
// (BoxTaskEnvelopes) returns it. Controls: another box still reads nothing,
// a live queued row is left queued (the live path still sends it to every
// agent of the box), a second call adds nothing, the acked row is never
// re-sent (UnackedFor), and an unknown message is refused.
func TestRecordBackfillDeliveries(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			bf, ok := s.(Backfills)
			if !ok {
				t.Fatal("store does not implement Backfills")
			}
			ctx := context.Background()
			tid := newTenant(t, s)
			now := time.Now().UTC().Truncate(time.Microsecond)
			task := uuid4()
			m := msgFor(tid, task, "box-b", now, now, uuid4())
			if ins, err := s.InsertMessage(ctx, m); err != nil || !ins {
				t.Fatalf("insert: %v %v", ins, err)
			}
			tail := func(box string) int {
				t.Helper()
				envs, err := s.BoxTaskEnvelopes(ctx, tid, task, box, now)
				if err != nil {
					t.Fatal(err)
				}
				return len(envs)
			}
			if n := tail("box-c"); n != 0 {
				t.Fatalf("before: box-c tails %d rows, want 0", n)
			}
			if err := s.Enqueue(ctx, tid, m.MsgID, "box-e", now, now.Add(time.Hour), 0); err != nil {
				t.Fatal(err)
			}
			for i := 0; i < 2; i++ {
				if err := bf.RecordBackfillDeliveries(ctx, tid, "box-c", []string{m.MsgID}, now, now.Add(time.Hour)); err != nil {
					t.Fatalf("record %d: %v", i, err)
				}
			}
			if err := bf.RecordBackfillDeliveries(ctx, tid, "box-e", []string{m.MsgID}, now, now.Add(time.Hour)); err != nil {
				t.Fatal(err)
			}
			if err := bf.RecordBackfillDeliveries(ctx, tid, "box-c", nil, now, now.Add(time.Hour)); err != nil {
				t.Fatalf("empty list: %v", err)
			}
			if n := tail("box-c"); n != 1 {
				t.Fatalf("after: box-c tails %d rows, want 1", n)
			}
			if n := tail("box-d"); n != 0 {
				t.Fatalf("box-d, never back-filled, tails %d rows", n)
			}
			if st, err := s.DeliveryState(ctx, tid, m.MsgID, "box-c"); err != nil || st != StateSent {
				t.Fatalf("box-c delivery: %q %v, want sent", st, err)
			}
			if st, err := s.DeliveryState(ctx, tid, m.MsgID, "box-e"); err != nil || st != StateQueued {
				t.Fatalf("box-e's live row: %q %v, want it left queued", st, err)
			}
			ua, ok := s.(interface {
				UnackedFor(ctx context.Context, tenant, toBox string, now, sentBefore time.Time) ([]Queued, error)
			})
			if ok {
				if q, err := ua.UnackedFor(ctx, tid, "box-c", now, now.Add(time.Minute)); err != nil || len(q) != 0 {
					t.Fatalf("box-c unacked: %d %v, want none (a back-fill is never re-sent)", len(q), err)
				}
			}
			if err := bf.RecordBackfillDeliveries(ctx, tid, "box-c", []string{uuid4()}, now, now.Add(time.Hour)); err == nil {
				t.Fatal("an unknown message got a delivery row")
			}
		})
	}
}
