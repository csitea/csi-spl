package store

import (
	"context"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// TestFleetLanePhaseSince (rdb 0452, SPL-8958): a lane row says since when
// it is in its phase, on the hub's clock, so time in phase can be measured
// (csi-spl-doc/specs/206-delivery-throughput/lane-phase-waits.md):
//   - a new row's phase_since is its first put;
//   - a put with no phase, or with the same phase, keeps it;
//   - a put that changes the phase stamps the put's time;
//   - wait-gate is a phase the store takes (the Postgres CHECK too).
//
// RED on origin/master: FleetLane has no PhaseSince and 0400's CHECK refuses
// wait-gate. Memory, and Postgres under SPOOL_TEST_PG_DSN (the gate part api-pg).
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

// TestFleetLanePhaseSinceOldRow (rdb 0452, SPL-8958): a row from before
// 0452, or one an older hub writes while both run (its INSERT does not name
// phase_since), has phase_since NULL. The store reads it as zero, so the hub
// sends no phase_age_s for it, never a made-up age; a put with the same
// phase or none keeps it unknown, a put that changes the phase stamps it.
// 0452 applied once more changes nothing. RED on origin/master: no
// phase_since column, and 0400's CHECK refuses wait-gate. Postgres only.
func TestFleetLanePhaseSinceOldRow(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	tid := newTenant(t, pg)
	t0 := time.Date(2026, 12, 22, 4, 0, 0, 0, time.UTC)
	raw, err := os.ReadFile(filepath.Join(sqlDir(t), "0452_fleet_lanes_phase_wait_gate_since.sql"))
	if err != nil {
		t.Fatal(err)
	}
	if err := pg.inTenant(ctx, tid, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, string(raw)); err != nil {
			return err
		}
		// the INSERT of the hub before 0452, word for word
		_, err := tx.Exec(ctx, `INSERT INTO fleet_lanes
			(tenant_id, fleet, agent_id, agent_box, repo, branch, scope, files, topic, issue_key, origin_issue, state, writer_box, updated_at, phase, work_tenant)
			VALUES ($1, 'main', 'c-302', 'box-a', 'csi-spl', '', '', '{}', 't-302', 'SPL-302', '', 'live', 'box-a', $2, 'build', NULL)`, tid, t0)
		return err
	}); err != nil {
		t.Fatalf("0452 again + old insert: %v", err)
	}
	ls, err := pg.ListFleetLanes(ctx, tid, "main", t0.Add(time.Minute))
	if err != nil || len(ls) != 1 || !ls[0].PhaseSince.IsZero() {
		t.Fatalf("old row listed: %+v %v, want one row with no phase_since", ls, err)
	}
	row := FleetLane{Fleet: "main", AgentID: "c-302", AgentBox: "box-a", Repo: "csi-spl", Topic: "t-302", IssueKey: "SPL-302", State: "live"}
	for _, s := range []struct {
		phase string
		at    time.Duration
		since time.Time
	}{{"", 2 * time.Minute, time.Time{}}, {LanePhaseBuild, 3 * time.Minute, time.Time{}}, {LanePhaseWaitGate, 4 * time.Minute, t0.Add(4 * time.Minute)}} {
		l := row
		l.Phase = s.phase
		got, err := pg.PutFleetLane(ctx, tid, l, "box-a", t0.Add(s.at))
		if err != nil || !got.PhaseSince.Equal(s.since) {
			t.Fatalf("put %q at +%s: since %s %v, want %s", s.phase, s.at, got.PhaseSince, err, s.since)
		}
	}
}
