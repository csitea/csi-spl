package rbac

import (
	"context"
	"testing"
)

// The mark is absent until the gate sets it (specs/215 4.2).
func TestCommunityRouteMark(t *testing.T) {
	ctx := context.Background()
	if CommunityRoute(ctx) || !CommunityRoute(WithCommunityRoute(ctx)) {
		t.Fatal("the community mark must be absent by default and present once set")
	}
}
