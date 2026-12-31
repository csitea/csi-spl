package store

import (
	"cmp"
	"context"
	"slices"
	"time"
)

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
	return r.measure(op, now)
}

// sharePoolLocked is sharePoolSQL: each pool box's newest sample.
func (s *Memory) sharePoolLocked(ctx context.Context, op string, since, now time.Time) (map[string]BoxStat, error) {
	listed, err := s.ListFleetDeskBoxes(ctx)
	if err != nil {
		return nil, err
	}
	in, dedicated := map[string]bool{}, map[string]bool{}
	for _, b := range listed {
		in[b.BoxID] = true
	}
	for key, p := range s.pins {
		if !p.revoked {
			in[key[1]] = in[key[1]] || key[0] == op
			dedicated[key[1]] = dedicated[key[1]] || p.mode == BoxModeDedicated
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
		if p == nil || p.revoked || !t.ArchivedAt.IsZero() || !boxLive(s.boxes[key], now) {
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
