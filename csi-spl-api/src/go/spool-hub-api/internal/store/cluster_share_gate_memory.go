package store

import (
	"context"
	"time"
)

// clusterShareMeasureLocked is Postgres.clusterShareMeasure; s.mu is held.
func (s *Memory) clusterShareMeasureLocked(ctx context.Context, op string, k ClusterShareKnobs, now time.Time) (ClusterShareMeasure, error) {
	now = now.UTC().Truncate(time.Microsecond)
	since, r := now.Add(-k.SampleMaxAge), clusterShareReads{}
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
