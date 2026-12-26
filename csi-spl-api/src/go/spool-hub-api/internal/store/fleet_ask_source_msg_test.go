package store

import (
	"context"
	"slices"
	"strings"
	"testing"
	"time"
)

// TestFleetAskSourceMsgIDs covers spec 195 section 5.3 (G8, row T9):
// fleet_asks.source_msg_ids round-trips through PutFleetAsk, ListFleetAsks and
// UpdateFleetAsk on both Memory and Postgres, deduplicates in order, defaults
// to empty, and fills once on an idempotent replay without overwriting.
func TestFleetAskSourceMsgIDs(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 10, 9, 0, 0, 0, time.UTC)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, st)
			m1, m2, m3 := uuid4(), uuid4(), uuid4()
			ask1 := FleetAsk{
				Fleet: "main", AskID: uuid4(), Role: "orch", Kind: "task",
				From: "c-003@box-a", Topic: "dispatch-s195", Discussion: testDisc, Summary: "spec 195 row",
				SourceMsgIDs: []string{m1, m2, m1},
			}
			got, created, err := st.PutFleetAsk(ctx, tid, ask1, "box-a", t0)
			if err != nil || !created {
				t.Fatalf("put ask1: created=%v err=%v", created, err)
			}
			want := []string{m1, m2}
			if !slices.Equal(got.SourceMsgIDs, want) {
				t.Fatalf("put SourceMsgIDs = %v, want %v", got.SourceMsgIDs, want)
			}
			got.SourceMsgIDs[0] = m3 // mutating caller slice must not corrupt store
			as, err := st.ListFleetAsks(ctx, tid, "main", "orch", false, t0.Add(time.Minute))
			if err != nil || len(as) != 1 || !slices.Equal(as[0].SourceMsgIDs, want) {
				t.Fatalf("list after put: %+v err=%v", as, err)
			}
			queued, err := st.UpdateFleetAsk(ctx, tid, AskUpdate{
				Fleet: "main", AskID: ask1.AskID, Op: AskQueue, By: "c-001@box-a", Class: "feature", IssueKey: "SPL-1",
			}, "box-a", t0.Add(2*time.Minute))
			if err != nil || !slices.Equal(queued.SourceMsgIDs, want) {
				t.Fatalf("queue preserved SourceMsgIDs = %v, want %v (err=%v)", queued.SourceMsgIDs, want, err)
			}
			// Replay with a different set must not overwrite non-empty source_msg_ids.
			ask1.SourceMsgIDs = []string{m3}
			rep, created, err := st.PutFleetAsk(ctx, tid, ask1, "box-a", t0.Add(3*time.Minute))
			if err != nil || created || !slices.Equal(rep.SourceMsgIDs, want) {
				t.Fatalf("replay overwrite check: created=%v ids=%v want=%v err=%v", created, rep.SourceMsgIDs, want, err)
			}
			// Empty default, then one-time fill on replay.
			ask2 := FleetAsk{
				Fleet: "main", AskID: uuid4(), Role: "orch", Kind: "task",
				From: "c-003@box-a", Topic: "dispatch-s195", Summary: "no source msg yet",
			}
			empty, created, err := st.PutFleetAsk(ctx, tid, ask2, "box-a", t0.Add(4*time.Minute))
			if err != nil || !created || empty.SourceMsgIDs == nil || len(empty.SourceMsgIDs) != 0 {
				t.Fatalf("empty default: created=%v ids=%#v err=%v", created, empty.SourceMsgIDs, err)
			}
			ask2.SourceMsgIDs = []string{m3}
			filled, created, err := st.PutFleetAsk(ctx, tid, ask2, "box-a", t0.Add(5*time.Minute))
			if err != nil || created || !slices.Equal(filled.SourceMsgIDs, []string{m3}) {
				t.Fatalf("replay fill: created=%v ids=%v want=[%s] err=%v", created, filled.SourceMsgIDs, m3, err)
			}
		})
	}
}

func TestCheckSourceMsgIDs(t *testing.T) {
	base := FleetAsk{Fleet: "main", AskID: uuid4(), Role: "orch", Kind: "task", From: "c-003@box-a", Topic: "t"}
	u := uuid4()
	for _, tc := range []struct {
		name string
		ids  []string
		want string
	}{
		{"empty", nil, ""},
		{"valid", []string{u, uuid4()}, ""},
		{"bad uuid", []string{"not-a-uuid"}, "lowercase uuids"},
		{"uppercase", []string{strings.ToUpper(u)}, "lowercase uuids"},
		{"blank entry", []string{u, ""}, "lowercase uuids"},
		{"too many", make([]string, AskSourceMsgMax+1), "at most 64"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			a := base
			if tc.name == "too many" {
				for i := range tc.ids {
					tc.ids[i] = u
				}
			}
			a.SourceMsgIDs = tc.ids
			got := CheckFleetAsk(a)
			if tc.want == "" && got != "" {
				t.Fatalf("CheckFleetAsk = %q, want ok", got)
			}
			if tc.want != "" && !strings.Contains(got, tc.want) {
				t.Fatalf("CheckFleetAsk = %q, want substring %q", got, tc.want)
			}
		})
	}
}
