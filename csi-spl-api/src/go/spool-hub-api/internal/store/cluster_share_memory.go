package store

import (
	"context"
	"sort"
	"sync"
	"time"
)

// Memory side of cluster_share.go (spec 199 row B1a, rdb 0450). s.mu is the
// advisory lock: a write's check and its write are one critical section.

// memShares is a map beside the Memory struct (as memCancels): Memory ->
// workspace -> its schedule. The outer map has its own lock, a row is
// guarded by its Memory's s.mu.
var memShares = struct {
	sync.Mutex
	m map[*Memory]map[string]ClusterShare
}{m: map[*Memory]map[string]ClusterShare{}}

// sharesLocked is s's schedules, created on first use; s.mu is held.
func (s *Memory) sharesLocked() map[string]ClusterShare {
	memShares.Lock()
	defer memShares.Unlock()
	if memShares.m[s] == nil {
		memShares.m[s] = map[string]ClusterShare{}
	}
	return memShares.m[s]
}

// listSharesLocked is every schedule of a workspace that still exists, by
// id: a deleted workspace takes its row, as the foreign key's cascade does.
func (s *Memory) listSharesLocked() []ClusterShare {
	var out []ClusterShare
	for id, c := range s.sharesLocked() {
		if _, ok := s.tenants[id]; ok {
			out = append(out, c)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].WorkspaceID < out[j].WorkspaceID })
	return out
}

// ClusterShare implements ClusterShareStore.
func (s *Memory) ClusterShare(_ context.Context, tenant string) (ClusterShare, error) {
	if err := checkTenant(tenant); err != nil {
		return ClusterShare{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, c := range s.listSharesLocked() {
		if c.WorkspaceID == tenant {
			return c, nil
		}
	}
	return ClusterShare{}, ErrNotFound
}

// ClusterShares implements ClusterShareStore.
func (s *Memory) ClusterShares(_ context.Context) ([]ClusterShare, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.listSharesLocked(), nil
}

// SetClusterShare implements ClusterShareStore.
func (s *Memory) SetClusterShare(_ context.Context, next ClusterShareSchedule, by ClusterShareActor, now time.Time) (ClusterShare, error) {
	if err := checkClusterShare(&next); err != nil {
		return ClusterShare{}, err
	}
	now = now.UTC()
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[next.WorkspaceID]; !ok {
		return ClusterShare{}, ErrNotFound
	}
	stored := s.listSharesLocked()
	if err := clusterShareRefusal(stored, next, now); err != nil {
		return ClusterShare{}, err
	}
	out := ClusterShare{ClusterShareSchedule: next, UpdatedAt: now, UpdatedBy: by.Hum}
	s.sharesLocked()[next.WorkspaceID] = out
	s.opAudit = append(s.opAudit, clusterShareAudit(next.WorkspaceID, findClusterShare(stored, next.WorkspaceID), &next, by, now))
	return out, nil
}

// DeleteClusterShare implements ClusterShareStore.
func (s *Memory) DeleteClusterShare(_ context.Context, tenant string, by ClusterShareActor, now time.Time) error {
	if err := checkTenant(tenant); err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	prev := findClusterShare(s.listSharesLocked(), tenant)
	if prev == nil {
		return ErrNotFound
	}
	delete(s.sharesLocked(), tenant)
	s.opAudit = append(s.opAudit, clusterShareAudit(tenant, prev, nil, by, now.UTC()))
	return nil
}
