package hub

import (
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// TestLaneRowPhaseAge (rdb 0412, SPL-8958): a lane row on the wire carries
// phase_since and phase_age_s, the time in its phase on the hub's clock
// (age since the last write plus the time from phase_since to that write);
// a row with no phase_since (a store before 0412) carries neither.
func TestLaneRowPhaseAge(t *testing.T) {
	up := time.Date(2026, 12, 22, 4, 10, 0, 0, time.UTC)
	l := store.FleetLane{AgentID: "c-301", AgentBox: "box-a", State: store.LaneLive, Phase: store.LanePhaseWaitGate,
		PhaseSince: up.Add(-7 * time.Minute), UpdatedAt: up, Age: 3 * time.Minute}
	r := laneRow(l)
	if r.PhaseSince != "2026-12-22T04:03:00Z" || r.PhaseAgeS != 600 || r.AgeS != 180 {
		t.Fatalf("phase_since %q phase_age_s %d age_s %d, want 2026-12-22T04:03:00Z 600 180", r.PhaseSince, r.PhaseAgeS, r.AgeS)
	}
	l.PhaseSince = time.Time{}
	if r := laneRow(l); r.PhaseSince != "" || r.PhaseAgeS != 0 {
		t.Fatalf("no phase_since: %q %d, want none", r.PhaseSince, r.PhaseAgeS)
	}
}
