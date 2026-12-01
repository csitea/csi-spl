package store

import (
	"context"
	"errors"
	"maps"
	"slices"
	"testing"
	"time"
)

// rdb 0118: the fleet load target. A fresh row is the default 50 / 75 with
// no order; a patch sets, a null resets, low >= high or a bad box order is
// refused and leaves the row; another tenant's row is its own. A value the
// Go side refuses is a value the table refuses. Run on Memory and Postgres.
func TestFleetLoadTarget(t *testing.T) {
	ctx := context.Background()
	n := func(v int) *int { return &v }
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			fl, ok := st.(FleetLoadTarget)
			if !ok {
				t.Fatalf("%s keeps no fleet load target", name)
			}
			tid, other := newTenant(t, st), newTenant(t, st)
			got, err := fl.FleetLoadOf(ctx, tid)
			if err != nil || got.Low != nil || got.High != nil || got.BoxOrder != nil {
				t.Fatalf("fresh row = %+v, %v; want all unset", got, err)
			}
			if e := got.Effective(); e.Low != 50 || e.High != 75 || len(e.BoxOrder) != 0 {
				t.Fatalf("default in force = %+v, want 50/75 and no order", e)
			}
			got, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{LowSet: true, Low: n(40), HighSet: true, High: n(80),
				OrderSet: true, BoxOrder: []string{"box-a", "box-b"}})
			if err != nil || *got.Low != 40 || *got.High != 80 || !slices.Equal(got.BoxOrder, []string{"box-a", "box-b"}) {
				t.Fatalf("set = %+v, %v", got, err)
			}
			for _, bad := range []FleetLoadPatch{
				{HighSet: true, High: n(40)},                   // high == low in force
				{LowSet: true, Low: n(85)},                     // low above high in force
				{LowSet: true, Low: n(0)},                      // below the CHECK
				{HighSet: true, High: n(101)},                  // above the CHECK
				{OrderSet: true, BoxOrder: []string{"Box-s"}},  // not a box id
				{OrderSet: true, BoxOrder: []string{"a", "a"}}, // not distinct
			} {
				if _, err := fl.SetFleetLoad(ctx, tid, bad); !errors.Is(err, ErrBadFleetLoad) {
					t.Errorf("patch %+v: %v, want ErrBadFleetLoad", bad, err)
				}
			}
			if got, _ = fl.FleetLoadOf(ctx, tid); *got.Low != 40 || *got.High != 80 || len(got.BoxOrder) != 2 {
				t.Fatalf("a refused patch changed the row: %+v", got)
			}
			if o, _ := fl.FleetLoadOf(ctx, other); o.Low != nil || o.BoxOrder != nil {
				t.Fatalf("another tenant sees the row: %+v", o)
			}
			got, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{LowSet: true, OrderSet: true})
			if err != nil || got.Low != nil || got.BoxOrder != nil || *got.High != 80 {
				t.Fatalf("reset low + order = %+v, %v", got, err)
			}
			if got, _ = fl.FleetLoadOf(ctx, tid); got.Effective().Low != 50 || got.BoxOrder != nil {
				t.Fatalf("after reset = %+v", got)
			}
			if _, err := fl.FleetLoadOf(ctx, "no-such-tenant"); !errors.Is(err, ErrNotFound) {
				t.Fatalf("missing tenant: %v, want ErrNotFound", err)
			}
		})
	}
}

