package hub_test

import (
	"context"
	"crypto/ed25519"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// communityOn makes a fresh workspace the open community one.
func communityOn(o *hub.Options) string {
	ws := "t" + strings.ReplaceAll(uuidV4(), "-", "")[:8]
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := o.Store.CreateTenant(context.Background(), store.Tenant{ID: ws, RootPubKey: pub}); err != nil {
		panic(err)
	}
	o.CommunityWorkspace, o.CommunityEnabled = ws, true
	return ws
}

// seatAlice gives the door rig's person a community_visitor seat in ws,
// straight in the store.
func seatAlice(t *testing.T, r *doorRig, ws string) {
	t.Helper()
	h, ctx, now := r.e.st.(store.Humans), context.Background(), time.Now()
	if err := h.PutInvite(ctx, store.Invite{TenantID: ws, Email: "alice@example.com", Role: rbac.CommunityVisitor,
		InvitedBy: store.AdmittedOperator, ExpiresAt: now.Add(time.Hour)}, now); err != nil {
		t.Fatal(err)
	}
	if _, err := h.Admit(ctx, store.Identity{Provider: "google", Subject: "alice-sub", Email: "alice@example.com"}, ws, store.AdmitPolicy{}, now); err != nil {
		t.Fatal(err)
	}
}

// page is a browser GET from a web page on tid's own host, which selects tid
// whatever workspace the session is in (origin_tenant.go).
func (r *doorRig) page(t *testing.T, tid, path string) (int, string) {
	t.Helper()
	code, body, _ := r.originReq(t, "https://"+tid+domain, path)
	return code, body
}

// specs/215 4.2 point 1, on memory and Postgres: off a route listed for it a
// community_visitor seat is no membership, by access() (the first rig, whose
// session is a stub) and by the session door (the second), and GET session
// does not name its workspace. CONTROL: a developer of the same workspace reads.
func TestCommunitySeatIsNoMembership(t *testing.T) {
	var ws string
	e := rbacEnv(t, func(o *hub.Options) { ws = communityOn(o) })
	other, _ := e.tenant()
	for _, tid := range []string{ws, other} {
		visitor, dev := seat(t, e, tid, rbac.CommunityVisitor), seat(t, e, tid, rbac.Developer)
		if code, body := call(t, e, tid, "GET", "/v1/view/me", visitor, nil); code != 403 && code != 404 {
			t.Errorf("community_visitor read %s: %d %v, want a refusal", tid, code, body)
		}
		m := store.AuthHooks{H: e.st.(store.Humans)} // the session door's own wall
		off, err := m.Member(context.Background(), visitor, tid)
		on, err2 := m.Member(rbac.WithCommunityRoute(context.Background()), visitor, tid)
		if off || !on || err != nil || err2 != nil {
			t.Errorf("Member(%s): %v off a listed route, %v on one, %v %v; want false, true", tid, off, on, err, err2)
		}
		if code, _ := call(t, e, tid, "GET", "/v1/view/me", dev, nil); code != 200 {
			t.Errorf("CONTROL: developer read: %d", code)
		}
	}
	r := newDoorRig(t, func(o *hub.Options) {
		ws, o.OriginTenant = communityOn(o), hub.NewOriginTenant("{tenant}"+domain, "")
	})
	home, _ := r.e.tenant()
	r.signIn(t, home)
	if code, body := r.page(t, home, "/v1/view/me"); code != 200 {
		t.Fatalf("CONTROL: a page of her own workspace: %d %s", code, body)
	}
	seatAlice(t, r, ws)
	for _, path := range []string{"/v1/view/me", "/v1/view/channels", "/v1/files/" + strings.Repeat("a", 64)} {
		if code, body := r.page(t, ws, path); code < 401 || code > 404 {
			t.Errorf("%s: %d %s, want a refusal", path, code, body)
		}
	}
	if code, _, body := r.get(t, home, "/api/v1/auth/session"); (code != 200 && code != 404) || strings.Contains(body, ws) {
		t.Errorf("GET session: %d %s, want no %s in it", code, body, ws)
	}
}
