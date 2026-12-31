package store

import (
	"cmp"
	"context"
	"errors"
	"fmt"
	"log/slog"
	"slices"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
)

// The measure of the cluster share (spec 199 2.3 and 2.6, row B1b part 2a,
// SPL-7152): what each workspace uses of the shared boxes now, and which
// workspaces wait. The stores read it in cluster_share_gate_postgres.go and
// _memory.go, inside SetRoster and only with a shareGateConf.

const (
	shareFleet       = "main"         // the fleet whose lanes run on the pool
	shareEstimateAge = 24 * time.Hour // the samples the lane estimate is the median of
	shareEstimateGap = 2 * time.Hour  // of each box, the newest tick in each part this long
)

// ErrClusterShareExceeded refuses a roster replace that adds an agent of a
// workspace the admission rule holds (spec 199 2.5, 3.2). Nothing was written.
// Read it with errors.As and a *ErrClusterShareExceeded; the hub seats the rest
// of the roster (hub admitUnderCaps). Only judge (cluster_share_judge.go) makes
// it, for clusterShareGate in SetRoster.
type ErrClusterShareExceeded struct {
	Workspace      string
	Reason         string // at_max or min_owed (ClusterShareVerdict)
	MinPct, MaxPct int
	UsedPct        float64
	Window         string // the window in force as text, "" outside every window
}

// Error names the workspace, the reason and the numbers.
func (e *ErrClusterShareExceeded) Error() string {
	return fmt.Sprintf("refused: workspace %s is over its cluster share (%s): used %.1f%%, min %d%%, max %d%%, window %q",
		e.Workspace, e.Reason, e.UsedPct, e.MinPct, e.MaxPct, e.Window)
}

// shareEstimateParts cuts the shareEstimateAge up to now, both ends in it, at
// the even hours UTC into parts [lo, hi). The lane estimate reads one tick per
// box and part: a whole day of 10 boxes is 115,000 rows, too slow under the
// lock of SetRoster. The ticks of a past part stay the same from call to call.
func shareEstimateParts(now time.Time) (lo, hi []time.Time) {
	end := now.Add(time.Microsecond)
	for at := now.Add(-shareEstimateAge); at.Before(end); {
		next := at.Truncate(shareEstimateGap).Add(shareEstimateGap)
		if next.After(end) {
			next = end
		}
		lo, hi = append(lo, at), append(hi, next)
		at = next
	}
	return lo, hi
}

// ClusterShareKnobs is what the measure needs of cnf env.cluster_share.
type ClusterShareKnobs struct {
	SampleMaxAge, WaitingMaxAge time.Duration
	LaneCPUCores, LaneRAMMB     float64 // the lane estimate before any data exists
}

// shareGateConf switches clusterShareGate on in a store: with nil SetRoster
// sends no query of the gate and takes no lock.
type shareGateConf struct {
	op    string // the operator workspace
	knobs ClusterShareKnobs
}

// ClusterShareEnforcer is implemented by Memory and Postgres.
type ClusterShareEnforcer interface {
	// EnforceClusterShare switches the gate on (cnf cluster_share.enabled). Call
	// it before the store serves: SetRoster reads the field with no lock.
	EnforceClusterShare(operator string, k ClusterShareKnobs)
}

var (
	_ ClusterShareEnforcer = (*Memory)(nil)
	_ ClusterShareEnforcer = (*Postgres)(nil)
)

// EnforceClusterShare implements ClusterShareEnforcer.
func (s *Memory) EnforceClusterShare(op string, k ClusterShareKnobs) {
	s.shareGate = &shareGateConf{op, k}
}

// EnforceClusterShare implements ClusterShareEnforcer.
func (s *Postgres) EnforceClusterShare(op string, k ClusterShareKnobs) {
	s.shareGate = &shareGateConf{op, k}
}

// shareGateFailed: err is no answer of the gate but a read that failed, which
// never refuses anybody (spec 199 3.2). A hold is an answer, and an ended ctx
// ends the call.
func shareGateFailed(ctx context.Context, err error) bool {
	var over *ErrClusterShareExceeded
	return err != nil && ctx.Err() == nil && !errors.As(err, &over)
}

