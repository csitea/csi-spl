package hub

import (
	"context"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// The public community (specs/215 4.2). A community_visitor sits in t1 and
// must not learn what t1 holds.

// communityFenced reports whether a is a community_visitor seat that counts
// as no membership: outside the community workspace, while the community is
// off, or on a route without the community mark (rbac.WithCommunityRoute;
// nothing sets it yet, so today the seat is no membership at all).
// store.AuthHooks.Member holds the same rule for the session door.
func (s *Server) communityFenced(ctx context.Context, a rbac.Access, tenant string) bool {
	return a.Role == rbac.CommunityVisitor &&
		(!s.o.CommunityEnabled || tenant != s.o.CommunityWorkspace || !rbac.CommunityRoute(ctx))
}
