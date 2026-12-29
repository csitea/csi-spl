package hub_test

import (
	"context"
	"crypto/ed25519"
	"errors"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/http/httptest"
	"net/url"
	"os"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/auth/fakeidp"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// specs/215 4.2: the closed-by-default gate, on memory and Postgres.

const oneRefusal = `404 {"error":"not_found","detail":"not found"}` + "\n"

// countedRoles counts the role reads in the community workspace and fails
// them all while broken.
type countedRoles struct {
	*rbac.Authorizer
	ws     string
	reads  atomic.Int64
	broken atomic.Bool
}

func (c *countedRoles) Access(ctx context.Context, hum, tenant string) (rbac.Access, error) {
	if c.broken.Load() {
		return rbac.Access{}, errors.New("no database")
	}
	if tenant == c.ws {
		c.reads.Add(1)
	}
	return c.Authorizer.Access(ctx, hum, tenant)
}

// communityOn makes a fresh workspace the open community one.
func communityOn(o *hub.Options, c *countedRoles) {
	c.ws = "t" + strings.ReplaceAll(uuidV4(), "-", "")[:8]
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := o.Store.CreateTenant(context.Background(), store.Tenant{ID: c.ws, RootPubKey: pub}); err != nil {
		panic(err)
	}
	c.Authorizer = &rbac.Authorizer{Src: store.RBACSource{H: o.Store.(store.Humans)}}
	o.Authorizer, o.CommunityWorkspace, o.CommunityEnabled = c, c.ws, true
}

// answer is "<status> <body>" of one request; as is the member header, or a
// whole "Name: value" header, or "".
func answer(t *testing.T, e *env, tid, route, as string) string {
	t.Helper()
	method, path, _ := strings.Cut(route, " ")
	req, _ := http.NewRequest(method, e.url(tid)+path, nil)
	if k, v, ok := strings.Cut(as, ": "); ok {
		req.Header.Set(k, v)
	} else if as != "" {
		req.Header.Set(memberHeader, as)
	}
	resp, err := (&http.Client{Transport: e.client.Transport, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}).Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return resp.Status[:4] + string(b)
}

// A route nobody listed is refused, and so is every other unlisted request,
// byte for byte alike. RED CONTROL: the bare mux serves the planted route.
func TestCommunityGateClosedByDefault(t *testing.T) {
	c := &countedRoles{}
	e, _ := demoEnv(t, func(o *hub.Options) { communityOn(o, c) })
	other, _ := e.tenant()
	visitor, dev := seat(t, e, c.ws, rbac.CommunityVisitor), seat(t, e, c.ws, rbac.Developer)
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/planted", func(w http.ResponseWriter, _ *http.Request) { io.WriteString(w, "t1 data") }) //nolint:errcheck
	for _, x := range []struct {
		h    http.Handler
		as   string
		want int
	}{{e.srv.CommunityGate(mux), visitor, 404}, {e.srv.CommunityGate(mux), dev, 200}, {mux, visitor, 200}} {
		r, w := httptest.NewRequest("GET", "/v1/planted", nil), httptest.NewRecorder()
		r.Header.Set(memberHeader, x.as)
		if x.h.ServeHTTP(w, r); w.Code != x.want {
			t.Errorf("planted route as %s: %d, want %d", x.as, w.Code, x.want)
		}
	}
	for _, tid := range []string{c.ws, other} {
		for _, route := range []string{"GET /v1/nosuch", "GET /v1/view/me", "GET /v1/view/channels", "GET /v1/docs/tree.json",
			"POST /version", "DELETE /v1/view/channels", "OPTIONS /v1/files", "GET /v1/wui/ws", "GET /v1/ws", "GET /v1//view/me"} {
			if got := answer(t, e, tid, route, visitor); got != oneRefusal {
				t.Errorf("%s on %s: %q, want the one 404", route, tid, got)
			}
		}
	}
	for route := range hub.CommunityAllowed { // a listed pattern no route has answers the refusal
		if got := answer(t, e, c.ws, strings.NewReplacer("{$}", "", "{provider}", "nosuch").Replace(route), visitor); got == oneRefusal {
			t.Errorf("allow-list entry %q names no route", route)
		}
	}
}

// Everybody else gets the answer of a hub without the gate, and a role read
// that fails is 503 on an unlisted route for a session, a pass for nobody.
func TestCommunityGateOthersUnchanged(t *testing.T) {
	c := &countedRoles{}
	e, _ := demoEnv(t, func(o *hub.Options) { communityOn(o, c) })
	bare, _ := demoEnv(t, func(o *hub.Options) { o.Store = e.st })
	for _, as := range []string{seat(t, e, c.ws, rbac.Developer), seat(t, e, c.ws, rbac.Admin), "", "Authorization: Bearer box", "HUM-nobody"} {
		for _, route := range []string{"GET /v1/view/me", "GET /v1/view/channels", "GET /v1/members", "GET /v1/files/x", "POST /v1/files",
			"POST /version", "GET /v1/nosuch", "OPTIONS /v1/files", "GET /version"} {
			if got, want := answer(t, e, c.ws, route, as), answer(t, bare, c.ws, route, as); got != want {
				t.Errorf("%s as %q: %q, without the gate %q", route, as, got, want)
			}
		}
	}
	visitor := seat(t, e, c.ws, rbac.CommunityVisitor)
	c.broken.Store(true)
	for as, want := range map[string]string{visitor: "503 ", "": "404 "} {
		if got := answer(t, e, c.ws, "GET /v1/nosuch", as); !strings.HasPrefix(got, want) {
			t.Errorf("role read down, as %q: %q, want %s", as, got, want)
		}
	}
	if got := answer(t, e, c.ws, "GET /healthz", visitor); !strings.HasPrefix(got, "200 ") {
		t.Errorf("role read down, health: %q", got)
	}
}

// Over the real session door: a warm member and a person with no community
// seat cost no database packet, the latter one role read per 5 s; and a seat
// granted behind the gate's back ("no seat" still kept) opens no door.
func TestCommunityGateStaleSeatAndCost(t *testing.T) {
	packets := func() int64 { return 0 } // the memory store has no wire
	if dsn := os.Getenv("SPOOL_TEST_PG_DSN"); dsn != "" {
		u, _ := url.Parse(dsn)
		p := newPGProxy(t, u.Host)
		u.Host = p.ln.Addr().String()
		t.Setenv("SPOOL_TEST_PG_DSN", u.String())
		packets = p.packets.Load
	}
	c, ahead := &countedRoles{}, atomic.Int64{}
	r := newDoorRig(t, func(o *hub.Options) {
		communityOn(o, c)
		o.Now = func() time.Time { return time.Now().Add(time.Duration(ahead.Load())) }
	})
	cost := func(tid string) int64 { // the fewest packets one of 10 requests took
		lo := int64(1 << 62)
		for range 10 {
			before := packets()
			if code, _, body := r.get(t, tid, "/v1/view/me"); code != 200 {
				t.Fatalf("member: %d %s", code, body)
			}
			lo = min(lo, packets()-before)
		}
		return lo
	}
	home, _ := r.e.tenant()
	r.signIn(t, home)
	if lo, n := cost(home), c.reads.Load(); lo != 0 || n != 1 {
		t.Errorf("a person with no community seat: %d packets a request, %d role reads in 10 requests, want 0 and 1", lo, n)
	}
	alice := r.browser.Jar
	r.fake.Set(fakeidp.Person{Subject: "bob-sub", Email: "bob@example.com", EmailVerified: true}, false)
	r.browser.Jar, _ = cookiejar.New(nil)
	r.signIn(t, c.ws)
	if lo := cost(c.ws); lo != 0 {
		t.Errorf("a member of the community workspace: %d packets a request, want 0", lo)
	}
	r.browser.Jar = alice
	h, now := r.e.st.(store.Humans), time.Now()
	h.PutInvite(context.Background(), store.Invite{TenantID: c.ws, Email: "alice@example.com", Role: rbac.CommunityVisitor, InvitedBy: store.AdmittedOperator, ExpiresAt: now.Add(time.Hour)}, now) //nolint:errcheck
	if _, err := h.Admit(context.Background(), store.Identity{Provider: "google", Subject: "alice-sub", Email: "alice@example.com"}, c.ws, store.AdmitPolicy{}, now); err != nil {
		t.Fatal(err)
	}
	for _, path := range []string{"/v1/view/me", "/v1/view/channels", "/v1/files/" + strings.Repeat("a", 64)} {
		if code, _, body := r.get(t, c.ws, path); code != 401 && code != 403 {
			t.Errorf("%s with a stale \"no seat\": %d %s, want a refusal", path, code, body)
		}
	}
	if _, _, body := r.get(t, home, "/api/v1/auth/session"); strings.Contains(body, c.ws) {
		t.Errorf("GET session names the community seat: %s", body)
	}
	ahead.Store(int64(6 * time.Second))
	if code, _, body := r.get(t, home, "/v1/view/me"); code != 404 {
		t.Errorf("after the 5 s: %d %s, want the one 404", code, body)
	}
}
