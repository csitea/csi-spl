package store

import (
	"context"
	"testing"
	"time"
)

// TestFleetLanePhaseSince (rdb 0415, SPL-8958): a lane row says since when
// it is in its phase, on the hub's clock, so time in phase can be measured
// (csi-spl-doc/specs/206-delivery-throughput/lane-phase-waits.md):
//   - a new row's phase_since is its first put;
//   - a put with no phase, or with the same phase, keeps it;
//   - a put that changes the phase stamps the put's time;
//   - wait-gate is a phase the store takes (the Postgres CHECK too).
//
// RED on origin/master: FleetLane has no PhaseSince and 0400's CHECK refuses
// wait-gate. Memory, and Postgres under SPOOL_TEST_PG_DSN (PRE_PUSH_TIER=full).
func TestFleetLanePhaseSince(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 22, 4, 0, 0, 0, time.UTC)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, st)
			row := FleetLane{Fleet: "main", AgentID: "c-301", AgentBox: "box-a", Repo: "csi-spl", Topic: "t-301", IssueKey: "SPL-301", State: "live"}
			put := func(phase string, at time.Duration) FleetLane {
				t.Helper()
				l := row
				l.Phase = phase
				got, err := st.PutFleetLane(ctx, tid, l, "box-a", t0.Add(at))
				if err != nil {
					t.Fatalf("put %q at +%s: %v", phase, at, err)
				}
				return got
			}
			steps := []struct {
				phase string
				at    time.Duration
				want  string
				since time.Duration
			}{
				{"", 0, LanePhaseBuild, 0},                                               // a new row: its first put
				{"", time.Minute, LanePhaseBuild, 0},                                     // a re-put with no phase keeps it
				{LanePhaseBuild, 2 * time.Minute, LanePhaseBuild, 0},                     // the same phase keeps it
				{LanePhaseWaitGate, 3 * time.Minute, LanePhaseWaitGate, 3 * time.Minute}, // a change stamps it
				{"", 4 * time.Minute, LanePhaseWaitGate, 3 * time.Minute},
				{LanePhaseWaitGate, 5 * time.Minute, LanePhaseWaitGate, 3 * time.Minute},
				{LanePhaseBuild, 6 * time.Minute, LanePhaseBuild, 6 * time.Minute},
				{LanePhaseWaitReview, 7 * time.Minute, LanePhaseWaitReview, 7 * time.Minute},
			}
			for _, s := range steps {
				got := put(s.phase, s.at)
				if got.Phase != s.want || !got.PhaseSince.Equal(t0.Add(s.since)) {
					t.Fatalf("put %q at +%s: phase %s since %s, want %s since +%s", s.phase, s.at, got.Phase, got.PhaseSince, s.want, s.since)
				}
			}
			ls, err := st.ListFleetLanes(ctx, tid, "main", t0.Add(20*time.Minute))
			if err != nil || len(ls) != 1 {
				t.Fatalf("list: %+v %v", ls, err)
			}
			if !ls[0].PhaseSince.Equal(t0.Add(7*time.Minute)) || ls[0].Phase != LanePhaseWaitReview {
				t.Fatalf("listed: phase %s since %s, want wait-review since +7m", ls[0].Phase, ls[0].PhaseSince)
			}
		})
	}
}
