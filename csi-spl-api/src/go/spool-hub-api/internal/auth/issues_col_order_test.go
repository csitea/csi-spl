package auth_test

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/auth"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-8734 (spec 039 "Column order"): issues_col_order is the Issues sheet's
// column order, kept per workspace in the membership override like
// issues_epics_sort: an array of distinct movable columns or null; anything
// else is 400 unsupported_issues_col_order, and the session claim answers the
// stored value (memory and Postgres stores).
func TestPreferencesIssuesColOrder(t *testing.T) {
	for name, st := range fenceStores(t) {
		t.Run(name, func(t *testing.T) { issuesColOrderCase(t, st) })
	}
}

// colOrderRig is one person in two workspaces A and B, with the session claim
// and the PUT as small helpers.
type colOrderRig struct {
	t        *testing.T
	h        *auth.Handler
	ckA, ckB *http.Cookie
}

func newColOrderRig(t *testing.T, st fenceStore) colOrderRig {
	ctx, now := context.Background(), time.Now()
	id := func() string {
		b := make([]byte, 4)
		rand.Read(b) //nolint:errcheck
		return hex.EncodeToString(b)
	}
	wsA, wsB := "t"+id(), "t"+id()
	for _, tid := range []string{wsA, wsB} {
		pub, _, _ := ed25519.GenerateKey(nil)
		if err := st.CreateTenant(ctx, store.Tenant{ID: tid, RootPubKey: pub}); err != nil {
			t.Fatal(err)
		}
	}
	hooks := store.AuthHooks{H: st, Policy: store.AdmitPolicy{BootstrapOwner: true}}
	h := calendarFilterHandler(t, hooks)
	who := auth.Identity{Provider: "google", Subject: "colo-" + id()}
	who.Email = who.Subject + "@example.com"
	cookie := func(tenant string) *http.Cookie {
		t.Helper()
		hum, err := hooks.Register(ctx, who, tenant)
		if err != nil {
			t.Fatalf("register %q: %v", tenant, err)
		}
		return auth.MintSessionCookie(h, auth.Session{V: 1, Provider: who.Provider, Subject: who.Subject,
			Email: who.Email, HumanID: hum, Tenant: tenant, IssuedAt: now.Unix(), Exp: now.Add(time.Hour).Unix()})
	}
	return colOrderRig{t: t, h: h, ckA: cookie(wsA), ckB: cookie(wsB)}
}

func (r colOrderRig) claim(ck *http.Cookie) string {
	r.t.Helper()
	code, body := fenceCall(r.h, ck, http.MethodGet, "/api/v1/auth/session", "")
	var out map[string]json.RawMessage
	if code != http.StatusOK || json.Unmarshal([]byte(body), &out) != nil {
		r.t.Fatalf("session: %d %s", code, body)
	}
	v, ok := out["issues_col_order"]
	if !ok {
		r.t.Fatalf("session has no issues_col_order claim: %s", body)
	}
	return string(v)
}

func (r colOrderRig) put(ck *http.Cookie, body string) (int, string) {
	return fenceCall(r.h, ck, http.MethodPut, "/api/v1/auth/preferences", body)
}

func issuesColOrderCase(t *testing.T, st fenceStore) {
	r := newColOrderRig(t, st)
	if got := r.claim(r.ckA); got != "null" {
		t.Fatalf("never dragged: %s, want null (the sheet's order)", got)
	}
	const kept = `["status","title","priority","level","assignee","reviewer","label","deadline","updated"]`
	for _, want := range []string{kept, `["updated","title"]`, `["reviewer"]`} {
		if code, body := r.put(r.ckA, `{"issues_col_order":`+want+`}`); code != http.StatusOK || !strings.Contains(body, `"issues_col_order":`+want) {
			t.Fatalf("put %s: %d %s", want, code, body)
		}
		if got := r.claim(r.ckA); got != want {
			t.Fatalf("session after %s: %s", want, got)
		}
	}
	if code, body := r.put(r.ckA, `{"issues_col_order":`+kept+`}`); code != http.StatusOK {
		t.Fatalf("put kept: %d %s", code, body)
	}
	if got := r.claim(r.ckB); got != "null" {
		t.Fatalf("A's column order leaked into workspace B: %s", got)
	}
	// The C2 red control: "key" is the frozen first column and never moves.
	for _, bad := range []string{`["key","title"]`, `["title","title"]`, `["epic"]`, `["Title"]`, `[]`, `"title"`,
		`{"title":1}`, `[1,2]`, `["title","status","priority","level","assignee","reviewer","label","deadline","updated","title"]`} {
		code, body := r.put(r.ckA, `{"issues_col_order":`+bad+`}`)
		if code != http.StatusBadRequest || !strings.Contains(body, `"unsupported_issues_col_order"`) {
			t.Errorf("%s: %d %s, want 400 unsupported_issues_col_order", bad, code, body)
		}
	}
	if got := r.claim(r.ckA); got != kept {
		t.Fatalf("a refused put changed A: %s", got)
	}
	// It is its own key: issues_columns (the widths) does not move it.
	if code, body := r.put(r.ckA, `{"issues_columns":{"status":200}}`); code != http.StatusOK || strings.Contains(body, "issues_col_order") {
		t.Fatalf("put issues_columns: %d %s", code, body)
	}
	if got := r.claim(r.ckA); got != kept {
		t.Fatalf("issues_columns moved issues_col_order: %s", got)
	}
	// null forgets it (back to the sheet's order), in A only.
	if code, body := r.put(r.ckA, `{"issues_col_order":null}`); code != http.StatusOK || !strings.Contains(body, `"issues_col_order":null`) {
		t.Fatalf("clear: %d %s", code, body)
	}
	if got := r.claim(r.ckA); got != "null" {
		t.Fatalf("session after null: %s", got)
	}
}

// The native login answer carries the issues_col_order claim too (null when
// never dragged), like GET /session.
func TestPreferencesIssuesColOrderNativeLogin(t *testing.T) {
	r, _ := newPRig(t, "", true)
	r.signedIn(t, browser(t), "person@example.com")
	got := r.post(t, browser(t), "login", map[string]string{"email": "person@example.com", "password": pwA, "tenant": "acme"})
	if got.code != http.StatusOK {
		t.Fatalf("login: %d %s", got.code, got.raw)
	}
	if v, ok := got.body["issues_col_order"]; !ok || v != nil {
		t.Fatalf("login answer must carry issues_col_order null: %s", got.raw)
	}
}

// IssuesColOrderColumns never names key (the frozen column) and holds each
// column once.
func TestIssuesColOrderColumns(t *testing.T) {
	seen := map[string]bool{}
	for _, c := range auth.IssuesColOrderColumns {
		if c == "key" || seen[c] {
			t.Fatalf("IssuesColOrderColumns: %v", auth.IssuesColOrderColumns)
		}
		seen[c] = true
	}
	if !auth.IsIssuesColOrder(auth.IssuesColOrderColumns) || auth.IsIssuesColOrder(nil) {
		t.Fatal("IsIssuesColOrder: the full default list is valid, an empty one is not")
	}
}
