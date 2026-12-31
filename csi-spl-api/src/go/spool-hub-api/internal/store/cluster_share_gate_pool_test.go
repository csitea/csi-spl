package store

import (
	"context"
	"testing"
	"time"
)

// Spec 199 2.1 (SPL-7152): a revoked pin neither shares a box nor takes it out
// of the pool, a box the operator lists leaves it only by the operator's own
// dedicated pin, and a sample ahead of now is not read. Each case has a base box
// of 16 CPUs where the workspace uses 4 cores, so its CPU % tells how many
// CPUs the pool has.
func TestClusterSharePool(t *testing.T) {
	const live, dedicated, revoked, revokedDedicated = "live", "dedicated", "revoked", "revoked dedicated"
	const listed, listedDedicated = "listed", "listed dedicated" // the operator's pin, and the box in fleet_desk_boxes
	type sample struct {
		at   time.Duration // from now
		cpus int
	}
	fresh := []sample{{-time.Minute, 16}}
	for _, c := range []struct {
		name         string
		op, csi, oth string // the box's pin in each workspace, "" = none
		samples      []sample
		want         float64
	}{
		{"a revoked dedicated pin leaves the box in", live, revokedDedicated, "", fresh, 32},
		{"a live dedicated pin beside a revoked one takes it out", live, revokedDedicated, dedicated, fresh, 16},
		{"a revoked operator pin leaves the box out", revoked, "", "", fresh, 16},
		{"a live pin of another workspace does not bring it back", revoked, live, "", fresh, 16},
		{"another workspace's machine with a listed box's name leaves the box in", listed, dedicated, "", fresh, 32},
		{"the operator's own dedicated pin takes a listed box out", listedDedicated, "", "", fresh, 16},
		{"only a sample ahead of now: out", live, "", "", []sample{{time.Microsecond, 16}}, 16},
		{"the good sample before one ahead of now", live, "", "", []sample{{-time.Minute, 16}, {time.Microsecond, 48}}, 32},
		{"a sample at now counts", live, "", "", []sample{{-time.Minute, 48}, {0, 16}}, 32},
		{"a sample at now to the microsecond counts", live, "", "", []sample{{-time.Minute, 48}, {900 * time.Nanosecond, 16}}, 32},
	} {
		for name, st := range drivers(t) {
			t.Run(c.name+"/"+name, func(t *testing.T) {
				ctx, now := context.Background(), gateNow
				must := func(err error) {
					t.Helper()
					if err != nil {
						t.Fatal(err)
					}
				}
				op, csi, oth := newTenant(t, st), newTenant(t, st), newTenant(t, st)
				base, box := uid("a-"), uid("b-")
				pin := func(ws, box, kind string) {
					t.Helper()
					if kind == "" {
						return
					}
					must(st.PutPin(ctx, ws, box, pubkey(), false, now, now))
					if kind == listed || kind == listedDedicated {
						_, _, err := st.(FleetDeskBoxes).PutFleetDeskBox(ctx, box, "HUM-1")
						must(err)
					}
					if kind == dedicated || kind == revokedDedicated || kind == listedDedicated {
						dedicate(t, st, ws, box)
					}
					if kind == revoked || kind == revokedDedicated {
						must(st.RevokePin(ctx, ws, box, now.Add(time.Second), now))
					}
				}
				stat := func(box string, s sample) {
					t.Helper()
					must(st.(BoxStats).AppendBoxStat(ctx, op, BoxStat{Box: box, WriterBox: box, At: now.Add(s.at), CPUs: s.cpus, MemTotalKB: 64 * gib, MemAvailKB: 32 * gib}))
				}
				pin(op, base, live)
				stat(base, fresh[0])
				putLanes(t, st.(BoxLaneUsageStore), base, now.Add(-time.Minute), BoxLaneUsage{AgentID: "c-101", WorkTenant: csi, CPUCores: 4})
				pin(op, box, c.op)
				pin(csi, box, c.csi)
				pin(oth, box, c.oth)
				for _, s := range c.samples {
					stat(box, s)
				}
				if got := 100 * 4 / readShare(t, st, csi, op, now).Workspaces[csi].CPUPct; got != c.want {
					t.Errorf("the pool has %v CPUs, want %v", got, c.want)
				}
			})
		}
	}
}
