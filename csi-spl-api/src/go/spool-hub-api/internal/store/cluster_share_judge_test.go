package store

import (
	"cmp"
	"errors"
	"math"
	"reflect"
	"strings"
	"testing"
	"time"
)

// Spec 199 row B1b part 2b (SPL-7152): the judge over the pool of gateReads,
// box-a and box-b of 16 cores, one new lane 1 % of the cluster. Tuesday 10:00
// in Berlin: csitea's min is 75, G's the 25 it leaves.
func TestClusterShareJudge(t *testing.T) {
	const window = "Mon,Tue,Wed,Thu,Fri 08:00-18:00 Europe/Berlin"
	type share = ErrClusterShareExceeded
	use := func(ws string, cores float32) BoxLaneUsage { // 32 cores are 100 %
		return BoxLaneUsage{Box: "box-a", AgentID: "c-900", WorkTenant: ws, CPUCores: cores}
	}
	tick := BoxLaneUsage{Box: "box-b", AgentID: "c-001"} // box-b did send its usage
	lane := func(box, id, ws string) shareLane { return shareLane{Box: box, AgentID: id, Tenant: ws} }
	reads := func(maxPct int, usage ...BoxLaneUsage) clusterShareReads {
		r := gateReads(append(usage, tick))
		r.schedules[0].Windows[0].MaxPct = maxPct
		return r
	}
	silent := func(maxPct int, lanes ...shareLane) clusterShareReads { // both boxes busy, no usage
		r := gateReads(nil, lanes...)
		r.schedules[0].Windows[0].MaxPct = maxPct
		r.boxes[0].BusyCores, r.boxes[1].BusyCores = 16, 16
		return r
	}
	waits := func(r clusterShareReads, ws string, stalled time.Time) clusterShareReads {
		r.waiting = append(r.waiting, ClusterShareWaiting{ws, stalled})
		return r
	}
	full := reads(75, use("csitea", 24)) // csitea at its max of 75
	atMax := &share{"csitea", "at_max", 75, 75, 75, window}
	owing := reads(100, use("csitea", 25.6)) // csitea at 80, above its min
	noPool, opFull, night := full, reads(100, use("", 32)), full
	noPool.boxes = nil
	opFull.schedules = []ClusterShareSchedule{shareSchedule("op", "Europe/Berlin", 10, 50)}
	night.schedules = []ClusterShareSchedule{shareSchedule("csitea", "Europe/Berlin", 10, 50, ClusterShareWindow{[]int{2}, "22:00", "06:00", 0, 60})}
	// Two are owed room: G by an estimated use of 12.5 % (first, 12.5 of 50) and
	// ws-min by a measured one of 12.5 % (12.5 of 20). csitea is above its min of 30.
	twoOwed := waits(waits(gateReads([]BoxLaneUsage{use("csitea", 19.2), use("ws-min", 4)}, lane("box-b", "c-301", "ws-other")),
		"ws-other", time.Time{}), "ws-min", time.Time{})
	twoOwed.schedules = []ClusterShareSchedule{shareSchedule("csitea", "Europe/Berlin", 30, 100), shareSchedule("ws-min", "Europe/Berlin", 20, 100)}
	// above a min of 70, one lane below the max
	owedNearMax := waits(gateReads([]BoxLaneUsage{use("csitea", 23.68)}, lane("box-b", "c-301", "ws-other")), "ws-other", time.Time{})
	owedNearMax.schedules = []ClusterShareSchedule{shareSchedule("csitea", "Europe/Berlin", 70, 75)}
	halfSilent := gateReads([]BoxLaneUsage{use("csitea", 24)}, lane("box-b", "c-301", "ws-other"))
	halfSilent.schedules[0].Windows[0].MaxPct = 75

	for _, c := range []struct {
		name, ws, box, had, next, note string
		r                              clusterShareReads
		dedicated                      bool
		want                           *share
	}{
		{name: "no pool", r: noPool, next: "c-101"},
		{name: "a box outside the pool", r: full, box: "box-vm", next: "c-101"},
		{name: "the asker's own pin is dedicated", r: full, dedicated: true, next: "c-101"},
		{name: "an empty roster", r: full, had: "c-101"},
		{name: "a roster that only removes", r: full, had: "c-101 c-102", next: "c-102"},
		{name: "role seats and no agent", r: full, next: "c-002 g-001@box-a HUM-17"},
		{name: "a seated agent under its id with a box", r: full, had: "c-101", next: "c-101@box-a"},
		{name: "at_max", r: full, had: "c-101", next: "c-101 c-102", want: atMax},
		{name: "a new agent with a box suffix", r: full, next: "c-102@box-a", want: atMax},
		{name: "below its min", r: reads(100, use("csitea", 8)), next: "c-101"},
		{name: "above its min, nobody waits", r: owing, next: "c-101"},
		{name: "min_owed", r: waits(owing, "ws-other", time.Time{}), next: "c-101", want: &share{"csitea", "min_owed", 75, 100, 80, window}},
		{name: "a stalled workspace owes nobody", r: waits(owing, "ws-other", gateNow.Add(time.Minute)), next: "c-101"},
		{name: "the last seat: 74 of 75", r: reads(75, use("csitea", 23.68)), next: "c-101"},
		{name: "the same agent twice is one", r: reads(75, use("csitea", 23.68)), next: "c-101 c-101 c-101@box-a"},
		{name: "the second is judged with the first", r: reads(75, use("csitea", 23.68)), next: "c-101 c-102", want: atMax},
		{name: "G: a member is held as G", r: reads(100, use("ws-other", 32)), ws: "ws-third", next: "c-101",
			want: &share{"ws-third", "at_max", 25, 100, 100, ""}},
		{name: "G: members never hold each other", r: waits(reads(100, use("ws-other", 16)), "ws-other", time.Time{}), ws: "ws-third", next: "c-101"},
		{name: "the operator's own", r: opFull, ws: "op", next: "c-101", want: &share{"op", "at_max", 10, 50, 100, ""}},
		{name: "outside its window", r: night, next: "c-101", want: &share{"csitea", "at_max", 10, 50, 75, ""}},
		{name: "missing data: the asker's", r: silent(75, lane("box-b", "c-201", "csitea"), lane("box-a", "c-201", "csitea"), lane("box-a", "c-202", "csitea")),
			next: "c-101", note: "cluster share: csitea admitted, its at_max rests on missing data; workspace csitea has no lane usage from box-a, box-b"},
		{name: "missing data: whom the min is owed to", r: waits(gateReads([]BoxLaneUsage{use("csitea", 25.6)}, lane("box-b", "c-301", "ws-other")), "ws-other", time.Time{}),
			next: "c-101", note: "cluster share: csitea admitted, its min_owed rests on missing data; workspace ws-other has no lane usage from box-b"},
		{name: "missing data: a debt on it is left out, the measured one behind it holds", r: twoOwed, next: "c-101",
			want: &share{"csitea", "min_owed", 30, 100, 60, ""}},
		{name: "missing data: the agents after a debt left out are judged", r: owedNearMax, next: "c-101 c-102",
			want: &share{"csitea", "at_max", 70, 75, 75, ""}},
		{name: "a silent box of another workspace", r: halfSilent, next: "c-101", want: atMax},
	} {
		t.Run(c.name, func(t *testing.T) {
			m, err := c.r.measure("op", gateNow)
			if err != nil {
				t.Fatal(err)
			}
			note, err := m.judge(cmp.Or(c.ws, "csitea"), cmp.Or(c.box, "box-a"), c.dedicated, strings.Fields(c.had), strings.Fields(c.next))
			var got *share
			if errors.As(err, &got) {
				got.UsedPct = math.Round(got.UsedPct*1e4) / 1e4
			}
			if note != c.note || (err != nil) != (c.want != nil) || !reflect.DeepEqual(got, c.want) {
				t.Errorf("got  %q %+v (%v)\nwant %q %+v", note, got, err, c.note, c.want)
			}
		})
	}
}

// TestClusterShareMeasureLane: the two values the judge reads beside the load.
func TestClusterShareMeasureLane(t *testing.T) {
	m, err := gateReads([]BoxLaneUsage{{Box: "box-a", AgentID: "c-101", WorkTenant: "csitea", CPUCores: 1}},
		shareLane{Box: "box-b", AgentID: "c-102", Tenant: "csitea"}, shareLane{Box: "box-b", AgentID: "c-103", Tenant: "csitea"},
		shareLane{Box: "box-b", AgentID: "c-104"}).measure("op", gateNow)
	want := map[string][]string{"csitea": {"box-b"}, ClusterShareGroup: {"box-b"}}
	if err != nil || math.Round(m.LanePct*1e4)/1e4 != 1 || !reflect.DeepEqual(m.Silent, want) {
		t.Errorf("lane %v %%, silent %v (%v), want 1 and %v", m.LanePct, m.Silent, err, want)
	}
}