// rdb 0134: a per-box band overrides the fleet band for the boxes it names.
// A patch replaces the whole map, an empty map resets it, a bad entry (not a
// box id, a mark out of range, low >= high) is refused and leaves the row,
// and the fleet band stays the default for every other box.
func TestFleetLoadBoxBands(t *testing.T) {
	ctx := context.Background()
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			fl := st.(FleetLoadTarget)
			tid := newTenant(t, st)
			bands := map[string]BoxBand{"box-s": {Low: 60, High: 90}, "box-t": {Low: 20, High: 40}}
			got, err := fl.SetFleetLoad(ctx, tid, FleetLoadPatch{BoxesSet: true, Boxes: bands})
			if err != nil || !maps.Equal(got.Boxes, bands) || got.Low != nil {
				t.Fatalf("set boxes = %+v, %v", got, err)
			}
			if got, _ = fl.FleetLoadOf(ctx, tid); !maps.Equal(got.Boxes, bands) {
				t.Fatalf("read back = %+v", got.Boxes)
			}
			if e := got.Effective(); e.Low != 50 || e.High != 75 || e.Boxes["box-s"].High != 90 {
				t.Fatalf("in force = %+v", e)
			}
			for _, bad := range []map[string]BoxBand{
				{"Box-s": {Low: 60, High: 90}},  // not a box id
				{"box-s": {Low: 90, High: 90}},  // low == high
				{"box-s": {Low: 0, High: 50}},   // low below 1
				{"box-s": {Low: 50, High: 101}}, // high above 100
			} {
				if _, err := fl.SetFleetLoad(ctx, tid, FleetLoadPatch{BoxesSet: true, Boxes: bad}); !errors.Is(err, ErrBadFleetLoad) {
					t.Errorf("boxes %+v: %v, want ErrBadFleetLoad", bad, err)
				}
			}
			if got, _ = fl.FleetLoadOf(ctx, tid); !maps.Equal(got.Boxes, bands) {
				t.Fatalf("a refused patch changed the boxes: %+v", got.Boxes)
			}
			got, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{BoxesSet: true, Boxes: map[string]BoxBand{}})
			if err != nil || got.Boxes != nil {
				t.Fatalf("reset boxes = %+v, %v", got, err)
			}
			if got, _ = fl.FleetLoadOf(ctx, tid); got.Boxes != nil || len(got.Effective().Boxes) != 0 {
				t.Fatalf("after reset = %+v", got)
			}
		})
	}
}

