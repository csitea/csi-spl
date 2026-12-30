package store

import (
	"context"
	"errors"
	"math"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// Spec 199 row B1a part 3 (SPL-7152, rdb 0450), in Memory and, with a DSN, on
// Postgres. The read and the prune see every box, so the samples sit in 2020,
// before any other test's, and each test clears them first.

var laneNow = time.Date(2020, 3, 2, 10, 0, 0, 0, time.UTC)

func laneStores(t *testing.T, run func(t *testing.T, us BoxLaneUsageStore)) {
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			us := st.(BoxLaneUsageStore)
			if _, err := us.PruneBoxLaneUsage(context.Background(), laneNow.AddDate(1, 0, 0)); err != nil {
				t.Fatal(err)
			}
			run(t, us)
		})
	}
}

func putLanes(t *testing.T, us BoxLaneUsageStore, box string, at time.Time, lanes ...BoxLaneUsage) {
	t.Helper()
	if err := us.PutBoxLaneUsage(context.Background(), box, "desk-"+box, at, lanes); err != nil {
		t.Errorf("put %s %v: %v", box, at, err)
	}
}

func wantLanes(t *testing.T, us BoxLaneUsageStore, why string, since time.Time, want ...BoxLaneUsage) {
	t.Helper()
	got, err := us.LatestBoxLaneUsage(context.Background(), since, laneNow)
	if err != nil || !slices.Equal(got, want) {
		t.Errorf("%s:\n got %+v (%v)\nwant %+v", why, got, err, want)
	}
}

func TestBoxLaneUsageLatest(t *testing.T) {
	laneStores(t, func(t *testing.T, us BoxLaneUsageStore) {
		own := BoxLaneUsage{AgentID: "c-101", CPUCores: 0.47, RSSKB: 100, SwapKB: 7}
		work := BoxLaneUsage{AgentID: "c-102", WorkTenant: "ws-gone", CPUCores: 1.5, RSSKB: 300}
		at, since := laneNow.Add(-5*time.Minute+1234*time.Nanosecond), laneNow.Add(-15*time.Minute)
		a1, a2, b := own, work, own
		a1.Box, a1.At, a2.Box, a2.At = "box-a", at.Truncate(time.Microsecond), "box-a", at.Truncate(time.Microsecond)
		b.Box, b.At = "box-b", laneNow
		putLanes(t, us, "box-a", laneNow.Add(-10*time.Minute), own)
		putLanes(t, us, "box-a", at, work, own)
		putLanes(t, us, "box-b", laneNow, own)
		putLanes(t, us, "box-b", laneNow.Add(time.Second), work)
		putLanes(t, us, "box-c", since.Add(-time.Second), work)
		wantLanes(t, us, "the newest tick per box, none ahead of now or stale", since, a1, a2, b)
		putLanes(t, us, "box-a", at, own, work)
		putLanes(t, us, "box-d", laneNow)
		wantLanes(t, us, "the same tick twice counts once, an empty tick leaves no row", since, a1, a2, b)
		var wg sync.WaitGroup
		for range 8 {
			wg.Go(func() { putLanes(t, us, "box-b", laneNow, own) })
		}
		wg.Wait()
		wantLanes(t, us, "the same tick eight times at once counts once", since, a1, a2, b)
	})
}

func TestBoxLaneUsagePrune(t *testing.T) {
	laneStores(t, func(t *testing.T, us BoxLaneUsageStore) {
		cut := laneNow.Add(-30 * 24 * time.Hour)
		kept := BoxLaneUsage{Box: "box-b", At: cut.Add(time.Second), AgentID: "c-101"}
		putLanes(t, us, "box-a", cut.Add(-time.Second), kept)
		putLanes(t, us, "box-b", kept.At, kept)
		for i, want := range []int{1, 0} { // the second has nothing to do
			if n, err := us.PruneBoxLaneUsage(context.Background(), laneNow.Add(-BoxLaneUsageRetention)); err != nil || n != want {
				t.Errorf("prune %d: %d (%v), want %d", i+1, n, err, want)
			}
		}
		wantLanes(t, us, "after the prune", cut.Add(-time.Hour), kept)
	})
}

