package hub

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 071 8.4.2, 8.6.1 and 8.7.2 (SPL-6318 row T13): the hub half of a
// box's live snapshot. A box_stats_put or box_sample_put sample may carry
// "snapshot" (the htop detail and the du top 10); the hub stores it with its
// box_stats row in one transaction, under the row's at, and answers it on
// GET /v1/tenant/box-stats (snapshots) and on the Refresh (boxes[].snapshot).
//
// Privacy (8.7.2): the du paths of a shared box (one that more than one
// workspace has) are never stored under a workspace other than the
// operator's (the write-time strip), and a reader sees top_dirs only as the
// operator workspace's admin, or as a tenant.settings holder of another
// workspace on a box that workspace alone has, or that the reader owns
// under a box-owner lock (the read-time gate). Everyone else reads
// details_redacted.

// errNoWorkspaceList: the store lists no workspaces, so no box can be shown
// to be dedicated; the callers then treat every box as shared.
var errNoWorkspaceList = errors.New("this hub's store lists no workspaces")

// boxStatIn is the box_stats_put / box_sample_put lane: one box stat object
// and, from a box_live_v2 box, its snapshot (8.6.1).
type boxStatIn struct {
	store.BoxStat
	Snapshot *store.BoxSnapshot `json:"snapshot,omitempty"`
}

// decodeBoxStatIn reads a sample lane, unknown keys refused.
func decodeBoxStatIn(raw []byte) (store.BoxStat, *store.BoxSnapshot, error) {
	var in boxStatIn
	if err := decodeKnownFields(raw, &in); err != nil {
		return store.BoxStat{}, nil, err
	}
	return in.BoxStat, in.Snapshot, nil
}

// decodeKnownFields reads raw into v, unknown keys refused.
func decodeKnownFields(raw []byte, v any) error {
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	return dec.Decode(v)
}

// checkSnapshot readies a sample's snapshot for the store: at is the row's,
// a top_dirs_at after it (a box clock ahead of the hub's) is clamped to it,
// details_redacted is the hub's to set, never the box's. The clamp bound is
// at to the microsecond, as Postgres keeps the row's at (the snapshot JSON
// keeps nanoseconds). It names the first field the snapshot may not carry
// ("" = fine).
func checkSnapshot(snap *store.BoxSnapshot, at time.Time) string {
	if snap == nil {
		return ""
	}
	snap.At, snap.DetailsRedacted = at, false
	bound := at.Truncate(time.Microsecond)
	if snap.TopDirsAt != nil && snap.TopDirsAt.After(bound) {
		snap.TopDirsAt = &bound
	}
	for i := range snap.Vendors { // a vendor reading is never later than the row
		if v := &snap.Vendors[i]; v.ReadAt != nil && v.ReadAt.After(bound) {
			v.ReadAt = &bound
		}
	}
	return store.CheckBoxSnapshot(*snap)
}

// appendBoxSample stores b and its snapshot in one transaction, after the
// write-time strip: under a workspace other than the operator's, a shared
// box's top_dirs are dropped and the row says details_redacted. A store
// without snapshots keeps the row alone.
func (s *Server) appendBoxSample(ctx context.Context, tenant string, b store.BoxStat, snap *store.BoxSnapshot) error {
	bs, ok := s.o.Store.(store.BoxSnapshots)
	if !ok || snap == nil {
		return s.o.Store.(store.BoxStats).AppendBoxStat(ctx, tenant, b)
	}
	if len(snap.TopDirs) > 0 && s.stripsTopDirs(ctx, tenant, b.Box) {
		snap.TopDirs, snap.DetailsRedacted = nil, true
	}
	if snap.Vendors == nil { // a Refresh or an older box: the last logins stand (SPL-9190)
		snap.Vendors = s.lastBoxVendors(ctx, bs, tenant, b.Box)
	}
	return bs.AppendBoxStatSnapshot(ctx, tenant, b, snap)
}

// stripsTopDirs reports whether box's du paths may not be stored under
// tenant: tenant is not the operator workspace and box is shared. Fails
// closed: a read error strips.
func (s *Server) stripsTopDirs(ctx context.Context, tenant, box string) bool {
	op, err := s.operatorTenant(ctx)
	if err == nil && op != "" && tenant == op {
		return false
	}
	shared, err := s.sharedBoxes(ctx)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("box", box).Msg("box snapshot: shared boxes not read, top_dirs stripped")
		return true
	}
	return shared[box]
}