// logShareGateFailed is the one line of a failed gate.
func logShareGateFailed(tenant, box string, err error) {
	slog.Warn("cluster.share.gate", "note", "not read, agents admitted", "tenant", tenant, "box", box, "err", err)
}

// logShareNote logs judge's note, one line, "" for none.
func logShareNote(note string) {
	if note != "" {
		slog.Warn("cluster.share.gate", "note", note)
	}
}

// ClusterShareUse is one workspace's, or one unit's, part of the cluster in %.
// Estimated: a box in it sent no fresh lane usage (2.3, rollout fallback).
type ClusterShareUse struct {
	CPUPct, RAMPct, PendingPct float64
	Estimated                  bool
}

// UsedPct is Used of 2.3: the resource pressed hardest, plus Pending.
func (u ClusterShareUse) UsedPct() float64 { return max(u.CPUPct, u.RAMPct) + u.PendingPct }

func (u ClusterShareUse) plus(d ClusterShareUse) ClusterShareUse {
	return ClusterShareUse{u.CPUPct + d.CPUPct, u.RAMPct + d.RAMPct, u.PendingPct + d.PendingPct, u.Estimated || d.Estimated}
}

// ClusterShareMeasure is the answer. Pool false: no shared box, no capacity,
// or no rdb 0450 yet; nothing was measured and the caller admits everyone.
type ClusterShareMeasure struct {
	Pool       bool
	Board      ClusterShareBoard
	Workspaces map[string]ClusterShareUse
	Units      map[string]ClusterShareUse // by Board.Unit: G is one
	Waiting    []ClusterShareWaiting      // judge adds the one being seated
	LanePct    float64                    // the estimate of one new lane, in %
	Silent     map[string][]string        // by unit: its boxes with no fresh lane usage, why its use is Estimated
	Boxes      map[string]bool            // the pool
	schedules  []ClusterShareSchedule     // for the text of the window in force
}

// Load is what Board.Verdict takes. It is by unit, so G's Used is the larger
// of its summed CPU and its summed RAM, not the sum of its members' larger ones.
func (m ClusterShareMeasure) Load() ClusterShareLoad {
	l := ClusterShareLoad{UsedPct: map[string]float64{}, Waiting: m.Waiting}
	for unit, u := range m.Units {
		l.UsedPct[unit] = u.UsedPct()
	}
	return l
}

// shareBox is a pool box's newest fresh box_stats sample.
type shareBox struct {
	Box                            string
	CPUs, BusyCores, MemKB, UsedKB float64
}

// shareLane is an open fleet lane or a live roster seat. A lane row holds no
// start: Since is its last write, so only an agent its box's tick does not
// know can be a new one. A seat's Since is when it was seated.
type shareLane struct {
	Box, AgentID, Tenant string // Tenant "" = the operator's own work
	Since                time.Time
	Paused               bool
}

// clusterShareReads is what a store reads for the measure.
type clusterShareReads struct {
	boxes []shareBox
	// usage is each box's latest fresh tick. A newer box_stats row without
	// samples does not end it: a Refresh of the page writes one (box_refresh.go).
	usage           []BoxLaneUsage
	lanes           []shareLane // the fleet lanes, then the seats
	estCores, estKB float64     // the lane estimate
	schedules       []ClusterShareSchedule
	waiting         []ClusterShareWaiting
}

func (k ClusterShareKnobs) reads() clusterShareReads {
	return clusterShareReads{estCores: k.LaneCPUCores, estKB: k.LaneRAMMB * 1024}
}

// addBox adds a box by its sample; one too old for cpu_pct is as busy as its load.
func (r *clusterShareReads) addBox(b BoxStat) {
	busy := min(b.Load1, float64(b.CPUs))
	if b.CPUPct != nil {
		busy = *b.CPUPct / 100 * float64(b.CPUs)
	}
	r.boxes = append(r.boxes, shareBox{b.Box, float64(b.CPUs), busy, float64(b.MemTotalKB),
		float64(max(0, b.MemTotalKB-b.MemAvailKB) + b.SwapUsedKB)})
}

