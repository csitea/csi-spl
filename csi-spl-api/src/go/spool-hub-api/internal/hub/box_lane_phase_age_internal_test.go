package hub

import (
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// TestLaneRowPhaseAge (rdb 0452, SPL-8958): a lane row on the wire carries
// phase_since and phase_age_s, the time in its phase on the hub's clock
// (age since the last write plus the time from phase_since to that write),
// "phase_age_s":0 too for a row 0 s into its phase (R7 W1); a row with no
// phase_since (NULL: from before 0452 or an older hub) carries neither key.
func TestLaneRowPhaseAge(t *testing.T) {
	up := time.Date(2026, 12, 22, 4, 10, 0, 0, time.UTC)
	l := store.FleetLane{AgentID: "c-301", AgentBox: "box-a", State: store.LaneLive, Phase: store.LanePhaseWaitGate,
		PhaseSince: up.Add(-7 * time.Minute), UpdatedAt: up, Age: 3 * time.Minute}
	r := laneRow(l)
	if r.PhaseSince != "2026-12-22T04:03:00Z" || r.PhaseAgeS == nil || *r.PhaseAgeS != 600 || r.AgeS != 180 {
		t.Fatalf("phase_since %q phase_age_s %v age_s %d, want 2026-12-22T04:03:00Z 600 180", r.PhaseSince, r.PhaseAgeS, r.AgeS)
	}
	l.PhaseSince, l.Age = up, 0
	if b, _ := json.Marshal(laneRow(l)); !strings.Contains(string(b), `"phase_age_s":0`) {
		t.Fatalf("0 s old row: %s, want \"phase_age_s\":0", b)
	}
	l.PhaseSince = time.Time{}
	if b, _ := json.Marshal(laneRow(l)); strings.Contains(string(b), `phase_`) {
		t.Fatalf("no phase_since: %s, want no phase_since and no phase_age_s", b)
	}
}
