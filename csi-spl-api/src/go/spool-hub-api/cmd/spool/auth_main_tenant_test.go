package main

import (
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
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
