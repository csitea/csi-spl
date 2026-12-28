package auth_test

import (
	"context"
	"crypto/ed25519"
	"encoding/json"
	"net/http"
	"net/url"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/auth"
	"github.com/csitea/csi-spl/spool-hub-api/internal/auth/fakeidp"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9799, specs/026 §3: one rule for where a sign-in that names no
// workspace lands, for the password way and the social way alike. The cases
// live in testdata/sign_in_landing.json, which the browser test
// (csi-spl-wui/tests/e2e/login-landing.test.mjs) reads too. Store-backed, on
// memory and, with SPOOL_TEST_PG_DSN, Postgres.

type landingCase struct {
	Name     string   `json:"name"`
	Seats    []string `json:"seats"`
	Left     []string `json:"left"`
	Used     string   `json:"used"`
	Invited  string   `json:"invited"`
	Redirect string   `json:"redirect"`
	Lands    string   `json:"lands"`
	// FirstOwner turns the bootstrap-owner rule on (store.AdmitPolicy, a
	// fresh install); MainTaken seats another person in the main one first.
	FirstOwner bool `json:"first_owner"`
	MainTaken  bool `json:"main_taken"`
}

func landingCases(t *testing.T) []landingCase {
	t.Helper()
	raw, err := os.ReadFile("testdata/sign_in_landing.json")
	if err != nil {
		t.Fatal(err)
	}
	var f struct {
		Cases []landingCase `json:"cases"`
	}
	if err := json.Unmarshal(raw, &f); err != nil || len(f.Cases) == 0 {
		t.Fatalf("sign_in_landing.json: %d cases, %v", len(f.Cases), err)
	}
	return f.Cases
}

// landingWorld is one case's workspaces; id maps a case name to a fresh id
// that keeps the names' order, so a shared Postgres never collides.
type landingWorld struct {
	st  landingStores
	run string
}

func (w landingWorld) id(name string) string {
	if name == "" {
		return ""
	}
	return name + "-" + w.run
}

// name is id backwards, for a readable failure.
func (w landingWorld) name(id string) string { return strings.TrimSuffix(id, "-"+w.run) }

func (w landingWorld) invite(t *testing.T, tenant, email string) {
	t.Helper()
	now := time.Now()
	if err := w.st.hum.PutInvite(context.Background(), store.Invite{TenantID: w.id(tenant), Email: email, Role: rbac.Developer,
		InvitedBy: store.AdmittedOperator, ExpiresAt: now.Add(time.Hour)}, now); err != nil {
		t.Fatal(err)
	}
}

// seed makes every workspace and puts who where the case says.
func (w landingWorld) seed(t *testing.T, c landingCase, who store.Identity) {
	t.Helper()
	ctx, hum := context.Background(), ""
	for _, n := range []string{"main", "alpha", "beta", "gamma"} {
		pub, _, _ := ed25519.GenerateKey(nil)
		if err := w.st.hum.CreateTenant(ctx, store.Tenant{ID: w.id(n), RootPubKey: pub}); err != nil {
			t.Fatal(err)
		}
	}
	for _, n := range append(append([]string{}, c.Seats...), c.Left...) {
		w.invite(t, n, who.Email)
		var err error
		if hum, err = w.st.hum.Admit(ctx, who, w.id(n), store.AdmitPolicy{}, time.Now()); err != nil {
			t.Fatalf("admit to %s: %v", n, err)
		}
	}
	if c.Used != "" {
		if err := (store.AuthHooks{H: w.st.hum}).TouchTenant(ctx, hum, w.id(c.Used)); err != nil {
			t.Fatal(err)
		}
	}
	for _, n := range c.Left {
		if err := w.st.hum.(interface {
			RemoveMember(ctx context.Context, tenant, humanID string) error
		}).RemoveMember(ctx, w.id(n), hum); err != nil {
			t.Fatal(err)
		}
	}
	if c.Invited != "" {
		w.invite(t, c.Invited, who.Email)
	}
	if c.MainTaken {
		other := "owner-" + w.run + "@example.com"
		w.invite(t, "main", other)
		if _, err := w.st.hum.Admit(ctx, store.Identity{Provider: auth.ProviderPassword, Subject: other, Email: other},
			w.id("main"), store.AdmitPolicy{}, time.Now()); err != nil {
			t.Fatalf("admit the other person to main: %v", err)
		}
	}
}

// options is the hub's auth wiring of the case's world; c turns the
// bootstrap-owner rule on or off (cases without it: off).
func (w landingWorld) options(c ...landingCase) auth.Options {
	hooks := store.AuthHooks{H: w.st.hum}
	if len(c) > 0 {
		hooks.Policy.BootstrapOwner = c[0].FirstOwner
	}
	return auth.Options{Registrar: hooks, Membership: hooks,
		MainTenant: w.id("main"),
	}
}

func eachLanding(t *testing.T, run func(t *testing.T, w landingWorld, c landingCase)) {
	t.Helper()
	for name, st := range apexLandingStores(t) {
		for _, c := range landingCases(t) {
			t.Run(name+"/"+c.Name, func(t *testing.T) { run(t, landingWorld{st: st, run: landingID()}, c) })
		}
	}
}

func TestSignInLandingPassword(t *testing.T) {
	const pw = "right-password-9799"
	eachLanding(t, func(t *testing.T, w landingWorld, c landingCase) {
		email := "p-" + w.run + "@example.com"
		w.seed(t, c, store.Identity{Provider: auth.ProviderPassword, Subject: email, Email: email})
		seedCredential(t, w.st, email, pw)
		h := apexLoginHandlerWith(t, w.st, w.options(c))
		code, raw, body := apexLoginTo(t, h, email, pw, "", c.Redirect)
		got, _ := body["t"].(string)
		if code != http.StatusOK || got != w.id(c.Lands) {
			t.Fatalf("landed in %q (%d %s), want %q", w.name(got), code, raw, c.Lands)
		}
	})
}

func TestSignInLandingSocial(t *testing.T) {
	eachLanding(t, func(t *testing.T, w landingWorld, c landingCase) {
		sub := "s-" + w.run
		who := store.Identity{Provider: auth.ProviderGoogle, Subject: sub, Email: sub + "@example.com"}
		w.seed(t, c, who)
		r := newRigWith(t, w.options(c))
		r.fake.Set(fakeidp.Person{Subject: sub, Email: who.Email, EmailVerified: true, Name: "FirstName LastName"}, false)
		b := browser(t)
		back := signIn(t, b, r, auth.ProviderGoogle, "?redirect="+url.QueryEscape(c.Redirect))
		_, s := session(t, b, r)
		if s.Tenant != w.id(c.Lands) {
			t.Fatalf("landed in %q, want %q", w.name(s.Tenant), c.Lands)
		}
		// The return is on the main page: it names the workspace to go on to.
		want := w.id(c.Lands)
		if c.Lands == "main" {
			want = ""
		}
		if got := back.Query().Get("tenant"); got != want {
			t.Fatalf("returned to %s, want ?tenant=%q", back.RequestURI(), w.name(want))
		}
	})
}

// "Used last" is true only when a sign-in counts as a use: after one that
// NAMES a workspace, the next that names none lands there.
func TestSignInRemembersNamedWorkspace(t *testing.T) {
	const pw = "right-password-9799"
	for name, st := range apexLandingStores(t) {
		t.Run(name, func(t *testing.T) {
			w := landingWorld{st: st, run: landingID()}
			email := "n-" + w.run + "@example.com"
			w.seed(t, landingCase{Seats: []string{"main", "beta"}}, store.Identity{Provider: auth.ProviderPassword, Subject: email, Email: email})
			seedCredential(t, st, email, pw)
			h := apexLoginHandlerWith(t, st, w.options())
			for _, step := range []struct{ named, lands string }{{"", "main"}, {"beta", "beta"}, {"", "beta"}, {"main", "main"}, {"", "main"}} {
				code, raw, body := apexLogin(t, h, email, pw, w.id(step.named))
				if code != http.StatusOK || body["t"] != w.id(step.lands) {
					t.Fatalf("naming %q: %d %s, want t=%s", step.named, code, raw, step.lands)
				}
			}
		})
	}
}

// A sign-in on a workspace's own host that names none (a password reset or a
// confirmed address there) stays in it, whatever was used last.
func TestSignInOnWorkspaceHostStays(t *testing.T) {
	const pw = "right-password-9799"
	w := landingWorld{st: apexLandingStores(t)["memory"], run: landingID()}
	email := "h-" + w.run + "@example.com"
	w.seed(t, landingCase{Seats: []string{"main", "alpha", "beta"}, Used: "beta"}, store.Identity{Provider: auth.ProviderPassword, Subject: email, Email: email})
	seedCredential(t, w.st, email, pw)
	for page, lands := range map[string]string{"alpha": "alpha", "gamma": "beta", "main": "beta"} {
		o := w.options()
		o.PageTenant = func(*http.Request) string { return w.id(page) }
		// each page signs in on its own: the one before counts as a use
		if err := (store.AuthHooks{H: w.st.hum}).TouchTenant(context.Background(), w.human(t, email), w.id("beta")); err != nil {
			t.Fatal(err)
		}
		code, raw, body := apexLogin(t, apexLoginHandlerWith(t, w.st, o), email, pw, "")
		if code != http.StatusOK || body["t"] != w.id(lands) {
			t.Fatalf("on the host of %s: %d %s, want t=%s", page, code, raw, lands)
		}
	}
}

func (w landingWorld) human(t *testing.T, email string) string {
	t.Helper()
	hum, err := (store.AuthHooks{H: w.st.hum}).Register(context.Background(), auth.Identity{Provider: auth.ProviderPassword, Subject: email, Email: email}, "")
	if err != nil {
		t.Fatal(err)
	}
	return hum
}