// rdb 0149: the agent kinds switched off, and the timed pauses. A set
// replaces the kinds; every kind off, an unknown kind or a duplicate is
// refused and leaves the row; an empty set resets it. A pause merges per
// kind, a nil one lifts it, a write drops the pauses run out, and a pause
// with an unknown kind, no until or a bad box is refused. Control: the
// load band is untouched by either.
func TestFleetLoadAgentKinds(t *testing.T) {
	ctx := context.Background()
	now := time.Date(2026, 10, 7, 12, 0, 0, 0, time.UTC)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			fl := st.(FleetLoadTarget)
			tid := newTenant(t, st)
			if e := (FleetLoadStored{}).Effective(); len(e.AgentKindsOff) != 0 || len(e.Paused) != 0 {
				t.Fatalf("default = %+v, want every kind on", e)
			}
			got, err := fl.SetFleetLoad(ctx, tid, FleetLoadPatch{KindsOffSet: true, AgentKindsOff: []string{"grok", "qwen"}})
			if err != nil || !slices.Equal(got.AgentKindsOff, []string{"grok", "qwen"}) || got.Low != nil {
				t.Fatalf("set kinds off = %+v, %v", got, err)
			}
			for _, bad := range [][]string{
				{"claude", "grok", "agy", "qwen", "mistral", "codex"}, // every kind off (six, codex: SPL-5454)
				{"gpt"},          // not a kind
				{"grok", "grok"}, // not distinct
			} {
				if _, err := fl.SetFleetLoad(ctx, tid, FleetLoadPatch{KindsOffSet: true, AgentKindsOff: bad}); !errors.Is(err, ErrBadFleetLoad) {
					t.Errorf("kinds off %v: %v, want ErrBadFleetLoad", bad, err)
				}
			}
			if got, _ = fl.FleetLoadOf(ctx, tid); !slices.Equal(got.AgentKindsOff, []string{"grok", "qwen"}) {
				t.Fatalf("a refused patch changed the kinds: %+v", got.AgentKindsOff)
			}
			// CONTROL (spec 110): the old four off is no longer every kind,
			// mistral stays on.
			four := []string{"claude", "grok", "agy", "qwen"}
			if got, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{KindsOffSet: true, AgentKindsOff: four}); err != nil || !slices.Equal(got.AgentKindsOff, four) {
				t.Fatalf("four off with mistral on = %+v, %v", got.AgentKindsOff, err)
			}
			if _, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{KindsOffSet: true, AgentKindsOff: []string{"grok", "qwen"}}); err != nil {
				t.Fatal(err)
			}
			week := &KindPause{Until: now.Add(6 * time.Hour), Reason: "weekly limit", Box: "box-s"}
			old := &KindPause{Until: now.Add(-time.Minute), Reason: "ran out"}
			got, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{Now: now.Add(-time.Hour),
				Pauses: map[string]*KindPause{"agy": week, "claude": old}})
			if err != nil || len(got.Paused) != 2 || !got.Paused["agy"].Until.Equal(week.Until) {
				t.Fatalf("pause = %+v, %v", got.Paused, err)
			}
			if got, _ = fl.FleetLoadOf(ctx, tid); got.Paused["agy"].Box != "box-s" || got.Paused["agy"].Reason != "weekly limit" {
				t.Fatalf("pause read back = %+v", got.Paused)
			}
			if live := got.Effective().LivePauses(now); len(live.Paused) != 1 || live.Paused["agy"].Reason == "" {
				t.Fatalf("live pauses at now = %+v, want agy only", live.Paused)
			}
			got, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{Now: now, Pauses: map[string]*KindPause{"grok": week}})
			if err != nil || len(got.Paused) != 2 || got.Paused["claude"].Reason != "" {
				t.Fatalf("a write keeps the run-out pause: %+v, %v", got.Paused, err)
			}
			for _, bad := range []map[string]*KindPause{
				{"gpt": week},                               // not a kind
				{"grok": {Reason: "no until"}},              // no until
				{"grok": {Until: week.Until, Box: "Box-S"}}, // not a box id
				{"grok": {Until: week.Until, Reason: string(make([]byte, MaxPauseReason+1))}}, // reason too long
			} {
				if _, err := fl.SetFleetLoad(ctx, tid, FleetLoadPatch{Now: now, Pauses: bad}); !errors.Is(err, ErrBadFleetLoad) {
					t.Errorf("pause %+v: %v, want ErrBadFleetLoad", bad, err)
				}
			}
			got, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{Now: now, Pauses: map[string]*KindPause{"grok": nil, "agy": nil},
				KindsOffSet: true})
			if err != nil || got.Paused != nil || got.AgentKindsOff != nil {
				t.Fatalf("lift + reset = %+v, %v", got, err)
			}
			if got, _ = fl.FleetLoadOf(ctx, tid); got.Paused != nil || got.AgentKindsOff != nil || got.Effective().Low != 50 {
				t.Fatalf("after reset = %+v", got)
			}
		})
	}
}

