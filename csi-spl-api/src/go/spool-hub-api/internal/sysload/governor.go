// SPDX-License-Identifier: AGPL-3.0-only

package sysload

import (
	"context"
	"math"
	"sync"
	"time"
)

// Action is the admission decision for one more agent.
type Action string

// The three admission decisions.
const (
	ScaleUp  Action = "SCALE_UP" // smoothed load < 70: safe to launch another agent
	Hold     Action = "HOLD"     // 70-85: the optimal band, keep concurrency
	Throttle Action = "THROTTLE" // > 85 or PSI stall: block new spawns until < 75
)

// Config holds the governor's thresholds; DefaultConfig is the owner's spec.
type Config struct {
	Alpha         float64       // EMA weight of the newest raw load
	ScaleUpBelow  float64       // smoothed load under this: SCALE_UP
	ThrottleAbove float64       // smoothed load over this: THROTTLE
	ReleaseBelow  float64       // a THROTTLE holds until the smoothed load is under this
	PSIMemMax     float64       // psi memory some avg10 over this: THROTTLE at once
	MemSpareKB    uint64        // MemAvailable from which a lane's own limit may explain psi mem
	PSICPUMax     float64       // psi cpu some avg10 over this: THROTTLE at once
	PSIFloor      float64       // hw_load_pct under a PSI stall is at least this
	Interval      time.Duration // the sampling ticker of Run
}

// DefaultConfig is spec 122 section 15 (owner HUM-10, t1 e9310604). MemSpareKB
// is the 8 GiB a box must have free to take a lane (cnf
// env.box.fleet_load.pick.room.min_avail_gb).
func DefaultConfig() Config {
	return Config{Alpha: 0.3, ScaleUpBelow: 70, ThrottleAbove: 85, ReleaseBelow: 75,
		PSIMemMax: 5, PSICPUMax: 15, MemSpareKB: 8 << 20, PSIFloor: 86, Interval: 5 * time.Second}
}

// Status is the governor's last answer; its JSON is the hwload CLI's line.
type Status struct {
	HWLoadPct   float64 `json:"hw_load_pct"`
	CPUPct      float64 `json:"cpu_pct"`
	RAMPct      float64 `json:"ram_pct"`
	PSICPUAvg10 float64 `json:"psi_cpu_avg10"`
	PSIMemAvg10 float64 `json:"psi_mem_avg10"`
	Action      Action  `json:"action"`
	// OwnLimitLanes stand at their own memory.high, and that alone is why
	// psi_mem_avg10 is over its mark: it does not throttle the box.
	OwnLimitLanes []string `json:"own_limit_lanes,omitempty"`
	// LaneErr is why no lane could be named, so the stall counts as the box's.
	LaneErr string `json:"lane_err,omitempty"`
}

// Rounded returns s with every number rounded to one decimal.
func (s Status) Rounded() Status {
	r := func(v float64) float64 { return math.Round(v*10) / 10 }
	return Status{HWLoadPct: r(s.HWLoadPct), CPUPct: r(s.CPUPct), RAMPct: r(s.RAMPct),
		PSICPUAvg10: r(s.PSICPUAvg10), PSIMemAvg10: r(s.PSIMemAvg10), Action: s.Action,
		OwnLimitLanes: s.OwnLimitLanes, LaneErr: s.LaneErr}
}

// Governor smooths the raw load and decides admission with hysteresis.
// It is safe for concurrent use: Run feeds it, Decision reads it.
type Governor struct {
	mu        sync.Mutex
	cfg       Config
	ema       float64
	primed    bool
	throttled bool
	last      Status
}

// NewGovernor starts a governor with no reading yet: Decision answers
// THROTTLE until the first Observe, so nothing spawns on a blind start.
func NewGovernor(cfg Config) *Governor {
	return &Governor{cfg: cfg, last: Status{Action: Throttle}}
}

// Observe folds one reading in and returns the new status.
//
//	raw  = max(cpu_pct, ram_pct)            (never their average)
//	ema  = alpha*raw + (1-alpha)*ema        (the first reading primes it)
//	PSI  mem > 5.0 (and not a lane at its own limit, lanes.go) or cpu > 15.0  ->  hw_load_pct = max(ema, 86), THROTTLE
//	else ema > 85 -> THROTTLE, held until ema < 75; ema >= 70 -> HOLD;
//	     else SCALE_UP
//
// The PSI floor is not fed back into the EMA: it is an override of the
// answer, and the THROTTLE it sets is released by the same ema < 75 rule.
func (g *Governor) Observe(r Reading) Status {
	g.mu.Lock()
	defer g.mu.Unlock()
	raw := math.Max(r.CPUPct, r.RAMPct)
	if g.primed {
		g.ema = g.cfg.Alpha*raw + (1-g.cfg.Alpha)*g.ema
	} else {
		g.ema, g.primed = raw, true
	}
	s := Status{HWLoadPct: g.ema, CPUPct: r.CPUPct, RAMPct: r.RAMPct,
		PSICPUAvg10: r.PSICPUAvg10, PSIMemAvg10: r.PSIMemAvg10}
	s.OwnLimitLanes = g.cfg.ownLimitLanes(r)
	memStall := r.PSIMemAvg10 > g.cfg.PSIMemMax && s.OwnLimitLanes == nil
	if memStall && r.LaneErr != nil {
		s.LaneErr = r.LaneErr.Error()
	}
	stall := memStall || r.PSICPUAvg10 > g.cfg.PSICPUMax
	s.Action = g.decide(stall)
	if stall {
		s.HWLoadPct = math.Max(s.HWLoadPct, g.cfg.PSIFloor)
	}
	g.last = s
	return s
}

// decide applies the bands and the hysteresis to g.ema; g.mu is held.
func (g *Governor) decide(stall bool) Action {
	if stall {
		g.throttled = true
		return Throttle
	}
	if g.throttled && g.ema >= g.cfg.ReleaseBelow {
		return Throttle
	}
	g.throttled = false
	switch {
	case g.ema > g.cfg.ThrottleAbove:
		g.throttled = true
		return Throttle
	case g.ema >= g.cfg.ScaleUpBelow:
		return Hold
	default:
		return ScaleUp
	}
}

// Decision is the current admission answer.
func (g *Governor) Decision() Action {
	g.mu.Lock()
	defer g.mu.Unlock()
	return g.last.Action
}

// Status is the last answer with its numbers.
func (g *Governor) Status() Status {
	g.mu.Lock()
	defer g.mu.Unlock()
	return g.last
}

// Run measures every cfg.Interval (each reading a MinWindow delta) and
// observes it, calling out (may be nil) with each status, until ctx ends.
// A failed reading leaves the last status in place and is returned.
func (g *Governor) Run(ctx context.Context, c *Collector, out func(Status)) error {
	for {
		r, err := c.Measure(ctx, MinWindow)
		if err != nil {
			return err
		}
		s := g.Observe(r)
		if out != nil {
			out(s)
		}
		if err := c.Sleep(ctx, g.cfg.Interval-MinWindow); err != nil {
			return err
		}
	}
}
