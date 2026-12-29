package main

import (
	"context"
	"testing"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9799: sign-in's main workspace is the apex tenant, else the
// standalone stack's SPOOL_HUB_AUTH_MAIN_TENANT, else none.
func TestAuthMainTenant(t *testing.T) {
	for _, c := range []struct{ apex, auth, want string }{
		{"t1", "", "t1"},
		{"t1", "main", "t1"},
		{"", "main", "main"},
		{"", "", ""},
	} {
		if got := authMainTenant(&config.Hub{WUIApexTenant: c.apex, AuthMainTenant: c.auth}); got != c.want {
			t.Errorf("apex %q auth %q: got %q, want %q", c.apex, c.auth, got, c.want)
		}
	}
}

// specs/215 4.2: the community gate guards the main workspace, and the
// community itself is off: no setting opens it yet.
func TestCommunityWorkspaceWired(t *testing.T) {
	hubEnv(t)
	t.Setenv("SPOOL_HUB_WUI_TENANT_HOSTS", "true")
	t.Setenv("SPOOL_HUB_WUI_APEX_TENANT", "t1")
	o, err := hubOptions(context.Background(), loadHub(t), zerolog.Nop(), store.NewMemory(), blob.Dir{Root: t.TempDir()})
	if err != nil || o.CommunityWorkspace != "t1" || o.CommunityEnabled {
		t.Fatalf("workspace %q, enabled %v, %v; want t1, false", o.CommunityWorkspace, o.CommunityEnabled, err)
	}
}
