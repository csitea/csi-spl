package hub

import (
	"context"
	"errors"
	"net/http"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The public community's closed-by-default gate (specs/215 4.2). A
// community_visitor sits in t1 and must not learn what t1 holds, so every
// route answers it one 404 unless communityAllowedRoutes names the route.

// communityAllowedRoutes is every mux pattern a community_visitor may reach
// (specs/215 4.3), spelled as registered. A route goes on it only with the
// filter that keeps t1's data out of its answer. GET session and PUT
// preferences are off it: both name features a visitor must not know of.
var communityAllowedRoutes = map[string]bool{
	"GET /{$}":                             true,
	"GET /healthz":                         true,
	"GET /v1/health":                       true,
	"GET /version":                         true,
	"GET /api/v1/auth/providers":           true,
	"GET /api/v1/auth/{provider}/start":    true,
	"GET /api/v1/auth/{provider}/callback": true,
	"POST /api/v1/auth/logout":             true,
	"GET /api/v1/auth/profile":             true, // own names and phone only
	"GET /api/v1/auth/avatar":              true, // own picture only
	"PUT /api/v1/auth/avatar":              true,
	"DELETE /api/v1/auth/avatar":           true,
}

// communityMissTTL is how long "no seat in the community workspace" is kept
// per person: the store caches found seats only (store/hotcache.go, 5 s).
const communityMissTTL = 5 * time.Second

// communityGate wraps mux: it runs before every handler, so a new route is
// closed to a visitor until someone lists it. An empty pattern (no such
// path, or a wrong method on a real one) is not listed either. A caller whose
// role cannot be read gets 503 on an unlisted route, never a pass.
func (s *Server) communityGate(mux *http.ServeMux) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, pattern := mux.Handler(r); communityAllowedRoutes[pattern] {
			r.Pattern = pattern // the mux sets it on the copy; the logs read r
			mux.ServeHTTP(w, r.WithContext(rbac.WithCommunityRoute(r.Context())))
			return
		}
		visitor, err := s.communityVisitor(r)
		switch {
		case err != nil:
			s.allowOrigin(w, r)
			writeErrCause(w, http.StatusServiceUnavailable, "unavailable", "membership", err)
		case visitor:
			s.allowOrigin(w, r) // or the web page reads a network error, not the 404
			w.Header().Set("Cache-Control", "no-store")
			writeErr(w, http.StatusNotFound, "not_found", "not found") // the one refusal, section 0
		default:
			mux.ServeHTTP(w, r)
		}
	})
}

// communityVisitor reports whether r's session belongs to a community_visitor
// of the community workspace, whatever workspace the request names. No
// session (a box, an embed visitor, a signed-out browser) reads nothing. The
// memo lets the read use the store's door cache, so it is shared with the
// route's own membership read.
func (s *Server) communityVisitor(r *http.Request) (bool, error) {
	ws := s.o.CommunityWorkspace
	if ws == "" || s.o.Authorizer == nil {
		return false, nil
	}
	hum := s.sessionHuman(r, ws)
	if hum == "" {
		return false, nil
	}
	if until, ok := s.communityMiss.Load(hum); ok && s.o.Now().Before(until.(time.Time)) {
		return false, nil
	}
	a, err := s.o.Authorizer.Access(store.WithMemo(r.Context()), hum, ws)
	if errors.Is(err, rbac.ErrNotMember) {
		s.communityMiss.Store(hum, s.o.Now().Add(communityMissTTL))
		return false, nil
	}
	return err == nil && a.Role == rbac.CommunityVisitor, err
}

// sessionHuman is the person of r's session, member of anything or not.
func (s *Server) sessionHuman(r *http.Request, tenant string) string {
	if s.o.SessionID != nil { // test seam
		hum, _ := s.o.SessionID(r, tenant)
		return hum
	}
	if s.o.Auth == nil {
		return ""
	}
	sess, _ := s.o.Auth.SessionFromRequest(r)
	return sess.HumanID
}

// communityFenced reports whether a is a community_visitor seat that counts
// as no membership: outside the community workspace, while the community is
// off, or on a route the gate did not list. The last is the second wall, with
// store.AuthHooks.Member: the gate may hold "no seat" or an older role for
// 5 s after a seat was granted on another hub instance.
func (s *Server) communityFenced(ctx context.Context, a rbac.Access, tenant string) bool {
	return a.Role == rbac.CommunityVisitor &&
		(!s.o.CommunityEnabled || tenant != s.o.CommunityWorkspace || !rbac.CommunityRoute(ctx))
}
