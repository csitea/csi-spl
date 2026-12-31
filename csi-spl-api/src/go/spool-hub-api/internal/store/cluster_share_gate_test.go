package store

import (
	"math"
	"reflect"
	"testing"
	"time"
)

// Spec 199 row B1b part 2a (SPL-7152): the measure of 2.3. AC-01, AC-16,
// AC-17, AC-21 (group, paused); red control C1.

const gib = 1 << 20 // in kB

var gateNow = time.Date(2026, 12, 1, 9, 0, 0, 0, time.UTC) // Tuesday 10:00 CET

func gateTick(box string) time.Time {
	return gateNow.Add(map[string]time.Duration{"box-a": -4 * time.Minute, "box-b": -time.Minute}[box])
}

// gateReads is the pool of 6.1, two boxes of 16 cores and 64 GiB whose ticks
// differ, csitea scheduled, and a lane estimate of 1 % of the cluster.
func gateReads(usage []BoxLaneUsage, lanes ...shareLane) clusterShareReads {
	for i := range usage {
		usage[i].At = gateTick(usage[i].Box)
	}
	return clusterShareReads{boxes: []shareBox{{"box-a", 16, 8, 64 * gib, 32 * gib}, {"box-b", 16, 4, 64 * gib, 16 * gib}},
		usage: usage, lanes: lanes, estCores: 0.32, estKB: gib, schedules: []ClusterShareSchedule{shareCsitea()}}
}

func roundUse(uses map[string]ClusterShareUse) map[string]ClusterShareUse {
	r := func(f float64) float64 { return math.Round(f*1e4) / 1e4 }
	out := map[string]ClusterShareUse{}
	for id, u := range uses {
		out[id] = ClusterShareUse{r(u.CPUPct), r(u.RAMPct), r(u.PendingPct), u.Estimated}
	}
	return out
}

func TestClusterShareMeasure(t *testing.T) {
	type uses = map[string]ClusterShareUse
	both := []BoxLaneUsage{{Box: "box-a", AgentID: "c-101", WorkTenant: "csitea", CPUCores: 14},
		{Box: "box-b", AgentID: "c-101", WorkTenant: "csitea", CPUCores: 10}}
	a, b := gateTick("box-a"), gateTick("box-b")
	for _, c := range []struct {
		name      string
		r         clusterShareReads
		ws, units uses
	}{
		{"AC-01: 24 of 32 cores over two boxes", gateReads(both), uses{"csitea": {CPUPct: 75}}, uses{"csitea": {CPUPct: 75}}},
		{"swap is RAM, no work_tenant is the operator's, a role seat and a box outside the pool are nobody's", gateReads([]BoxLaneUsage{
			{Box: "box-a", AgentID: "c-101", RSSKB: 24 * gib, SwapKB: 8 * gib}, {Box: "box-a", AgentID: "c-001", CPUCores: 9},
			{Box: "box-vm", AgentID: "c-101", WorkTenant: "csitea", CPUCores: 9}}),
			uses{"op": {RAMPct: 25}}, uses{ClusterShareGroup: {RAMPct: 25}}},
		{"AC-16: pending is a lane newer than its own box's tick and not in it", gateReads(both,
			shareLane{Box: "box-a", AgentID: "c-102", Tenant: "csitea", Since: a.Add(time.Second)},
			shareLane{Box: "box-a", AgentID: "c-102", Tenant: "op", Since: gateNow}, // its seat: the lane counts
			shareLane{Box: "box-a", AgentID: "c-103", Tenant: "csitea", Since: a},   // exactly at the tick
			shareLane{Box: "box-b", AgentID: "c-104", Tenant: "csitea", Since: b.Add(-time.Second)},
			shareLane{Box: "box-b", AgentID: "c-101", Tenant: "csitea", Since: gateNow}, // sampled, then written again
			shareLane{Box: "box-b", AgentID: "c-105", Tenant: "csitea", Since: gateNow, Paused: true},
			shareLane{Box: "box-b", AgentID: "c-002", Since: gateNow}, shareLane{Box: "box-vm", AgentID: "c-106", Since: gateNow}),
			uses{"csitea": {75, 0, 1, false}}, uses{"csitea": {75, 0, 1, false}}},
		{"a box with no fresh usage is estimated, never 0", gateReads(both[:1],
			shareLane{Box: "box-b", AgentID: "c-101", Tenant: "csitea", Since: gateNow}, shareLane{Box: "box-b", AgentID: "c-102", Paused: true}),
			uses{"csitea": {50, 6.25, 0, true}, "op": {6.25, 6.25, 0, true}},
			uses{"csitea": {50, 6.25, 0, true}, ClusterShareGroup: {6.25, 6.25, 0, true}}},
	} {
		m, err := c.r.measure("op", gateNow)
		if ws, units := roundUse(m.Workspaces), roundUse(m.Units); err != nil || !m.Pool || !reflect.DeepEqual(ws, c.ws) || !reflect.DeepEqual(units, c.units) {
			t.Errorf("%s: pool %v (%v)\n got %v %v\nwant %v %v", c.name, m.Pool, err, ws, units, c.ws, c.units)
		}
	}
}

// TestClusterShareMeasureGroup: a disabled schedule and a workspace with none
// are G, whose Used is 25 (CPU 25, RAM 25), not 50; no capacity is no pool.
func TestClusterShareMeasureGroup(t *testing.T) {
	r := gateReads([]BoxLaneUsage{{Box: "box-a", AgentID: "c-101", WorkTenant: "ws-gone", CPUCores: 8},
		{Box: "box-a", AgentID: "c-102", WorkTenant: "csitea", RSSKB: 32 * gib}})
	r.schedules[0].Enabled = false
	m, err := r.measure("op", gateNow)
	if used := m.Load().UsedPct; err != nil || !reflect.DeepEqual(used, map[string]float64{ClusterShareGroup: 25}) {
		t.Errorf("used %v (%v), want G at 25", used, err)
	}
	for name, boxes := range map[string][]shareBox{"empty": nil, "no RAM": {{Box: "box-a", CPUs: 16}}} {
		r.boxes = boxes
		if m, err := r.measure("op", gateNow); err != nil || m.Pool || len(m.Workspaces) != 0 {
			t.Errorf("%s: %+v (%v), want no pool", name, m, err)
		}
	}
}