// TestBoxLaneUsageMicrosecond: at, since, now and before finer than the
// table's microsecond, in any zone, are cut to it the same way in both stores.
func TestBoxLaneUsageMicrosecond(t *testing.T) {
	laneStores(t, func(t *testing.T, us BoxLaneUsageStore) {
		ctx, lane := context.Background(), BoxLaneUsage{AgentID: "c-101"}
		cut := laneNow.Add(-5*time.Minute + time.Microsecond)
		fine, finest := cut.Add(time.Nanosecond).In(time.FixedZone("", 2*3600)), cut.Add(999*time.Nanosecond)
		putLanes(t, us, "box-a", fine, lane)
		putLanes(t, us, "box-a", finest, lane) // the same tick
		want := lane
		want.Box, want.At = "box-a", cut
		for _, c := range []struct {
			why        string
			since, now time.Time
			want       []BoxLaneUsage
		}{
			{"a tick exactly at since and now", cut, cut, []BoxLaneUsage{want}},
			{"since and now 1 ns finer, in another zone", fine, fine, []BoxLaneUsage{want}},
			{"since and now 999 ns finer", finest, finest, []BoxLaneUsage{want}},
			{"since 1 us after the tick", cut.Add(time.Microsecond), laneNow, nil},
			{"now 1 ns before the tick", laneNow.Add(-time.Hour), cut.Add(-time.Nanosecond), nil},
		} {
			if got, err := us.LatestBoxLaneUsage(ctx, c.since, c.now); err != nil || !slices.Equal(got, c.want) {
				t.Errorf("%s:\n got %+v (%v)\nwant %+v", c.why, got, err, c.want)
			}
		}
		for _, c := range []struct {
			before time.Time
			want   int
		}{{cut, 0}, {fine, 0}, {finest, 0}, {cut.Add(time.Microsecond), 1}} {
			if n, err := us.PruneBoxLaneUsage(ctx, c.before); err != nil || n != c.want {
				t.Errorf("prune before %v: %d (%v), want %d", c.before, n, err, c.want)
			}
		}
	})
}

func TestBoxLaneUsageRefused(t *testing.T) {
	laneStores(t, func(t *testing.T, us BoxLaneUsageStore) {
		for name, bad := range map[string]BoxLaneUsage{
			"no agent":    {},
			"long agent":  {AgentID: strings.Repeat("a", 101)},
			"NUL agent":   {AgentID: "c\x00"},
			"agent twice": {AgentID: "c-101"},
			"work_tenant": {AgentID: "c-102", WorkTenant: "WS_A"},
			"cpu below 0": {AgentID: "c-102", CPUCores: -1},
			"cpu NaN":     {AgentID: "c-102", CPUCores: float32(math.NaN())},
			"swap":        {AgentID: "c-102", SwapKB: -1},
		} {
			err := us.PutBoxLaneUsage(context.Background(), "box-a", "box-a", laneNow, []BoxLaneUsage{{AgentID: "c-101"}, bad})
			if !errors.Is(err, ErrBadBoxLaneUsage) {
				t.Errorf("%s: %v, want ErrBadBoxLaneUsage", name, err)
			}
		}
		if err := us.PutBoxLaneUsage(context.Background(), "Box A", "box-a", laneNow, nil); !errors.Is(err, ErrBadBoxLaneUsage) {
			t.Errorf("box: %v, want ErrBadBoxLaneUsage", err)
		}
		wantLanes(t, us, "a refused tick writes nothing", laneNow)
	})
}

// TestBoxLaneUsageScope: a workspace reads none of the samples, its own
// included (rlsStore: a plain owner role, so RLS binds it).
func TestBoxLaneUsageScope(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	ws := newTenant(t, pg)
	putLanes(t, pg, "box-a", laneNow, BoxLaneUsage{AgentID: "c-101", WorkTenant: ws})
	var own, all int
	count := func(n *int) func(pgx.Tx) error {
		return func(tx pgx.Tx) error {
			return tx.QueryRow(ctx, `SELECT count(*) FROM box_lane_usage WHERE work_tenant = $1`, ws).Scan(n)
		}
	}
	if err := errors.Join(pg.inTenant(ctx, ws, count(&own)), pg.asOperator(ctx, count(&all))); err != nil || own != 0 || all != 1 {
		t.Errorf("the workspace reads %d, the operator %d (%v), want 0 and 1", own, all, err)
	}
}
