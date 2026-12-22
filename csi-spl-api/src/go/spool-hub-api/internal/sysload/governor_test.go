// SPDX-License-Identifier: AGPL-3.0-only

package sysload

import (
	"context"
	"encoding/json"
	"errors"
	"testing"
)

func cpu(p float64) Reading { return Reading{CPUPct: p} }

// exact returns a governor with no smoothing, so a reading sets the EMA.
func exact() *Governor {
	cfg := DefaultConfig()
	cfg.Alpha = 1
	return NewGovernor(cfg)
}

func TestEMAAlphaPointThree(t *testing.T) {
	g := NewGovernor(DefaultConfig())
	near(t, "first reading primes", g.Observe(cpu(50)).HWLoadPct, 50)
	near(t, "0.3*100 + 0.7*50", g.Observe(cpu(100)).HWLoadPct, 65)
	near(t, "0.3*0 + 0.7*65", g.Observe(cpu(0)).HWLoadPct, 45.5)
}

// The composite is the bottleneck, never the average: RAM 92 / CPU 30 is 92.
func TestRawIsMaxNotAverage(t *testing.T) {
	s := exact().Observe(Reading{CPUPct: 30, RAMPct: 92})
	near(t, "HWLoadPct", s.HWLoadPct, 92)
	if s.Action != Throttle {
		t.Fatalf("action %s, want THROTTLE", s.Action)
	}
}

func TestBands(t *testing.T) {
	for _, tc := range []struct {
		load float64
		want Action
	}{
		{0, ScaleUp}, {69.9, ScaleUp}, {70, Hold}, {77.5, Hold}, {85, Hold}, {85.1, Throttle}, {100, Throttle},
	} {
		if got := exact().Observe(cpu(tc.load)).Action; got != tc.want {
			t.Errorf("load %.1f: %s, want %s", tc.load, got, tc.want)
		}
	}
}

// A THROTTLE holds while the smoothed load is >= 75 and releases under it.
func TestThrottleHysteresis(t *testing.T) {
	g := exact()
	steps := []struct {
		load float64
		want Action
	}{
		{84, Hold}, {85.1, Throttle}, {80, Throttle}, {75, Throttle}, {74.9, Hold},
		{80, Hold}, {69, ScaleUp}, {90, Throttle}, {60, ScaleUp},
	}
	for i, st := range steps {
		if got := g.Observe(cpu(st.load)).Action; got != st.want {
			t.Fatalf("step %d load %.1f: %s, want %s", i, st.load, got, st.want)
		}
		if g.Decision() != st.want {
			t.Fatalf("step %d: Decision %s, want %s", i, g.Decision(), st.want)
		}
	}
}

func TestPSIOverride(t *testing.T) {
	for _, tc := range []struct {
		name     string
		r        Reading
		wantLoad float64
		want     Action
	}{
		{"mem over 5.0", Reading{CPUPct: 10, PSIMemAvg10: 5.01}, 86, Throttle},
		{"mem at 5.0", Reading{CPUPct: 10, PSIMemAvg10: 5.0}, 10, ScaleUp},
		{"cpu over 15.0", Reading{CPUPct: 10, PSICPUAvg10: 15.01}, 86, Throttle},
		{"cpu at 15.0", Reading{CPUPct: 10, PSICPUAvg10: 15.0}, 10, ScaleUp},
		{"higher load kept", Reading{CPUPct: 95, PSIMemAvg10: 30}, 95, Throttle},
	} {
		s := exact().Observe(tc.r)
		near(t, tc.name+" HWLoadPct", s.HWLoadPct, tc.wantLoad)
		if s.Action != tc.want {
			t.Errorf("%s: %s, want %s", tc.name, s.Action, tc.want)
		}
	}
}

// The PSI floor is not fed into the EMA, and its THROTTLE releases by the
// same < 75 rule once the stall is gone.
func TestPSIThrottleReleases(t *testing.T) {
	g := NewGovernor(DefaultConfig())
	g.Observe(Reading{CPUPct: 40, PSIMemAvg10: 9})
	s := g.Observe(cpu(40))
	near(t, "EMA without the floor", s.HWLoadPct, 40)
	if s.Action != ScaleUp {
		t.Fatalf("after the stall, load 40: %s, want SCALE_UP", s.Action)
	}
	g = exact()
	g.Observe(Reading{CPUPct: 80, PSICPUAvg10: 20})
	if got := g.Observe(cpu(80)).Action; got != Throttle {
		t.Fatalf("stall gone, load 80 (>= 75): %s, want THROTTLE held", got)
	}
}

func TestNoReadingIsThrottle(t *testing.T) {
	g := NewGovernor(DefaultConfig())
	if g.Decision() != Throttle || g.Status().Action != Throttle {
		t.Fatalf("a blind governor must answer THROTTLE, got %s", g.Decision())
	}
}

func TestStatusJSONShape(t *testing.T) {
	s := Status{HWLoadPct: 76.44, CPUPct: 76.44, RAMPct: 68.06, PSICPUAvg10: 1.24, PSIMemAvg10: 0, Action: Hold}
	b, err := json.Marshal(s.Rounded())
	if err != nil {
		t.Fatal(err)
	}
	want := `{"hw_load_pct":76.4,"cpu_pct":76.4,"ram_pct":68.1,"psi_cpu_avg10":1.2,"psi_mem_avg10":0,"action":"HOLD"}`
	if string(b) != want {
		t.Fatalf("json\n got %s\nwant %s", b, want)
	}
}

// Run measures, observes and reports each tick until its context ends.
func TestRunTicks(t *testing.T) {
	f := newFixture(t)
	f.stat(100, 100, 800, 0)
	busy := []uint64{400, 700, 1000}
	tick := 0
	var got []Status
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	f.onSleep = func() {
		if len(f.slept)%2 == 1 { // the MinWindow sleep inside Measure
			f.stat(busy[tick], 100, 1300+uint64(tick)*500, 200)
			tick++
		} else if tick == len(busy) {
			f.cancelled = true
		}
	}
	err := NewGovernor(DefaultConfig()).Run(ctx, f.collector(), func(s Status) { got = append(got, s) })
	if !errors.Is(err, context.Canceled) {
		t.Fatalf("Run: %v, want context.Canceled", err)
	}
	if len(got) != 3 {
		t.Fatalf("%d statuses, want 3", len(got))
	}
	if f.slept[1] != DefaultConfig().Interval-MinWindow {
		t.Fatalf("tick sleep %v, want %v", f.slept[1], DefaultConfig().Interval-MinWindow)
	}
	near(t, "first tick CPUPct", got[0].CPUPct, 30)
}

func TestRunStopsOnMeasureError(t *testing.T) {
	f := newFixture(t)
	if err := NewGovernor(DefaultConfig()).Run(context.Background(), f.collector(), nil); err == nil {
		t.Fatal("a /proc/stat that never advances must end Run with an error")
	}
}