// rdb 0152: the runner CPU cap. Unset is the default 80; a set lands and
// reads back, a value outside 1..100 (fleet-wide or a box's) is refused and
// leaves the row, a box's own cap rides its band, and a nil resets it.
// Control: the load band is untouched.
func TestFleetLoadRunnerCPU(t *testing.T) {
	ctx := context.Background()
	n := func(v int) *int { return &v }
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			fl := st.(FleetLoadTarget)
			tid := newTenant(t, st)
			got, err := fl.FleetLoadOf(ctx, tid)
			if err != nil || got.RunnerCPUPct != nil || got.Effective().RunnerCPUPct != DefaultRunnerCPUPct {
				t.Fatalf("fresh row = %+v, %v; want unset, 80 in force", got, err)
			}
			got, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{RunnerCPUSet: true, RunnerCPUPct: n(70)})
			if err != nil || *got.RunnerCPUPct != 70 || got.Low != nil {
				t.Fatalf("set = %+v, %v", got, err)
			}
			for _, bad := range []FleetLoadPatch{
				{RunnerCPUSet: true, RunnerCPUPct: n(0)},
				{RunnerCPUSet: true, RunnerCPUPct: n(101)},
				{BoxesSet: true, Boxes: map[string]BoxBand{"box-s": {Low: 50, High: 75, RunnerCPUPct: 101}}},
				{BoxesSet: true, Boxes: map[string]BoxBand{"box-s": {Low: 50, High: 75, RunnerCPUPct: -1}}},
			} {
				if _, err := fl.SetFleetLoad(ctx, tid, bad); !errors.Is(err, ErrBadFleetLoad) {
					t.Errorf("patch %+v: %v, want ErrBadFleetLoad", bad, err)
				}
			}
			bands := map[string]BoxBand{"box-s": {Low: 50, High: 75, RunnerCPUPct: 60}, "box-t": {Low: 20, High: 40}}
			if _, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{BoxesSet: true, Boxes: bands}); err != nil {
				t.Fatalf("set a box's cap: %v", err)
			}
			if got, _ = fl.FleetLoadOf(ctx, tid); *got.RunnerCPUPct != 70 || !maps.Equal(got.Boxes, bands) {
				t.Fatalf("read back = %+v", got)
			}
			got, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{RunnerCPUSet: true})
			if err != nil || got.RunnerCPUPct != nil || got.Effective().RunnerCPUPct != 80 || got.Effective().Low != 50 {
				t.Fatalf("reset = %+v, %v", got, err)
			}
		})
	}
}

// rdb 0185: the CI overflow switch and the runner core count. Unset is
// overflow on and 0 cores (the cnf share); both land and read back, a count
// outside 0..256 (fleet-wide or a box's) is refused and leaves the row, a
// box's own count rides its band, and a nil resets each.
// Control: the runner CPU cap is untouched.
func TestFleetLoadCIOverflow(t *testing.T) {
	ctx := context.Background()
	n := func(v int) *int { return &v }
	off := false
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			fl := st.(FleetLoadTarget)
			tid := newTenant(t, st)
			got, err := fl.FleetLoadOf(ctx, tid)
			if e := got.Effective(); err != nil || got.CIOverflow != nil || got.RunnerCPUs != nil || !e.CIOverflow || e.RunnerCPUs != 0 {
				t.Fatalf("fresh row = %+v, %v; want unset, overflow on and 0 cores in force", got, err)
			}
			got, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{CIOverflowSet: true, CIOverflow: &off, RunnerCPUsSet: true, RunnerCPUs: n(12)})
			if err != nil || *got.CIOverflow || *got.RunnerCPUs != 12 || got.RunnerCPUPct != nil {
				t.Fatalf("set = %+v, %v", got, err)
			}
			for _, bad := range []FleetLoadPatch{
				{RunnerCPUsSet: true, RunnerCPUs: n(-1)},
				{RunnerCPUsSet: true, RunnerCPUs: n(MaxRunnerCPUs + 1)},
				{BoxesSet: true, Boxes: map[string]BoxBand{"box-s": {Low: 50, High: 75, RunnerCPUs: MaxRunnerCPUs + 1}}},
				{BoxesSet: true, Boxes: map[string]BoxBand{"box-s": {Low: 50, High: 75, RunnerCPUs: -1}}},
			} {
				if _, err := fl.SetFleetLoad(ctx, tid, bad); !errors.Is(err, ErrBadFleetLoad) {
					t.Errorf("patch %+v: %v, want ErrBadFleetLoad", bad, err)
				}
			}
			bands := map[string]BoxBand{"box-s": {Low: 50, High: 75, RunnerCPUs: 4}, "box-t": {Low: 20, High: 40, RunnerCPUPct: 60, RunnerCPUs: 256}}
			if _, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{BoxesSet: true, Boxes: bands}); err != nil {
				t.Fatalf("set a box's count: %v", err)
			}
			if got, _ = fl.FleetLoadOf(ctx, tid); *got.RunnerCPUs != 12 || *got.CIOverflow || !maps.Equal(got.Boxes, bands) {
				t.Fatalf("read back = %+v", got)
			}
			got, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{CIOverflowSet: true, RunnerCPUsSet: true})
			if e := got.Effective(); err != nil || got.CIOverflow != nil || got.RunnerCPUs != nil || !e.CIOverflow || e.RunnerCPUs != 0 ||
				e.RunnerCPUPct != DefaultRunnerCPUPct {
				t.Fatalf("reset = %+v, %v", got, err)
			}
		})
	}
}

