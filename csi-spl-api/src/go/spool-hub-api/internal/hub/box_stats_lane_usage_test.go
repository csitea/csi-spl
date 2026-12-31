package hub_test

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 199 section 2.3, row B3 (SPL-7152): box_stats_put takes lane_usage,
// names each lane's workspace and stores the tick at the at of its box_stats
// row; only a machine of the shared cluster writes it, and only its own
// lanes. Memory, and Postgres under SPOOL_TEST_PG_DSN.

// The lane map cannot be read while down (as downMemory).
type laneMapDownMemory struct {
	*store.Memory
	down *atomic.Bool
}

type laneMapDownPostgres struct {
	*store.Postgres
	down *atomic.Bool
}

func (s laneMapDownMemory) ListFleetLanes(ctx context.Context, tenant, fleet string, now time.Time) ([]store.FleetLane, error) {
	if s.down.Load() {
		return nil, errors.New("lane map down")
	}
	return s.Memory.ListFleetLanes(ctx, tenant, fleet, now)
}

func (s laneMapDownPostgres) ListFleetLanes(ctx context.Context, tenant, fleet string, now time.Time) ([]store.FleetLane, error) {
	if s.down.Load() {
		return nil, errors.New("lane map down")
	}
	return s.Postgres.ListFleetLanes(ctx, tenant, fleet, now)
}

// putLanes sends box's sample with lane_usage lu ("" = without the field) as
// b and returns the answer's stored and refused (-1 = the answer names none).
func putLanes(t *testing.T, b *box, box, lu string) (int, string) {
	t.Helper()
	if lu != "" {
		lu = `,"lane_usage":` + lu
	}
	raw, err := b.c.Lane(context.Background(), "box_stats_put", "", json.RawMessage(`{"box":"`+box+`","cpus":8`+lu+`}`))
	if err != nil {
		t.Fatalf("box_stats_put%s: %v", lu, err)
	}
	var a struct {
		OK        bool `json:"ok"`
		LaneUsage *struct {
			Stored  int    `json:"stored"`
			Refused string `json:"refused"`
		} `json:"lane_usage"`
	}
	if err := json.Unmarshal(raw, &a); err != nil || !a.OK {
		t.Fatalf("answer %s: %v", raw, err)
	}
	if a.LaneUsage == nil {
		return -1, ""
	}
	return a.LaneUsage.Stored, a.LaneUsage.Refused
}

func lu(agent string) string {
	return `{"agent_id":"` + agent + `","cpu_cores":1.5,"rss_kb":2048,"swap_kb":16}`
}

// usageOf is box's newest lane tick by agent.
func usageOf(t *testing.T, st store.Store, box string) map[string]store.BoxLaneUsage {
	t.Helper()
	now := time.Now()
	rows, err := st.(store.BoxLaneUsageStore).LatestBoxLaneUsage(context.Background(), now.Add(-time.Hour), now.Add(time.Hour))
	if err != nil {
		t.Fatal(err)
	}
	out := map[string]store.BoxLaneUsage{}
	for _, r := range rows {
		if r.Box == box {
			out[r.AgentID] = r
		}
	}
	return out
}

func boxStatRows(t *testing.T, st store.Store, tenant, box string) []store.BoxStat {
	t.Helper()
	rows, err := st.(store.BoxStats).ListBoxStats(context.Background(), tenant, box, time.Now().Add(-time.Hour))
	if err != nil {
		t.Fatal(err)
	}
	return rows
}

// RED CONTROLS (recorded in the commit): on origin/master the first put is
// refused as an unknown field.
func TestBoxStatsLaneUsageStamps(t *testing.T) {
	down := &atomic.Bool{}
	r := newWSLanesRig(t, func(o *hub.Options) {
		switch st := o.Store.(type) {
		case *store.Memory:
			o.Store = laneMapDownMemory{st, down}
		case *store.Postgres:
			o.Store = laneMapDownPostgres{st, down}
		}
	})
	bx, now := r.opBox.id, time.Now()
	laneAt(t, r.fleetTokensRig, "c-611", bx, r.t1, "", now)
	laneAt(t, r.fleetTokensRig, "c-612", bx, r.t2, "", now)
	laneAt(t, r.fleetTokensRig, "c-613", bx, r.opTopic, "", now)
	laneAt(t, r.fleetTokensRig, "c-001", bx, r.t1, "", now)                                        // a role seat serves every workspace
	want := map[string]string{"c-611": r.w1, "c-612": r.w2, "c-613": "", "c-001": "", "c-699": ""} // c-699: no lane
	var ls []string
	for a := range want {
		ls = append(ls, lu(a))
	}
	if n, why := putLanes(t, r.opBox, bx, "["+strings.Join(ls, ",")+"]"); n != len(want) || why != "" {
		t.Fatalf("stored %d, refused %q, want %d lanes", n, why, len(want))
	}
	got, stats := usageOf(t, r.e.st, bx), boxStatRows(t, r.e.st, r.op, bx)
	if len(got) != len(want) || len(stats) != 1 {
		t.Fatalf("%d lanes, %d box_stats rows, want %d and 1", len(got), len(stats), len(want))
	}
	for a, w := range want {
		g := got[a]
		if g.WorkTenant != w || g.CPUCores != 1.5 || g.RSSKB != 2048 || g.SwapKB != 16 {
			t.Errorf("%s: %+v, want workspace %q", a, g, w)
		}
		if !g.At.Equal(stats[0].At.Truncate(time.Microsecond)) {
			t.Errorf("%s at %v, its box_stats row at %v", a, g.At, stats[0].At)
		}
	}

	// The same put again is a newer tick: the newest one alone is read.
	if n, _ := putLanes(t, r.opBox, bx, "["+lu("c-611")+"]"); n != 1 || len(usageOf(t, r.e.st, bx)) != 1 {
		t.Errorf("second put: stored %d, newest tick %v", n, usageOf(t, r.e.st, bx))
	}

	down.Store(true)
	n, why := putLanes(t, r.opBox, bx, "["+lu("c-611")+"]")
	if g := usageOf(t, r.e.st, bx)["c-611"]; n != 1 || why != "" || g.RSSKB != 2048 || g.WorkTenant != "" {
		t.Errorf("lane map down: stored %d, refused %q, row %+v, want it stored with no workspace", n, why, g)
	}
}

