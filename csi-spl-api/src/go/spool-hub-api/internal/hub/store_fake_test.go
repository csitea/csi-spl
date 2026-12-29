package hub_test

import (
	"context"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// fakeMemory is the one memory store with replaceable methods: a test sets the
// field of the method it replaces, and a nil field is the store's own method.
// Add a field here, not a new type that embeds *store.Memory: Go compiles a
// forwarding method per store method for each such type (SPL-9921: about
// 0.08 GB per type). Only for a method *store.Memory has: another one would
// give every user of this type an optional interface the store lacks.
type fakeMemory struct {
	*store.Memory
	addWorkspaceEvent func(ctx context.Context, tenant string, e store.LogEvent, now time.Time) (store.LogEvent, error)
	copyRealmReceipts func(ctx context.Context, tenant, person, reason string, now time.Time) (int, error)
	fleetLaneIssues   func(ctx context.Context, tenant string, topics []string, numbers []int) (map[string][]int, map[int]store.FleetLaneIssue, error)
	insertPerfSamples func(ctx context.Context, tenant string, b []store.PerfSample) error
	setRoster         func(ctx context.Context, tenant, box string, agents []string, now time.Time) error
	viewBoxes         func(ctx context.Context, tenant string) ([]store.ViewBox, error)
}

func (f *fakeMemory) AddWorkspaceEvent(ctx context.Context, tenant string, e store.LogEvent, now time.Time) (store.LogEvent, error) {
	if f.addWorkspaceEvent != nil {
		return f.addWorkspaceEvent(ctx, tenant, e, now)
	}
	return f.Memory.AddWorkspaceEvent(ctx, tenant, e, now)
}

func (f *fakeMemory) CopyRealmReceipts(ctx context.Context, tenant, person, reason string, now time.Time) (int, error) {
	if f.copyRealmReceipts != nil {
		return f.copyRealmReceipts(ctx, tenant, person, reason, now)
	}
	return f.Memory.CopyRealmReceipts(ctx, tenant, person, reason, now)
}

func (f *fakeMemory) FleetLaneIssues(ctx context.Context, tenant string, topics []string, numbers []int) (map[string][]int, map[int]store.FleetLaneIssue, error) {
	if f.fleetLaneIssues != nil {
		return f.fleetLaneIssues(ctx, tenant, topics, numbers)
	}
	return f.Memory.FleetLaneIssues(ctx, tenant, topics, numbers)
}

func (f *fakeMemory) InsertPerfSamples(ctx context.Context, tenant string, b []store.PerfSample) error {
	if f.insertPerfSamples != nil {
		return f.insertPerfSamples(ctx, tenant, b)
	}
	return f.Memory.InsertPerfSamples(ctx, tenant, b)
}

func (f *fakeMemory) SetRoster(ctx context.Context, tenant, box string, agents []string, now time.Time) error {
	if f.setRoster != nil {
		return f.setRoster(ctx, tenant, box, agents, now)
	}
	return f.Memory.SetRoster(ctx, tenant, box, agents, now)
}

func (f *fakeMemory) ViewBoxes(ctx context.Context, tenant string) ([]store.ViewBox, error) {
	if f.viewBoxes != nil {
		return f.viewBoxes(ctx, tenant)
	}
	return f.Memory.ViewBoxes(ctx, tenant)
}
