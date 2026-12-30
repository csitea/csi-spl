package store

import (
	"cmp"
	"context"
	"slices"
	"sync"
	"time"
)

// Memory side of box_lane_usage.go: a map beside the Memory struct (as
// memShares), Memory -> its samples, under its own lock.
var memLaneUsage = struct {
	sync.Mutex
	m map[*Memory][]BoxLaneUsage
}{m: map[*Memory][]BoxLaneUsage{}}

// PutBoxLaneUsage implements BoxLaneUsageStore.
func (s *Memory) PutBoxLaneUsage(_ context.Context, box, writerBox string, at time.Time, lanes []BoxLaneUsage) error {
	rows, err := boxLaneTick(box, writerBox, at, lanes)
	if err != nil {
		return err
	}
	at = at.Truncate(time.Microsecond)
	memLaneUsage.Lock()
	defer memLaneUsage.Unlock()
	memLaneUsage.m[s] = append(slices.DeleteFunc(memLaneUsage.m[s], func(l BoxLaneUsage) bool {
		return l.Box == box && l.At.Equal(at)
	}), rows...)
	return nil
}

// LatestBoxLaneUsage implements BoxLaneUsageStore.
func (s *Memory) LatestBoxLaneUsage(_ context.Context, since, now time.Time) ([]BoxLaneUsage, error) {
	since, now = since.Truncate(time.Microsecond), now.Truncate(time.Microsecond) // as pgx cuts them
	memLaneUsage.Lock()
	defer memLaneUsage.Unlock()
	newest := map[string]time.Time{}
	for _, l := range memLaneUsage.m[s] {
		if !l.At.Before(since) && !l.At.After(now) && l.At.After(newest[l.Box]) {
			newest[l.Box] = l.At
		}
	}
	var out []BoxLaneUsage
	for _, l := range memLaneUsage.m[s] {
		if at, ok := newest[l.Box]; ok && l.At.Equal(at) {
			out = append(out, l)
		}
	}
	slices.SortFunc(out, func(a, b BoxLaneUsage) int {
		return cmp.Or(cmp.Compare(a.Box, b.Box), cmp.Compare(a.AgentID, b.AgentID))
	})
	return out, nil
}

// PruneBoxLaneUsage implements BoxLaneUsageStore.
func (s *Memory) PruneBoxLaneUsage(_ context.Context, before time.Time) (int, error) {
	before = before.Truncate(time.Microsecond) // as pgx cuts it
	memLaneUsage.Lock()
	defer memLaneUsage.Unlock()
	had := len(memLaneUsage.m[s])
	memLaneUsage.m[s] = slices.DeleteFunc(memLaneUsage.m[s], func(l BoxLaneUsage) bool { return l.At.Before(before) })
	return had - len(memLaneUsage.m[s]), nil
}