// addLane adds an open lane. A closed one is left out, and so is a row that is
// no lane: a box's own load row is written every tick and would stay pending.
func (r *clusterShareReads) addLane(l FleetLane) {
	if LaneOpen(l.State) && !LaneIsNotLane(l) {
		r.lanes = append(r.lanes, shareLane{l.AgentBox, l.AgentID, l.WorkTenant, l.UpdatedAt, l.State == LanePaused})
	}
}

func (r *clusterShareReads) addSchedules(shares []ClusterShare) {
	for _, c := range shares {
		r.schedules = append(r.schedules, c.ClusterShareSchedule)
	}
}

// measure sums r over the pool, never per box. op is the operator workspace.
func (r clusterShareReads) measure(op string, now time.Time) (ClusterShareMeasure, error) {
	board, err := ClusterSharesAt(r.schedules, now)
	m := ClusterShareMeasure{Board: board, Waiting: r.waiting, schedules: r.schedules, Silent: map[string][]string{},
		Boxes: map[string]bool{}, Workspaces: map[string]ClusterShareUse{}, Units: map[string]ClusterShareUse{}}
	pool, cpus, mem := map[string]shareBox{}, 0.0, 0.0
	for _, b := range r.boxes {
		pool[b.Box], m.Boxes[b.Box] = b, true
		cpus, mem = cpus+b.CPUs, mem+b.MemKB
	}
	if err != nil || cpus <= 0 || mem <= 0 {
		return m, err
	}
	m.Pool = true
	add := func(ws string, d ClusterShareUse) {
		ws = cmp.Or(ws, op)
		m.Workspaces[ws] = m.Workspaces[ws].plus(d)
		m.Units[board.Unit(ws)] = m.Units[board.Unit(ws)].plus(d)
	}
	ticks, sampled := map[string]time.Time{}, map[[2]string]bool{}
	for _, u := range r.usage {
		ticks[u.Box], sampled[[2]string{u.Box, u.AgentID}] = u.At, true
		if _, ok := pool[u.Box]; ok && !agentid.IsRoleSeat(u.AgentID) {
			add(u.WorkTenant, ClusterShareUse{CPUPct: 100 * float64(u.CPUCores) / cpus, RAMPct: 100 * float64(u.RSSKB+u.SwapKB) / mem})
		}
	}
	lanes, onBox := poolLanes(r.lanes, pool)
	m.LanePct = 100 * max(r.estCores/cpus, r.estKB/mem)
	for _, l := range lanes {
		b, tick := pool[l.Box], ticks[l.Box]
		switch {
		case tick.IsZero(): // no fresh usage: an equal part of what the box is busy with
			n := onBox[l.Box]
			add(l.Tenant, ClusterShareUse{CPUPct: 100 * b.BusyCores / n / cpus, RAMPct: 100 * b.UsedKB / n / mem, Estimated: true})
			if u := board.Unit(cmp.Or(l.Tenant, op)); !slices.Contains(m.Silent[u], l.Box) {
				m.Silent[u] = append(m.Silent[u], l.Box)
			}
		case !l.Paused && l.Since.After(tick) && !sampled[[2]string{l.Box, l.AgentID}]:
			add(l.Tenant, ClusterShareUse{PendingPct: m.LanePct})
		}
	}
	for _, boxes := range m.Silent {
		slices.Sort(boxes)
	}
	return m, nil
}

// poolLanes is the lanes on the pool's boxes, each agent once (its fleet lane
// before its seat) and no role seat, and how many each box has.
func poolLanes(all []shareLane, pool map[string]shareBox) ([]shareLane, map[string]float64) {
	var out []shareLane
	seen, n := map[[2]string]bool{}, map[string]float64{}
	for _, l := range all {
		k := [2]string{l.Box, l.AgentID}
		if _, ok := pool[l.Box]; !ok || seen[k] || agentid.IsRoleSeat(l.AgentID) {
			continue
		}
		seen[k] = true
		n[l.Box]++
		out = append(out, l)
	}
	return out, n
}
