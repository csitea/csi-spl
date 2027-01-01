package store

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// unlinkOldAsk takes the discussion off a stored ask: a row that was queued
// before the links were required, which no op makes any more.
func unlinkOldAsk(t *testing.T, st any, tenant, id string) {
	t.Helper()
	switch s := st.(type) {
	case *Memory:
		s.mu.Lock()
		defer s.mu.Unlock()
		for k, a := range s.asks {
			if k[0] == tenant && a.AskID == id {
				a.Discussion = ""
				s.asks[k] = a
				return
			}
		}
		t.Fatalf("no ask %s", id)
	case *Postgres:
		ctx := context.Background()
		if err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
			tag, err := tx.Exec(ctx, `UPDATE fleet_asks SET discussion = NULL WHERE tenant_id = $1 AND ask_id = $2::uuid`, tenant, id)
			if err == nil && tag.RowsAffected() != 1 {
				err = errors.New("no such ask")
			}
			return err
		}); err != nil {
			t.Fatal(err)
		}
	default:
		t.Fatalf("unknown store %T", st)
	}
}

// C238b (SPL-9351, spec 153 3.44): askGate, which Memory and Postgres share,
// on rows the ops can no longer make: a row queued before the links were
// required. TWINS: the same row with both links stored.
func TestAskGateLinks(t *testing.T) {
	now := time.Date(2027, 1, 1, 10, 0, 0, 0, time.UTC)
	const disc, by = "3830d600-3a38-4278-81d6-1c88a494d056", "c-001@box-a"
	for _, c := range []struct {
		name, state, op, disc, stored, sent string
		refused                             bool
	}{
		{"back in line, both stored", "acked", AskQueue, disc, "SPL-1", "", false},
		{"back in line, the key sent with the op", "acked", AskQueue, disc, "", "SPL-1", false},
		{"back in line, no issue", "acked", AskQueue, disc, "", "", true},
		{"back in line, no discussion", "acked", AskQueue, "", "SPL-1", "SPL-1", true},
		{"declined, both stored", "declined", AskPause, disc, "SPL-1", "", false},
		{"declined, no issue", "declined", AskPause, disc, "", "", true},
		{"declined, no discussion", "declined", AskPause, "", "SPL-1", "", true},
		{"an old queued row is parked", "queued", AskPause, disc, "", "", false},
		{"an old parked row stays parked", "paused", AskPause, disc, "", "", false},
		{"a claimed row is closed", "acked", AskDone, "", "", "", false},
	} {
		a := FleetAsk{Role: "orch", State: c.state, AckedBy: by, Class: "bug", Discussion: c.disc, IssueKey: c.stored, EnqueuedAt: now}
		err := askGate(a, AskUpdate{Op: c.op, By: by, IssueKey: c.sent}, now)
		if errors.Is(err, ErrAskUnlinked) != c.refused || (err != nil && !c.refused) {
			t.Errorf("C238b %s: %v, want refused %v", c.name, err, c.refused)
		}
	}
}
