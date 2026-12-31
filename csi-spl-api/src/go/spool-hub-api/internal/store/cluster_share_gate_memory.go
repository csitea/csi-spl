package store

import (
	"cmp"
	"context"
	"slices"
	"sync"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
)

// memShareWaiting is cluster_share_waiting (rdb 0450), a map beside the Memory
// struct. Nothing in the store writes the set yet, on either driver.
var memShareWaiting = struct {
	sync.Mutex
	m map[*Memory][]memWaiting
}{m: map[*Memory][]memWaiting{}}

type memWaiting struct {
	ClusterShareWaiting
	publishedAt time.Time
}

// clusterShareGateLocked is Postgres.clusterShareGate; s.mu is held, its lock too.
func (s *Memory) clusterShareGateLocked(ctx context.Context, tenant, box string, agents []string, now time.Time) error {
	key := [2]string{tenant, box}
	if s.shareGate == nil || len(newShareAgents(s.roster[key], agents)) == 0 {
		return nil
	}
	m, err := s.clusterShareMeasureLocked(ctx, s.shareGate.op, s.shareGate.knobs, now)
	if shareGateFailed(ctx, err) {
		logShareGateFailed(tenant, box, err)
		return nil
	} else if err != nil {
		return err
	}
	p := s.pins[key]
	note, err := m.judge(tenant, box, p != nil && !p.revoked && p.mode == BoxModeDedicated, s.roster[key], agents)
	logShareNote(note)
	return err
}

// clusterShareMeasureLocked is Postgres.clusterShareMeasure; s.mu is held.
func (s *Memory) clusterShareMeasureLocked(ctx context.Context, op string, k ClusterShareKnobs, now time.Time) (ClusterShareMeasure, error) {
	now = now.UTC().Truncate(time.Microsecond)
	since, r := now.Add(-k.SampleMaxAge), k.reads()
	pool, err := s.sharePoolLocked(ctx, op, since, now)
	if err != nil {
		return ClusterShareMeasure{}, err
	}
	for _, b := range pool {
		r.addBox(b)
	}
	if r.usage, err = s.LatestBoxLaneUsage(ctx, since, now); err != nil {
		return ClusterShareMeasure{}, err
	}
	for key, l := range s.lanes {
		if key[0] == op && key[1] == shareFleet {
			r.addLane(l)
		}
	}
	r.lanes = append(r.lanes, s.shareSeatsLocked(op, now)...)
	s.shareEstimate(&r, pool, now)
	r.addSchedules(s.listSharesLocked())
	memShareWaiting.Lock()
	defer memShareWaiting.Unlock()
	for _, w := range memShareWaiting.m[s] {
		if !w.publishedAt.Before(now.Add(-k.WaitingMaxAge)) {
			r.waiting = append(r.waiting, w.ClusterShareWaiting)
		}
	}
	return r.measure(op, now)
}

// sharePoolLocked is sharePoolSQL: each pool box's newest sample.
func (s *Memory) sharePoolLocked(ctx context.Context, op string, since, now time.Time) (map[string]BoxStat, error) {
	listed, err := s.ListFleetDeskBoxes(ctx)
	if err != nil {
		return nil, err
	}
	in, shared, dedicated := map[string]bool{}, map[string]bool{}, map[string]bool{}
	for _, b := range listed {
		in[b.BoxID], shared[b.BoxID] = true, true
	}
	for key, p := range s.pins {
		if !p.revoked {
			in[key[1]] = in[key[1]] || key[0] == op
			dedicated[key[1]] = dedicated[key[1]] || p.mode == BoxModeDedicated && (key[0] == op || !shared[key[1]])
		}
	}
	stats, err := s.ListBoxStats(ctx, op, "", since)
	pool := map[string]BoxStat{}
	for _, b := range stats { // oldest first
		if in[b.Box] && !dedicated[b.Box] && !b.At.Truncate(time.Microsecond).After(now) {
			pool[b.Box] = b
		}
	}
	return pool, err
}

// shareSeatsLocked is shareSeatsSQL.
func (s *Memory) shareSeatsLocked(op string, now time.Time) []shareLane {
	var out []shareLane
	for key, agents := range s.roster {
		p, t := s.pins[key], s.tenants[key[0]]
		if p == nil || p.revoked || p.mode == BoxModeDedicated || !t.ArchivedAt.IsZero() || !boxLive(s.boxes[key], now) {
			continue
		}
		for _, a := range agents {
			out = append(out, shareLane{Box: key[1], AgentID: a, Tenant: key[0], Since: s.seats[[3]string{key[0], key[1], a}]})
		}
	}
	slices.SortFunc(out, func(a, b shareLane) int {
		if (a.Tenant == op) != (b.Tenant == op) {
			return map[bool]int{true: 1, false: -1}[a.Tenant == op]
		}
		return cmp.Compare(a.Tenant, b.Tenant)
	})
	return out
}

// shareEstimate is shareEstimateSQL: it sets r's estimate when there is data.
func (s *Memory) shareEstimate(r *clusterShareReads, pool map[string]BoxStat, now time.Time) {
	var cores, kb []float64
	memLaneUsage.Lock()
	defer memLaneUsage.Unlock()
	los, his := shareEstimateParts(now)
	for i, lo := range los {
		newest, ticks := map[string]time.Time{}, map[string][]BoxLaneUsage{}
		for _, l := range memLaneUsage.m[s] {
			if _, ok := pool[l.Box]; !ok || l.At.Before(lo) || !l.At.Before(his[i]) || l.At.Before(newest[l.Box]) || agentid.IsRoleSeat(l.AgentID) {
				continue
			}
			if l.At.After(newest[l.Box]) {
				newest[l.Box], ticks[l.Box] = l.At, nil
			}
			ticks[l.Box] = append(ticks[l.Box], l)
		}
		for _, tick := range ticks {
			for _, l := range tick {
				cores, kb = append(cores, float64(l.CPUCores)), append(kb, float64(l.RSSKB+l.SwapKB))
			}
		}
	}
	if n := len(cores); n > 0 {
		slices.Sort(cores)
		slices.Sort(kb)
		r.estCores, r.estKB = (cores[(n-1)/2]+cores[n/2])/2, (kb[(n-1)/2]+kb[n/2])/2
	}
}
