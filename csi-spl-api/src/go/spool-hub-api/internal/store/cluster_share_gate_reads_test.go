package store

import (
	"context"
	"reflect"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// Spec 199 row B1b part 2a-ii (SPL-7152): the reads behind the measure, the
// same answer from Memory and Postgres. AC-04; red control C2.

var shareKnobs = ClusterShareKnobs{SampleMaxAge: 15 * time.Minute}

// readShare measures as part 2b will: inside a transaction in ws's own scope,
// which the reads must leave as it was.
func readShare(t *testing.T, st Store, ws, op string, now time.Time) (m ClusterShareMeasure) {
	t.Helper()
	ctx, scope, err := context.Background(), "", error(nil)
	switch s := st.(type) {
	case *Memory:
		s.mu.Lock()
		defer s.mu.Unlock()
		m, err = s.clusterShareMeasureLocked(ctx, op, shareKnobs, now)
	case *Postgres:
		err = s.inTenant(ctx, ws, func(tx pgx.Tx) error {
			if m, err = s.clusterShareMeasure(ctx, tx, op, shareKnobs, now); err != nil {
				return err
			}
			return tx.QueryRow(ctx, `SELECT current_setting('app.rls_scope', true)`).Scan(&scope)
		})
	}
	if err != nil || scope == "operator" {
		t.Fatalf("measure: %v, scope after it %q", err, scope)
	}
	return m
}

// dedicate sets the mode of a pin. No store method does it alone.
func dedicate(t *testing.T, st Store, ws, box string) {
	t.Helper()
	if s, ok := st.(*Memory); ok {
		s.pins[[2]string{ws, box}].mode = BoxModeDedicated
	} else if _, err := st.(*Postgres).asOperator2(context.Background(), `UPDATE pins SET box_mode = 'dedicated' WHERE tenant_id = $1 AND box_id = $2`, ws, box); err != nil {
		t.Fatal(err)
	}
}

func TestClusterShareReads(t *testing.T) {
	ctx, now := context.Background(), gateNow
	ago := func(d time.Duration) time.Time { return now.Add(-d) }
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			must := func(err error) {
				t.Helper()
				if err != nil {
					t.Fatal(err)
				}
			}
			op, csi := newTenant(t, st), newTenant(t, st)
			a, b, ded, old, gone := uid("a-"), uid("b-"), uid("d-"), uid("o-"), uid("g-")
			if m := readShare(t, st, csi, op, now); m.Pool || len(m.Workspaces) != 0 {
				t.Errorf("no box: %+v, want no pool", m)
			}
			for _, p := range [][2]string{{op, a}, {op, ded}, {op, old}, {csi, ded}, {csi, gone}} {
				must(st.PutPin(ctx, p[0], p[1], pubkey(), false, now, now))
			}
			dedicate(t, st, csi, ded)
			_, _, err := st.(FleetDeskBoxes).PutFleetDeskBox(ctx, b, "HUM-1") // listed, no pin
			must(err)
			stat := func(box string, at time.Time) {
				must(st.(BoxStats).AppendBoxStat(ctx, op, BoxStat{Box: box, WriterBox: box, At: at, CPUs: 16, Load1: 8, MemTotalKB: 64 * gib, MemAvailKB: 32 * gib}))
			}
			for _, box := range []string{b, ded, gone} {
				stat(box, ago(time.Minute))
			}
			stat(old, ago(15*time.Minute+time.Second))
			stat(a, ago(10*time.Minute))
			stat(a, ago(time.Minute)) // a Refresh: no samples with it

			us := st.(BoxLaneUsageStore)
			putLanes(t, us, ded, ago(time.Minute), BoxLaneUsage{AgentID: "c-109", WorkTenant: csi, CPUCores: 16})
			putLanes(t, us, a, ago(10*time.Minute), BoxLaneUsage{AgentID: "c-101", WorkTenant: csi, CPUCores: 8, RSSKB: 8 * gib, SwapKB: 8 * gib})
			putLanes(t, us, b, ago(time.Minute), BoxLaneUsage{AgentID: "c-101", CPUCores: 4}, BoxLaneUsage{AgentID: "c-001", CPUCores: 9})
			type uses = map[string]ClusterShareUse
			m := readShare(t, st, csi, op, now)
			if got, want := roundUse(m.Workspaces), (uses{csi: {25, 12.5, 0, false}, op: {CPUPct: 12.5}}); !m.Pool || !reflect.DeepEqual(got, want) {
				t.Errorf("workspaces, pool %v\n got %v\nwant %v", m.Pool, got, want)
			}
		})
	}
}

// TestClusterShareReadsNotMigrated: before rdb 0450 there is no measure and no
// error; the DROP is rolled back.
func TestClusterShareReadsNotMigrated(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	tx, err := pg.Pool().Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	if _, err := tx.Exec(ctx, `DROP TABLE cluster_share_waiting, box_lane_usage`); err != nil {
		t.Fatal(err)
	}
	if m, err := pg.clusterShareMeasure(ctx, tx, "op", shareKnobs, gateNow); err != nil || m.Pool {
		t.Errorf("%+v (%v), want no pool and no error", m, err)
	}
}