// Owner HUM-10, t1 f456ecd5 msg 61cd77e7: a box's band carries an aim,
// low <= aim <= high, that lands and reads back with the band; an aim
// outside its band is refused and leaves the row. Control: no aim (0) is
// still a valid band, as before.
func TestFleetLoadBoxAim(t *testing.T) {
	ctx := context.Background()
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			fl := st.(FleetLoadTarget)
			tid := newTenant(t, st)
			bands := map[string]BoxBand{"box-s": {Low: 70, High: 90, Aim: 80}, "box-t": {Low: 40, High: 60}}
			if _, err := fl.SetFleetLoad(ctx, tid, FleetLoadPatch{BoxesSet: true, Boxes: bands}); err != nil {
				t.Fatalf("set an aim: %v", err)
			}
			if got, _ := fl.FleetLoadOf(ctx, tid); !maps.Equal(got.Boxes, bands) {
				t.Fatalf("read back = %+v, want %+v", got.Boxes, bands)
			}
			for _, aim := range []int{69, 91, -1} {
				bad := FleetLoadPatch{BoxesSet: true, Boxes: map[string]BoxBand{"box-s": {Low: 70, High: 90, Aim: aim}}}
				if _, err := fl.SetFleetLoad(ctx, tid, bad); !errors.Is(err, ErrBadFleetLoad) {
					t.Errorf("aim %d on 70..90: %v, want ErrBadFleetLoad", aim, err)
				}
			}
			for _, aim := range []int{70, 90} {
				edge := FleetLoadPatch{BoxesSet: true, Boxes: map[string]BoxBand{"box-s": {Low: 70, High: 90, Aim: aim}}}
				if _, err := fl.SetFleetLoad(ctx, tid, edge); err != nil {
					t.Errorf("aim %d on 70..90 (the edge): %v, want ok", aim, err)
				}
			}
		})
	}
}

