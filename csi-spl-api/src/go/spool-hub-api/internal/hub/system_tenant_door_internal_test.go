package hub

import (
	"context"
	"crypto/ed25519"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-8295 (owner HUM-10 2026-12-17): the system tenant takes its admins
// only. These are the hub's own walls; the store's (store.SystemFenced) has
// its tests in internal/store and the whole door in system_tenant_door_test.go.
//
//	go test ./internal/hub -run 'SystemFenced|SystemTenantAgent' -v

// TestSystemFencedAccess: in system only an admin who is no act-as clone
// stands; a clone of an admin, every other role and a store error reading
// the clone are fenced. CONTROL: another tenant is never fenced here.
func TestSystemFencedAccess(t *testing.T) {
	ctx := context.Background()
	admin := rbac.Access{Role: rbac.Admin, Roles: []string{rbac.Admin}}
	devAdmin := rbac.Access{Role: rbac.Developer, Roles: []string{rbac.Developer, rbac.Admin}}
	dev := rbac.Access{Role: rbac.Developer, Roles: []string{rbac.Developer}}
	cases := []struct {
		name   string
		fake   cloneFakeStore
		tenant string
		a      rbac.Access
		fenced bool
	}{
		{"admin, no clone", cloneFakeStore{err: store.ErrNotFound}, store.SystemTenant, admin, false},
		{"admin in a role set, no clone", cloneFakeStore{err: store.ErrNotFound}, store.SystemTenant, devAdmin, false},
		{"developer", cloneFakeStore{err: store.ErrNotFound}, store.SystemTenant, dev, true},
		{"act-as clone of an admin", cloneFakeStore{clone: store.Clone{CloneHum: "HUM-9"}}, store.SystemTenant, admin, true},
		{"clone read fails: closed", cloneFakeStore{err: context.DeadlineExceeded}, store.SystemTenant, admin, true},
		{"CONTROL: developer of another tenant", cloneFakeStore{err: store.ErrNotFound}, "tfc", dev, false},
		{"CONTROL: clone in another tenant (other gates)", cloneFakeStore{clone: store.Clone{CloneHum: "HUM-9"}}, "tfc", admin, false},
	}
	for _, tc := range cases {
		f := tc.fake
		f.Memory = store.NewMemory()
		s := cloneFakeServer(t, &f)
		if got := s.systemFenced(ctx, tc.a, tc.tenant, "HUM-9"); got != tc.fenced {
			t.Errorf("%s: systemFenced = %v, want %v", tc.name, got, tc.fenced)
		}
	}
}

// TestSystemTenantAgentToken: an agent's upload token naming system is
// refused 403 system_no_agents before the tenant loads. CONTROL: the WUI's
// own token there and an agent token of another tenant pass this rule.
func TestSystemTenantAgentToken(t *testing.T) {
	f := &cloneFakeStore{Memory: store.NewMemory(), err: store.ErrNotFound}
	ctx := context.Background()
	for _, id := range []string{store.SystemTenant, "tfc"} {
		pub, _, _ := ed25519.GenerateKey(nil)
		if err := f.CreateTenant(ctx, store.Tenant{ID: id, RootPubKey: pub}); err != nil {
			t.Fatal(err)
		}
	}
	s, err := New(Options{Store: f, Blob: blob.Dir{Root: t.TempDir()}, TenantHostPattern: "{tenant}.example.test",
		UploadTokenTTL: time.Hour})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(s.Shutdown)
	for _, tc := range []struct {
		tenant, box string
		ok          bool
	}{
		{store.SystemTenant, "box-a", false},
		{store.SystemTenant, WUIBox, true},
		{"tfc", "box-a", true},
	} {
		tok, _ := s.mintToken(tc.tenant, tc.box, "")
		r := httptest.NewRequest(http.MethodGet, "http://api.example.test/v1/files", nil)
		r.Header.Set("Authorization", "Bearer "+tok)
		w := httptest.NewRecorder()
		_, _, ok := s.tokenTenant(w, r)
		if ok != tc.ok {
			t.Errorf("%s token of %s: ok %v (%d %s), want %v", tc.box, tc.tenant, ok, w.Code, w.Body.String(), tc.ok)
		}
		if !tc.ok && (w.Code != http.StatusForbidden || !strings.Contains(w.Body.String(), "system_no_agents")) {
			t.Errorf("%s token of %s: %d %s, want 403 system_no_agents", tc.box, tc.tenant, w.Code, w.Body.String())
		}
	}
}
