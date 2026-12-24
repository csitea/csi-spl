package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/auth/fakeidp"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9407: GET /v1/view/host/{tenant} tells a member whether the web address
// of a workspace of theirs is up, and tells everybody else nothing.
func TestViewHostState(t *testing.T) {
	r := newDoorRig(t)
	a, _ := r.e.tenant()
	b, _ := r.e.tenant()
	theirs, _ := r.e.tenant()
	sub := "host-state-" + a
	r.fake.Set(fakeidp.Person{Subject: sub, Email: sub + "@example.com", EmailVerified: true, Name: "FirstName LastName"}, false)
	for _, tn := range []string{a, b} {
		ownedBy(t, r.e, tn, sub)
	}
	ownedBy(t, r.e, theirs, "owner-of-"+theirs)
	set := func(tenant, status string) {
		t.Helper()
		if err := r.e.st.SetTenantHost(context.Background(), tenant, status, "a detail the page never gets", time.Now()); err != nil {
			t.Fatal(err)
		}
	}
	set(theirs, store.HostReady) // a non-member never learns it is up
	ask := func(tenant string) (int, string) {
		t.Helper()
		code, hd, body := r.get(t, a, "/v1/view/host/"+tenant)
		if hd.Get("Access-Control-Allow-Origin") != wuiOrigin || hd.Get("Access-Control-Allow-Credentials") != "true" {
			t.Fatalf("host/%s: credentialed CORS missing: %v", tenant, hd)
		}
		if hd.Get("Cache-Control") != "no-store" {
			t.Fatalf("host/%s: Cache-Control %q", tenant, hd.Get("Cache-Control"))
		}
		return code, body
	}

	// Signed out: the same 401 for a real workspace and an invented one.
	codeB, bodyB := ask(b)
	codeX, bodyX := ask("no-such-workspace")
	if codeB != http.StatusUnauthorized || errToken([]byte(bodyB)) != "view_door" || codeX != codeB || bodyX != bodyB {
		t.Fatalf("signed out: %d %s vs %d %s", codeB, bodyB, codeX, bodyX)
	}
	if landed := r.signIn(t, a); strings.Contains(landed, "auth_error") {
		t.Fatalf("sign-in: %s", landed)
	}

	// A member, while the session is bound to another workspace (the apex).
	for _, c := range []struct{ status, want string }{
		{store.HostPending, "waiting"}, {store.HostFailed, "waiting"}, {store.HostRemoving, "waiting"},
		{store.HostRemoved, "waiting"}, {store.HostReady, "ready"},
	} {
		set(b, c.status)
		code, body := ask(b)
		var got map[string]string
		if err := json.Unmarshal([]byte(body), &got); err != nil {
			t.Fatal(err)
		}
		if code != http.StatusOK || len(got) != 2 || got["tenant"] != b || got["host"] != c.want {
			t.Fatalf("member, %s: %d %s, want host=%s and nothing more", c.status, code, body, c.want)
		}
	}

	// Not a member (and up), unknown, reserved, not a name: one answer.
	codeT, bodyT := ask(theirs)
	if codeT != http.StatusNotFound || errToken([]byte(bodyT)) != "not_found" || strings.Contains(bodyT, theirs) {
		t.Fatalf("non-member: %d %s", codeT, bodyT)
	}
	for _, id := range []string{"no-such-workspace", "api", "Not%20A%20Name"} {
		if code, body := ask(id); code != codeT || body != bodyT {
			t.Fatalf("host/%s: %d %s, want the non-member's %d %s", id, code, body, codeT, bodyT)
		}
	}
}

// A demo seat outside the demo workspace is no membership (specs/077 T015).
func TestViewHostStateFencedDemoSeat(t *testing.T) {
	demo := "tdemo-host-state"
	r := newDoorRig(t, func(o *hub.Options) { o.DemoWorkspace = demo })
	home, _ := r.e.tenant()
	other, _ := r.e.tenant()
	sub := "host-fenced-" + home
	r.fake.Set(fakeidp.Person{Subject: sub, Email: sub + "@example.com", EmailVerified: true, Name: "FirstName LastName"}, false)
	hum := ownedBy(t, r.e, home, sub)
	ownedBy(t, r.e, other, "owner-of-"+other)
	if err := r.e.st.(store.Humans).PutInvite(context.Background(), store.Invite{TenantID: other, Email: sub + "@example.com",
		Role: rbac.DemoUser, InvitedBy: "operator", ExpiresAt: time.Now().Add(time.Hour)}, time.Now()); err != nil {
		t.Fatal(err)
	}
	if got, err := r.e.st.(store.Humans).Admit(context.Background(), store.Identity{Provider: "google", Subject: sub, Email: sub + "@example.com"},
		other, store.AdmitPolicy{}, time.Now()); err != nil || got != hum {
		t.Fatalf("demo seat: %q %v", got, err)
	}
	if err := r.e.st.SetTenantHost(context.Background(), other, store.HostReady, "", time.Now()); err != nil {
		t.Fatal(err)
	}
	if landed := r.signIn(t, home); strings.Contains(landed, "auth_error") {
		t.Fatalf("sign-in: %s", landed)
	}
	if code, _, body := r.get(t, home, "/v1/view/host/"+home); code != http.StatusOK { // CONTROL
		t.Fatalf("own workspace: %d %s", code, body)
	}
	if code, _, body := r.get(t, home, "/v1/view/host/"+other); code != http.StatusNotFound {
		t.Fatalf("a fenced demo seat: %d %s", code, body)
	}
}