// rdb 0341 (spec 192 row L5, R8, R10): an agent kind's pause per workspace,
// kind and box. A box's lift takes its own entry only: the same kind on
// another box, and another workspace's same box, keep theirs. A lift with
// a restart report stays as a run-out record, out of the live pauses; a
// record older than MaxKindPause goes on the next write. LegacyFromBoxes
// keeps the rdb 0149 view as each kind's latest live box pause. A bad
// entry is refused and leaves the rows. Run on Memory and Postgres.
func TestFleetLoadBoxPauses(t *testing.T) {
	ctx := context.Background()
	now := time.Now().UTC().Truncate(time.Second)
	pz := func(box string, d time.Duration) *KindPause {
		return &KindPause{Until: now.Add(d), Reason: "usage limit", Box: box}
	}
	set := func(kind, box string, p *KindPause) FleetLoadPatch {
		return FleetLoadPatch{Now: now, LegacyFromBoxes: true, BoxPauses: map[string]map[string]*KindPause{kind: {box: p}}}
	}
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			fl := st.(FleetLoadTarget)
			w1, w2 := newTenant(t, st), newTenant(t, st)
			for _, p := range []FleetLoadPatch{set("claude", "box-a", pz("box-a", time.Hour)), set("claude", "box-b", pz("box-b", 2*time.Hour))} {
				if _, err := fl.SetFleetLoad(ctx, w1, p); err != nil {
					t.Fatal(err)
				}
			}
			if _, err := fl.SetFleetLoad(ctx, w2, set("claude", "box-a", pz("box-a", time.Hour))); err != nil {
				t.Fatal(err)
			}
			got, _ := fl.FleetLoadOf(ctx, w1)
			if len(got.BoxPauses["claude"]) != 2 || got.Paused["claude"].Box != "box-b" {
				t.Fatalf("CONTROL: w1 = %+v legacy %+v", got.BoxPauses, got.Paused)
			}
			three := 3
			lift := &KindPause{Until: now, Reason: "switched", Box: "box-b", Restarted: &three, Skipped: []string{"c-104"}}
			got, err := fl.SetFleetLoad(ctx, w1, set("claude", "box-b", lift))
			if err != nil {
				t.Fatal(err)
			}
			if live := got.Effective().LivePauses(now).BoxPauses; len(live["claude"]) != 1 || live["claude"]["box-a"].Box != "box-a" {
				t.Fatalf("R8: box-b's lift took box-a's pause too: %+v", live)
			}
			if got.Paused["claude"].Box != "box-a" {
				t.Fatalf("legacy after box-b's lift = %+v, want box-a's", got.Paused)
			}
			if got, _ = fl.FleetLoadOf(ctx, w1); got.BoxPauses["claude"]["box-b"].Restarted == nil ||
				*got.BoxPauses["claude"]["box-b"].Restarted != 3 || !slices.Equal(got.BoxPauses["claude"]["box-b"].Skipped, []string{"c-104"}) {
				t.Fatalf("the lift record = %+v", got.BoxPauses["claude"]["box-b"])
			}
			if got, _ = fl.SetFleetLoad(ctx, w1, set("claude", "box-a", nil)); got.Paused != nil || got.Effective().LivePauses(now).BoxPauses["claude"] != nil {
				t.Fatalf("w1's last lift left a pause: %+v %+v", got.BoxPauses, got.Paused)
			}
			if o, _ := fl.FleetLoadOf(ctx, w2); o.BoxPauses["claude"]["box-a"].Until != now.Add(time.Hour) {
				t.Fatalf("R10: w1's lifts reached w2: %+v", o.BoxPauses)
			}
			later := FleetLoadPatch{Now: now.Add(MaxKindPause + time.Minute), BoxPauses: map[string]map[string]*KindPause{"grok": {"box-c": nil}}}
			if got, _ = fl.SetFleetLoad(ctx, w1, later); got.BoxPauses != nil {
				t.Fatalf("a record older than MaxKindPause stayed: %+v", got.BoxPauses)
			}
			long := string(make([]rune, MaxPauseReason+1))
			for _, bad := range []FleetLoadPatch{
				set("gpt", "box-a", pz("box-a", time.Hour)),
				set("claude", "Box A", pz("Box A", time.Hour)),
				set("claude", "box-a", &KindPause{Reason: "no until"}),
				set("claude", "box-a", &KindPause{Until: now.Add(time.Hour), Reason: long}),
				set("claude", "box-a", &KindPause{Until: now, Skipped: []string{"not an id!"}}),
			} {
				if _, err := fl.SetFleetLoad(ctx, w2, bad); !errors.Is(err, ErrBadFleetLoad) {
					t.Errorf("bad box pause %+v = %v, want ErrBadFleetLoad", bad.BoxPauses, err)
				}
			}
			if o, _ := fl.FleetLoadOf(ctx, w2); len(o.BoxPauses["claude"]) != 1 || o.Paused["claude"].Box != "box-a" {
				t.Fatalf("a refused write changed w2: %+v %+v", o.BoxPauses, o.Paused)
			}
			if _, err := fl.SetFleetLoad(ctx, w2, FleetLoadPatch{Now: now, LegacyFromBoxes: true,
				BoxPauses: map[string]map[string]*KindPause{"claude": {AllBoxes: nil}}}); err != nil {
				t.Fatal(err)
			}
			if o, _ := fl.FleetLoadOf(ctx, w2); o.BoxPauses != nil || o.Paused != nil {
				t.Fatalf("the lift on every box left %+v %+v", o.BoxPauses, o.Paused)
			}
		})
	}
}
