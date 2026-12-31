package store

import (
	"context"
	"reflect"
	"testing"
	"time"
)

// TestClusterShareSeats: whose pending a live seat is, the same on both stores
// (spec 199 2.3, SPL-7152). No agent here has a fleet lane, so only its seat can
// count, and each seat is newer than the box's usage tick: `before` shows one
// that counts. The operator's own pin keeps the box in the pool, so `after`
// shows the rule about the seat and not the one about the box.
func TestClusterShareSeats(t *testing.T) {
	ctx, now := context.Background(), gateNow
	type uses = map[string]ClusterShareUse
	pending := ClusterShareUse{PendingPct: 10} // 1.6 of the box's 16 cores
	seat := func(_ *testing.T, st Store, ws, box string) error {
		return st.SetRoster(ctx, ws, box, []string{"c-301"}, now)
	}
	for _, c := range []struct {
		name          string
		opFirst       bool // the operator seats the agent, not the workspace
		change        func(t *testing.T, st Store, ws, box string) error
		before, after func(op, ws string) uses
	}{
		{"an agent the operator and a workspace seat is the workspace's", true, seat,
			func(op, _ string) uses { return uses{op: pending} },
			func(_, ws string) uses { return uses{ws: pending} }},
		{"a seat of a revoked pin is nobody's", false,
			func(_ *testing.T, st Store, ws, box string) error {
				return st.RevokePin(ctx, ws, box, now.Add(time.Second), now)
			},
			func(_, ws string) uses { return uses{ws: pending} },
			func(_, _ string) uses { return uses{} }},
		{"a seat on another machine with a listed box's name is nobody's", false,
			func(t *testing.T, st Store, ws, box string) error {
				dedicate(t, st, ws, box)
				_, _, err := st.(FleetDeskBoxes).PutFleetDeskBox(ctx, box, "HUM-1")
				return err
			},
			func(_, ws string) uses { return uses{ws: pending} },
			func(_, _ string) uses { return uses{} }},
		{"a seat of an archived workspace is nobody's", false,
			func(_ *testing.T, st Store, ws, _ string) error {
				return st.(OperatorWorkspaces).SetWorkspaceState(ctx, ws, true, true, now)
			},
			func(_, ws string) uses { return uses{ws: pending} },
			func(_, _ string) uses { return uses{} }},
	} {
		for name, st := range drivers(t) {
			t.Run(name+"/"+c.name, func(t *testing.T) {
				must := func(err error) {
					t.Helper()
					if err != nil {
						t.Fatal(err)
					}
				}
				op, ws, box := newTenant(t, st), newTenant(t, st), uid("a-")
				if ws < op { // by id alone the operator would come first
					op, ws = ws, op
				}
				for _, id := range []string{op, ws} {
					must(st.PutPin(ctx, id, box, pubkey(), false, now, now))
					must(st.TouchBox(ctx, id, box, now))
				}
				tick := now.Add(-time.Minute)
				must(st.(BoxStats).AppendBoxStat(ctx, op, BoxStat{Box: box, WriterBox: box, At: tick, CPUs: 16, Load1: 8, MemTotalKB: 64 * gib, MemAvailKB: 32 * gib}))
				putLanes(t, st.(BoxLaneUsageStore), box, tick, BoxLaneUsage{AgentID: "c-001", CPUCores: 1}) // a role seat: only the tick counts
				check := func(when string, want uses) {
					t.Helper()
					m := readShare(t, st, ws, op, now)
					if got := roundUse(m.Workspaces); !m.Pool || !reflect.DeepEqual(got, want) {
						t.Errorf("%s: pool %v\n got %v\nwant %v (operator %s, workspace %s)", when, m.Pool, got, want, op, ws)
					}
				}
				first := ws
				if c.opFirst {
					first = op
				}
				must(seat(t, st, first, box))
				check("before", c.before(op, ws))
				must(c.change(t, st, ws, box))
				check("after", c.after(op, ws))
			})
		}
	}
}