// sharedBoxes is every box more than one workspace has: a live pin in a
// non-archived workspace, and for the operator workspace its pins and its
// fleet desk boxes (operatorBoxIDs, as the fleet roster counts them).
func (s *Server) sharedBoxes(ctx context.Context) (map[string]bool, error) {
	ws, ok := s.o.Store.(store.OperatorWorkspaces)
	if !ok {
		return nil, errNoWorkspaceList
	}
	op, err := s.operatorTenant(ctx)
	if err != nil {
		return nil, err
	}
	all, err := ws.ListWorkspaces(ctx)
	if err != nil {
		return nil, err
	}
	n := map[string]int{}
	for _, w := range all {
		if w.ID == op || !w.ArchivedAt.IsZero() {
			continue
		}
		boxes, err := s.o.Store.ViewBoxes(ctx, w.ID)
		if err != nil {
			return nil, err
		}
		for _, b := range boxes {
			if !b.Revoked {
				n[b.BoxID]++
			}
		}
	}
	if op != "" {
		own, err := s.operatorBoxIDs(ctx, op)
		if err != nil {
			return nil, err
		}
		for b := range own {
			n[b]++
		}
	}
	out := map[string]bool{}
	for b, c := range n {
		if c > 1 {
			out[b] = true
		}
	}
	return out, nil
}

// boxDetailGate is one reader's read-time gate on top_dirs (8.7.2 layer 3).
type boxDetailGate struct {
	all    bool            // the operator workspace's admin
	some   bool            // tenant.settings in another workspace
	shared map[string]bool // with some: the boxes another workspace has too
	owned  map[string]bool // with some: the boxes whose box-owner lock names the reader
}

// shows reports whether the reader may see box's top_dirs.
func (g boxDetailGate) shows(box string) bool {
	return g.all || (g.some && (g.owned[box] || !g.shared[box]))
}

// keep is snap as the reader may see it: top_dirs and their at, partial and
// counts dropped, details_redacted set, when the gate does not show box.
func (g boxDetailGate) keep(box string, snap store.BoxSnapshot) store.BoxSnapshot {
	if g.shows(box) {
		return snap
	}
	snap.TopDirs, snap.TopDirsAt, snap.TopDirsPartial = nil, nil, false
	snap.TopDirsUnvisited, snap.TopDirsUnreadable, snap.DetailsRedacted = 0, 0, true
	return snap
}

// boxDetailGateFor is a's gate in tenant. A read error closes it: the
// reader then sees no box's top_dirs.
func (s *Server) boxDetailGateFor(ctx context.Context, tenant string, a rbac.Access) boxDetailGate {
	op, err := s.operatorTenant(ctx)
	switch {
	case err != nil:
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Msg("box snapshot gate: operator workspace not read")
		return boxDetailGate{}
	case op != "" && tenant == op:
		return boxDetailGate{all: a.Role == rbac.Admin}
	case !a.Can(rbac.TenantSettings):
		return boxDetailGate{}
	}
	shared, err := s.sharedBoxes(ctx)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Msg("box snapshot gate: shared boxes not read")
		return boxDetailGate{}
	}
	locks, err := s.tenantLocks(ctx, tenant)
	if err != nil {
		return boxDetailGate{}
	}
	g := boxDetailGate{some: true, shared: shared, owned: map[string]bool{}}
	for b, l := range locks {
		if l.IsOwner(a.HumanID) {
			g.owned[b] = true
		}
	}
	return g
}

// boxSnapshots is the tenant's newest snapshot per box ("" = every box);
// nil on a store without snapshots or a read error (logged). The vendor
// logins are left out: they are read on GET /v1/vendor-limits alone, under
// its own gate (vendor_limits.go).
func (s *Server) boxSnapshots(ctx context.Context, tenant, box string) map[string]store.BoxSnapshot {
	out := s.boxSnapshotsWithVendors(ctx, tenant, box)
	for b, snap := range out {
		snap.Vendors = nil
		out[b] = snap
	}
	return out
}

// boxSnapshotsWithVendors is boxSnapshots with the vendor logins kept.
func (s *Server) boxSnapshotsWithVendors(ctx context.Context, tenant, box string) map[string]store.BoxSnapshot {
	bs, ok := s.o.Store.(store.BoxSnapshots)
	if !ok {
		return nil
	}
	out, err := bs.ListBoxSnapshots(ctx, tenant, box)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Msg("box snapshots list")
		return nil
	}
	return out
}

// lastBoxVendors is box's stored vendor logins, nil when none or unread.
func (s *Server) lastBoxVendors(ctx context.Context, bs store.BoxSnapshots, tenant, box string) []store.BoxVendor {
	old, err := bs.ListBoxSnapshots(ctx, tenant, box)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("box", box).Msg("box vendors: the last snapshot was not read")
		return nil
	}
	return old[box].Vendors
}

// boxIsRecent is the Refresh's "recent" (8.7.1, v2): the box's newest row
// is younger than minAge and, when the box sends snapshots, so is its du
// (top_dirs_at); a box with a snapshot and no du is asked. A box that never
// sent a snapshot (v1) is judged on its row alone.
func boxIsRecent(row *store.BoxStat, snap *store.BoxSnapshot, now time.Time, minAge time.Duration) bool {
	if row == nil || now.Sub(row.At) >= minAge {
		return false
	}
	if snap == nil {
		return true
	}
	return snap.TopDirsAt != nil && now.Sub(*snap.TopDirsAt) < minAge
}
