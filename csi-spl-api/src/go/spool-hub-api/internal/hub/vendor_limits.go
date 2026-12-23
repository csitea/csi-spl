package hub

import (
	"context"
	"net/http"
	"sort"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Token limits and their expiry (SPL-9190, spec 192 row L9; owner HUM-10,
// t1 87d9662d msg 90ee31b5): one read of every agent login of the
// workspace's boxes, per box x kind x OS user, for its biz owners and
// admins (vendor_logins.manage, the AI vendors gate):
//
//	GET /v1/vendor-limits -> 200 {now, rows: [{box, kind, os_user, expires_at,
//	                          weekly_pct, weekly_reset, limited, read_at,
//	                          reported_at, source}]}
//
// A row's source is "box" (the box's own reading on its 5-minute box-stats
// tick, store.BoxVendor in its snapshot: read_at is when the box read it,
// reported_at when the hub took it), or "status" (the AI vendors page's last
// status answer for a (box, kind) the box reports nothing of; no OS user, no
// read time). Rows are sorted by the soonest of expiry and reset, those with
// neither last. A box locked to someone else is left out (the box owner
// lock, as GET /v1/tenant/box-stats). Never a token, a key or an email.
//
// Why not GET /v1/vendor-logins: that one is the sign-in relay's page read,
// refused while the workspace has no relay store (vendor_logins_unavailable)
// and shaped per box and kind for its buttons; this read is a flat list per
// OS user that works on any hub with box snapshots.

func (s *Server) routeVendorLimits(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/vendor-limits", s.handleVendorLimits)
	mux.HandleFunc("OPTIONS /v1/vendor-limits", s.preflight)
}

// Row sources.
const (
	vlimSourceBox    = "box"
	vlimSourceStatus = "status"
)

// vendorLimitRow is one login row of GET /v1/vendor-limits.
type vendorLimitRow struct {
	Box         string `json:"box"`
	Kind        string `json:"kind"`
	OSUser      string `json:"os_user"`
	ExpiresAt   string `json:"expires_at,omitempty"`
	WeeklyPct   *int   `json:"weekly_pct,omitempty"`
	WeeklyReset string `json:"weekly_reset,omitempty"`
	Limited     bool   `json:"limited"`
	ReadAt      string `json:"read_at,omitempty"`
	ReportedAt  string `json:"reported_at,omitempty"`
	Source      string `json:"source"`
	soonest     time.Time
}

type vendorLimitsBody struct {
	Now  string           `json:"now"`
	Rows []vendorLimitRow `json:"rows"`
}

func (s *Server) handleVendorLimits(w http.ResponseWriter, r *http.Request) {
	t, a, _, _, ok := s.membersActor(w, r, rbac.VendorLoginsManage)
	if !ok {
		return
	}
	lv, err := s.lockViewFor(r.Context(), t.ID, a.HumanID)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "the vendor limits were not read")
		return
	}
	rows := s.vendorLimitRows(r.Context(), t.ID)
	kept := make([]vendorLimitRow, 0, len(rows))
	for _, row := range rows {
		if !lv.hides(row.Box) {
			kept = append(kept, row)
		}
	}
	writeJSON(w, http.StatusOK, vendorLimitsBody{Now: s.o.Now().UTC().Format(time.RFC3339), Rows: kept})
}

// vendorLimitRows is every login row of tenant, sorted.
func (s *Server) vendorLimitRows(ctx context.Context, tenant string) []vendorLimitRow {
	rows := []vendorLimitRow{}
	seen := map[[2]string]bool{} // (box, kind) the box itself reported
	for box, snap := range s.boxSnapshotsWithVendors(ctx, tenant, "") {
		for _, v := range snap.Vendors {
			rows = append(rows, boxVendorRow(box, snap.At, v))
			seen[[2]string{box, v.Kind}] = true
		}
	}
	for box, logins := range s.vendorLoginFacts(ctx, tenant, nil) {
		for kind, vl := range logins {
			if vl != nil && !seen[[2]string{box, kind}] {
				rows = append(rows, statusVendorRow(box, kind, vl))
			}
		}
	}
	sort.SliceStable(rows, func(i, j int) bool { return vendorLimitLess(rows[i], rows[j]) })
	return rows
}

// boxVendorRow is a box's own reading; read_at falls back to the row's at.
func boxVendorRow(box string, at time.Time, v store.BoxVendor) vendorLimitRow {
	row := vendorLimitRow{Box: box, Kind: v.Kind, OSUser: v.OSUser, WeeklyPct: v.WeeklyPct, Source: vlimSourceBox,
		Limited: v.Limited || (v.WeeklyPct != nil && *v.WeeklyPct >= 100), ReportedAt: at.UTC().Format(time.RFC3339)}
	row.ReadAt = row.ReportedAt
	if v.ReadAt != nil {
		row.ReadAt = v.ReadAt.UTC().Format(time.RFC3339)
	}
	if v.ExpiresAt != nil {
		row.ExpiresAt = v.ExpiresAt.UTC().Format(time.RFC3339)
	}
	if v.WeeklyReset != nil {
		row.WeeklyReset = v.WeeklyReset.UTC().Format(time.RFC3339)
	}
	row.soonest = soonestOf(v.ExpiresAt, v.WeeklyReset)
	return row
}

// statusVendorRow is the AI vendors page's last status answer (cleaned).
func statusVendorRow(box, kind string, vl *wire.VendorLogin) vendorLimitRow {
	row := vendorLimitRow{Box: box, Kind: kind, ExpiresAt: vl.ExpiresAt, WeeklyPct: vl.WeeklyPct, WeeklyReset: vl.WeeklyReset,
		Limited: vl.SignedIn == "limited" || (vl.WeeklyPct != nil && *vl.WeeklyPct >= 100), Source: vlimSourceStatus}
	var exp, rst *time.Time
	if at, err := time.Parse(time.RFC3339, vl.ExpiresAt); err == nil {
		exp = &at
	}
	if at, err := time.Parse(time.RFC3339, vl.WeeklyReset); err == nil {
		rst = &at
	}
	row.soonest = soonestOf(exp, rst)
	return row
}

// soonestOf is the earlier of two times; zero when both are nil.
func soonestOf(a, b *time.Time) time.Time {
	switch {
	case a == nil && b == nil:
		return time.Time{}
	case a == nil:
		return *b
	case b == nil || a.Before(*b):
		return *a
	}
	return *b
}

// vendorLimitLess: the soonest expiry or reset first, rows with neither
// last; then box, kind and OS user.
func vendorLimitLess(x, y vendorLimitRow) bool {
	if x.soonest.IsZero() != y.soonest.IsZero() {
		return y.soonest.IsZero()
	}
	if !x.soonest.Equal(y.soonest) {
		return x.soonest.Before(y.soonest)
	}
	if x.Box != y.Box {
		return x.Box < y.Box
	}
	if x.Kind != y.Kind {
		return x.Kind < y.Kind
	}
	return x.OSUser < y.OSUser
}