// The box's own sample is stored whatever lane_usage carries.
func TestBoxStatsLaneUsageLeftOut(t *testing.T) {
	r := newWSLanesRig(t)
	bx := r.opBox.id
	for i, c := range []struct {
		lu     string
		stored int
	}{
		{"", -1}, {"null", -1}, {"[]", 0},
		{"[" + lu("c-611") + "," + lu("c-611") + "]", 0},
		{`[{"agent_id":"c-611","cpu_cores":-1,"rss_kb":1,"swap_kb":0}]`, 0},
		{`[{"agent_id":"c-611","cpu_cores":"NaN","rss_kb":1,"swap_kb":0}]`, 0},
		{`[{"agent_id":"c-611","cpu_cores":1e39,"rss_kb":1,"swap_kb":0}]`, 0},
		{`[{"agent_id":"c-611","cpu_cores":1,"rss_kb":1,"swap_kb":0,"work_tenant":"` + r.w1 + `"}]`, 0},
	} {
		n, why := putLanes(t, r.opBox, bx, c.lu)
		if n != c.stored || (why != "") != (i > 2) {
			t.Errorf("%s: stored %d, refused %q", c.lu, n, why)
		}
		if got := boxStatRows(t, r.e.st, r.op, bx); len(got) != i+1 {
			t.Errorf("%s: %d box_stats rows, want %d", c.lu, len(got), i+1)
		}
	}
	if got := usageOf(t, r.e.st, bx); len(got) != 0 {
		t.Errorf("rows were written: %v", got)
	}
}

// Who may write. RED CONTROL: without laneUsageWriter every put here stores.
func TestBoxStatsLaneUsageWriters(t *testing.T) {
	r := newWSLanesRig(t)
	ctx, one := context.Background(), "["+lu("c-611")+"]"
	// A customer's machine that carries a shared machine's name, in its own workspace.
	twin := r.e.box(r.w1, r.opBox.id)
	r.e.pin(r.w1, twin)
	// A machine that joined the operator workspace as dedicated.
	ded, _ := relayVM(t, r.e, r.op, "ded-"+newTenantID(""))
	for _, c := range []struct {
		name string
		b    *box
		box  string
		ten  string
	}{
		{"another workspace's machine, the shared one's name", r.otherBox, r.opBox.id, r.other},
		{"another workspace's machine of the same name", twin, r.opBox.id, r.w1},
		{"a dedicated machine of the operator workspace", ded, ded.id, r.op},
		{"box X by writer Y", r.opBox, "x-" + r.opBox.id[4:], r.op},
	} {
		if n, why := putLanes(t, c.b, c.box, one); n != 0 || why == "" {
			t.Errorf("%s: stored %d, refused %q", c.name, n, why)
		}
		if got := usageOf(t, r.e.st, c.box); len(got) != 0 {
			t.Errorf("%s wrote %v", c.name, got)
		}
		if got := boxStatRows(t, r.e.st, c.ten, c.box); len(got) != 1 {
			t.Errorf("%s: %d box_stats rows, want its own sample kept", c.name, len(got))
		}
	}
	if n, why := putLanes(t, r.opBox, r.opBox.id, one); n != 1 {
		t.Errorf("CONTROL: the shared machine itself: stored %d, refused %q", n, why)
	}

	// The sweep prunes past the retention, and only there.
	us := r.e.st.(store.BoxLaneUsageStore)
	old := time.Now().Add(-store.BoxLaneUsageRetention - time.Hour)
	if err := us.PutBoxLaneUsage(ctx, r.opBox.id, r.opBox.id, old, []store.BoxLaneUsage{{AgentID: "c-600"}}); err != nil {
		t.Fatal(err)
	}
	r.e.srv.SweepBoxStats(ctx)
	if left, err := us.LatestBoxLaneUsage(ctx, old.Add(-time.Hour), old.Add(time.Hour)); err != nil || len(left) != 0 {
		t.Errorf("after the sweep: %v %v", left, err)
	}
	if len(usageOf(t, r.e.st, r.opBox.id)) != 1 {
		t.Error("the sweep took a fresh tick")
	}
}
