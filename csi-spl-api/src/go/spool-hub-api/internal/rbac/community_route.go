package rbac

import "context"

type communityRoute struct{}

// WithCommunityRoute marks ctx as a request on a route the hub's
// communityGate allow-lists (specs/215 4.2). Only there is a
// community_visitor seat a membership.
func WithCommunityRoute(ctx context.Context) context.Context {
	return context.WithValue(ctx, communityRoute{}, true)
}

// CommunityRoute reports the mark.
func CommunityRoute(ctx context.Context) bool { return ctx.Value(communityRoute{}) != nil }
