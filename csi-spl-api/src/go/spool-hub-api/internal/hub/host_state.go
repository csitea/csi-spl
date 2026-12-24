package hub

import (
	"errors"
	"net/http"

	"github.com/csitea/csi-spl/spool-hub-api/internal/auth"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The two states GET /v1/view/host/{tenant} tells. Why a host is not up yet
// (pending, failed, removed) stays with the operator page.
const (
	hostStateReady   = "ready"
	hostStateWaiting = "waiting"
)

// handleViewHost is GET /v1/view/host/{tenant} (SPL-9407): is the web address
// of a workspace the signed-in human belongs to up. The apex page asks before
// it moves the reader there: its CSP names no hidden workspace, so the browser
// itself cannot probe that host. Like locate it is not bound to the page's
// tenant. Any other name (not a member, a fenced demo seat, no such workspace,
// not a name at all) gets one and the same 404, decided before any read about
// that name, so the answer never tells which workspaces exist.
func (s *Server) handleViewHost(w http.ResponseWriter, r *http.Request) {
	s.allowOrigin(w, r)
	w.Header().Set("Cache-Control", "no-store")
	if s.o.Auth == nil {
		writeErr(w, http.StatusUnauthorized, "view_door", "a member session is required")
		return
	}
	_, tenants, err := s.o.Auth.MemberTenants(r)
	switch {
	case errors.Is(err, auth.ErrNoSession), errors.Is(err, auth.ErrNoHuman), errors.Is(err, auth.ErrNoMembership):
		writeErr(w, http.StatusUnauthorized, "view_door", "a member session is required")
		return
	case err != nil:
		writeErr(w, http.StatusServiceUnavailable, "unavailable", "host state")
		return
	}
	id, mine := r.PathValue("tenant"), false
	for _, t := range tenants {
		if t.TenantID == id && !s.demoFenced(rbac.Access{Role: t.Role}, t.TenantID) {
			mine = true
		}
	}
	if !mine {
		writeErr(w, http.StatusNotFound, "not_found", "no workspace with that name among yours")
		return
	}
	h, err := s.o.Store.TenantHost(r.Context(), id)
	if err != nil && !errors.Is(err, store.ErrNotFound) {
		writeErr(w, http.StatusServiceUnavailable, "unavailable", "host state")
		return
	}
	state := hostStateWaiting
	if err == nil && h.Status == store.HostReady {
		state = hostStateReady
	}
	writeJSON(w, http.StatusOK, map[string]string{"tenant": id, "host": state})
}
