package store

import (
	"context"
	"reflect"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// Spec 199 row B1b part 2a-ii (SPL-7152): the reads behind the measure, the
// same answer from Memory and Postgres. AC-04, AC-19; red controls C2 and C12.

var shareKnobs = ClusterShareKnobs{SampleMaxAge: 15 * time.Minute, WaitingMaxAge: 3 * time.Minute, LaneCPUCores: 1.6, LaneRAMMB: 1}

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

// setWaiting publishes ws at at; dedicate sets the mode of a pin. No store
// method does either alone.
func setWaiting(t *testing.T, st Store, w ClusterShareWaiting, at time.Time) {
	t.Helper()
	if s, ok := st.(*Memory); ok {
		memShareWaiting.m[s] = []memWaiting{{w, at}}
	} else if _, err := st.(*Postgres).asOperator2(context.Background(), `WITH d AS (DELETE FROM cluster_share_waiting WHERE tenant_id <> $1)
		INSERT INTO cluster_share_waiting VALUES ($1, $2, $3)`, w.WorkspaceID, at, w.StalledUntil); err != nil {
		t.Fatal(err)
	}
}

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
	for name, st := range shareStores(t) {
		t.Run(name, func(t *testing.T) {
			must := func(err error) {
				t.Helper()
				if err != nil {
					t.Fatal(err)
				}
			}
			op, csi, other := newTenant(t, st), newTenant(t, st), newTenant(t, st)
			a, b, ded, old, gone := uid("a-"), uid("b-"), uid("d-"), uid("o-"), uid("g-")
			if m := readShare(t, st, csi, op, now); m.Pool || len(m.Workspaces) != 0 {
				t.Errorf("no box: %+v, want no pool", m)
			}
			for _, p := range [][2]string{{op, a}, {op, ded}, {op, old}, {csi, ded}, {other, a}, {csi, gone}} {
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
			putLanes(t, us, b, ago(time.Minute), BoxLaneUsage{AgentID: "c-001", CPUCores: 9})
			lane := func(agent, box, ws, state string, at time.Time) {
				_, err := st.(FleetLanes).PutFleetLane(ctx, op, FleetLane{Fleet: "main", AgentID: agent, AgentBox: box,
					WorkTenant: ws, State: state, Topic: "t", IssueKey: "SPL-1"}, box, at)
				must(err)
			}
			lane("c-103", b, csi, LaneLive, now)
			if got := roundUse(readShare(t, st, csi, op, now).Workspaces)[csi]; got.PendingPct != 5 {
				t.Errorf("only a role seat sampled: %+v, want the cnf estimate, 5 %% pending", got)
			}
			lane("c-103", b, csi, LaneDone, now)

			// The median of the day: 0.32 cores and 1 GiB, 1 % of the cluster.
			putLanes(t, us, a, ago(2*time.Hour), BoxLaneUsage{AgentID: "c-111", CPUCores: 0.32, RSSKB: gib},
				BoxLaneUsage{AgentID: "c-112", CPUCores: 0.1, SwapKB: gib}, BoxLaneUsage{AgentID: "c-113", CPUCores: 0.1, RSSKB: gib})
			putLanes(t, us, a, ago(25*time.Hour), BoxLaneUsage{AgentID: "c-111", CPUCores: 16}, BoxLaneUsage{AgentID: "c-112", CPUCores: 16})
			putLanes(t, us, a, ago(10*time.Minute), BoxLaneUsage{AgentID: "c-101", WorkTenant: csi, CPUCores: 8, RSSKB: 8 * gib, SwapKB: 8 * gib})
			putLanes(t, us, b, ago(time.Minute), BoxLaneUsage{AgentID: "c-101", CPUCores: 4}, BoxLaneUsage{AgentID: "c-001", CPUCores: 9})
			lane("c-102", a, csi, LaneLive, ago(5*time.Minute))
			lane("c-104", a, csi, LaneLive, ago(10*time.Minute)) // exactly at the tick
			lane("c-105", a, csi, LanePaused, now)
			lane("c-106", a, csi, LaneDone, now)
			lane("BOX-0", a, "", LaneLive, now)
			for ws, seats := range map[string][]string{op: {"c-102"}, other: {"c-001", "c-201"}} {
				must(st.TouchBox(ctx, ws, a, now))
				must(st.SetRoster(ctx, ws, a, seats, ago(2*time.Minute)))
			}
			for ws, on := range map[string]bool{csi: true, other: false} {
				sc := workday(ws, 75)
				sc.Enabled = on
				_, err := st.(ClusterShareStore).SetClusterShare(ctx, sc, shareOperator, now)
				must(err)
			}
			waits := ClusterShareWaiting{WorkspaceID: other, StalledUntil: now.Add(time.Minute)}
			setWaiting(t, st, waits, ago(3*time.Minute))

			type uses = map[string]ClusterShareUse
			m := readShare(t, st, csi, op, now)
			if got, want := roundUse(m.Workspaces), (uses{csi: {25, 12.5, 1, false}, op: {CPUPct: 12.5}, other: {PendingPct: 1}}); !m.Pool || !reflect.DeepEqual(got, want) {
				t.Errorf("workspaces, pool %v\n got %v\nwant %v", m.Pool, got, want)
			}
			if got, want := roundUse(m.Units), (uses{csi: {25, 12.5, 1, false}, ClusterShareGroup: {12.5, 0, 1, false}}); !reflect.DeepEqual(got, want) {
				t.Errorf("units\n got %v\nwant %v", got, want)
			}
			if !reflect.DeepEqual(m.Waiting, []ClusterShareWaiting{waits}) {
				t.Errorf("a set exactly 180 s old: %v, want %v", m.Waiting, waits)
			}
			if m := readShare(t, st, csi, op, now.Add(time.Microsecond)); len(m.Waiting) != 0 {
				t.Errorf("a set older than 180 s still counts: %v", m.Waiting)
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
