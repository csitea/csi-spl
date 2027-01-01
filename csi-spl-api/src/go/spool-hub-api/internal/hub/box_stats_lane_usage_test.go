package hub_test

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/rs/zerolog"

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

// seatReads counts the reads of a box's seats; they fail while down.
type seatReads struct {
	n    atomic.Int64
	down atomic.Bool
}

func (r *seatReads) read(ctx context.Context, st store.BoxSeats, box string, since time.Time) ([]store.BoxSeat, error) {
	if r.n.Add(1); r.down.Load() {
		return nil, errors.New("roster down")
	}
	return st.SeatsOfBox(ctx, box, since)
}

type seatsMemory struct {
	*store.Memory
	r *seatReads
}

type seatsPostgres struct {
	*store.Postgres
	r *seatReads
}

func (s seatsMemory) SeatsOfBox(ctx context.Context, box string, since time.Time) ([]store.BoxSeat, error) {
	return s.r.read(ctx, s.Memory, box, since)
}

func (s seatsPostgres) SeatsOfBox(ctx context.Context, box string, since time.Time) ([]store.BoxSeat, error) {
	return s.r.read(ctx, s.Postgres, box, since)
}

// An agent that only a workspace's own desk seats is that workspace's. RED
// CONTROLS (recorded in the commit): on origin/master's hub c-621 is stamped
// ""; with the box left out of the read c-622 is stamped w1.
func TestBoxStatsLaneUsageDeskSeat(t *testing.T) {
	seats, logs := &seatReads{}, &lockedBuf{}
	r := newWSLanesRig(t, func(o *hub.Options) {
		o.Log = zerolog.New(logs)
		switch st := o.Store.(type) {
		case *store.Memory:
			o.Store = seatsMemory{st, seats}
		case *store.Postgres:
			o.Store = seatsPostgres{st, seats}
		}
	})
	ctx, bx, now := context.Background(), r.opBox.id, time.Now()
	desk := func(ws, id string, agents ...string) {
		t.Helper()
		r.e.pin(ws, r.e.box(ws, id))
		if err := errors.Join(r.e.st.SetRoster(ctx, ws, id, agents, now), r.e.st.TouchBox(ctx, ws, id, now)); err != nil {
			t.Fatal(err)
		}
	}
	desk(r.w1, bx, "c-621", "c-623", "c-624", "c-625", "c-626", "c-002")
	desk(r.w1, "x-"+bx, "c-622")
	desk(r.w2, bx, "c-623")
	if err := errors.Join(r.e.st.SetRoster(ctx, r.op, bx, []string{"c-624", "c-699"}, now), r.e.st.TouchBox(ctx, r.op, bx, now)); err != nil {
		t.Fatal(err)
	}
	laneAt(t, r.fleetTokensRig, "c-625", bx, r.t2, "", now)
	laneAt(t, r.fleetTokensRig, "c-626", bx, r.opTopic, "", now)
	want := map[string]string{
		"c-621": r.w1,
		"c-622": "",   // seated on another box only
		"c-623": "",   // two workspaces: never a guess
		"c-624": r.w1, // the operator's desk seats it too
		"c-625": r.w2, // its lane's topic wins
		"c-626": "",   // so does a topic of the operator's own
		"c-002": "",   // a role seat
		"c-699": "",   // the operator's desk alone
	}
	put := func(why string, want map[string]string) {
		t.Helper()
		var ls []string
		for a := range want {
			ls = append(ls, lu(a))
		}
		seats.n.Store(0)
		if n, no := putLanes(t, r.opBox, bx, "["+strings.Join(ls, ",")+"]"); n != len(want) || no != "" {
			t.Fatalf("%s: stored %d, refused %q, want %d", why, n, no, len(want))
		}
		if n := seats.n.Load(); n != 1 {
			t.Errorf("%s: the seats were read %d times, want once per put", why, n)
		}
		got := usageOf(t, r.e.st, bx)
		for a, w := range want {
			if got[a].WorkTenant != w {
				t.Errorf("%s: %s stamped %q, want %q", why, a, got[a].WorkTenant, w)
			}
		}
	}
	put("seats", want)
	var left []map[string]any
	for _, l := range logs.lines(t) {
		if m, _ := l["message"].(string); strings.Contains(m, "several workspaces seat") {
			left = append(left, l)
		}
	}
	if raw, _ := json.Marshal(left); len(left) != 1 || left[0]["agent"] != "c-623" || left[0]["box"] != bx ||
		left[0]["workspaces"] != 2.0 || strings.Contains(string(raw), r.w1) || strings.Contains(string(raw), r.w2) {
		t.Errorf("the log of the stamps left out: %s, want one line on c-623, 2 workspaces, none named", raw)
	}

	// The token stamp does not look at the seats. No day is summed here, so not
	// sameDay(): the clock it moves 12 h hides the next put from usageOf.
	m := now.UTC().Truncate(time.Minute).Add(-2 * time.Minute)
	if _, err := r.push(t, r.opBox, tokSample{agent: "c-621", vendor: "claude", minute: m, in: 10}); err != nil {
		t.Fatal(err)
	}
	rows, err := r.e.st.(store.FleetTokenStore).ListBuckets(ctx, m, "")
	if err != nil {
		t.Fatal(err)
	}
	booked := "no row"
	for _, b := range rows {
		if b.BoxTag == bx && b.AgentID == "c-621" {
			booked = b.WorkTenant
		}
	}
	if booked != "" {
		t.Errorf("tokens of c-621 booked to %q, want the operator's own", booked)
	}

	seats.down.Store(true)
	put("roster down", map[string]string{"c-621": "", "c-625": r.w2})
}
