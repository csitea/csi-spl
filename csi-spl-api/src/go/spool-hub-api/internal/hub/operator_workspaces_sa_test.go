package hub_test

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"sync/atomic"
	"testing"

	"crypto/ed25519"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/mail"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// opWSAud is the id-token audience the hub expects in these tests.
const opWSAud = "https://api.dev.example"

// opWSTokens: each test token is the claims a real Google id token would
// carry. The two that fail verification still name the listed SA, so a hub
// that ignored the verifier's error would admit them (the red control).
var opWSTokens = map[string]struct {
	email, aud string
	bad        error
}{
	"listed":    {email: operatorSA, aud: opWSAud},
	"unlisted":  {email: "intruder@example-dev.iam.gserviceaccount.com", aud: opWSAud},
	"other-aud": {email: operatorSA, aud: "https://api.prd.example"},
	"expired":   {email: operatorSA, aud: opWSAud, bad: errors.New("token expired")},
	"forged":    {email: operatorSA, aud: opWSAud, bad: errors.New("bad signature")},
}

// opWSVerify is the seam for googleOperatorVerify: the audience binding and
// the signature / expiry check, counting its calls.
func opWSVerify(calls *atomic.Int32) hub.OperatorVerify {
	return func(_ context.Context, token, aud string) (string, error) {
		calls.Add(1)
		c, ok := opWSTokens[token]
		switch {
		case !ok:
			return "", errors.New("not a token")
		case c.bad != nil:
			return c.email, c.bad
		case c.aud != aud:
			return c.email, errors.New("audience mismatch")
		}
		return c.email, nil
	}
}

// opWSCall makes a request with a Bearer token, a member session, both or neither.
func opWSCall(t *testing.T, e *env, tid, method, path, token, as string, body any) (int, map[string]any) {
	t.Helper()
	var rd io.Reader
	if body != nil {
		raw, _ := json.Marshal(body)
		rd = bytes.NewReader(raw)
	}
	req, _ := http.NewRequest(method, e.url(tid)+path, rd)
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	if as != "" {
		req.Header.Set(memberHeader, as)
	}
	resp, err := e.client.Do(req)
	if err != nil {
		t.Fatalf("%s %s: %v", method, path, err)
	}
	defer resp.Body.Close()
	out := map[string]any{}
	json.NewDecoder(resp.Body).Decode(&out) //nolint:errcheck
	return resp.StatusCode, out
}

type opWSRoute struct {
	method, path string
	body         func() any
	ok           int
}

// opWSRoutes is every operator workspace route, readiness included; other is
// a workspace they act on (DELETE last: it archives other).
func opWSRoutes(other string) []opWSRoute {
	return []opWSRoute{
		{http.MethodGet, opPath, nil, http.StatusOK},
		{http.MethodPost, opPath, func() any { return map[string]any{"id": newTenantID("sa")} }, http.StatusCreated},
		{http.MethodGet, opPath + "/" + other, nil, http.StatusOK},
		{http.MethodGet, opPath + "/" + other + "/readiness", nil, http.StatusOK},
		{http.MethodPatch, opPath + "/" + other, func() any { return map[string]any{"display_name": "sa-renamed"} }, http.StatusOK},
		{http.MethodDelete, opPath + "/" + other, nil, http.StatusOK},
	}
}

func (x opWSRoute) send(t *testing.T, e *env, tid, token, as string) (int, map[string]any) {
	t.Helper()
	var b any
	if x.body != nil {
		b = x.body()
	}
	return opWSCall(t, e, tid, x.method, x.path, token, as, b)
}

// spec 074 T007, hub half (c-001 ruling 3c5b7dda, conditions a-d): the route x
// caller matrix of the operator workspace routes. The service account's
// Google id token rides the invite routes' verifier, audience and allow-list.
// RED CONTROLS, one per row (each seen red, then reverted):
//   - listed SA -> 2xx:           drop the SA path (always operatorActor) -> 403
//   - SA not listed -> 401:       drop the operatorAllowed check -> 2xx
//   - right SA, other aud -> 401: drop the verifier's error check -> 2xx
//   - expired / forged -> 401:    the same plant -> 2xx
//   - member, not admin -> 403:   drop the role check of operatorAdmin -> 2xx
//   - admin human -> 2xx:         send every request down the SA path -> 401
//   - admin human + Bearer -> 2xx: drop the carriesSession check -> 401 (the
//     WUI sends its view token as Bearer next to the session cookie)
//   - audience binding:           verify against "" instead of OperatorAudience -> listed SA 401
func TestOperatorWorkspacesSAMatrix(t *testing.T) {
	var calls atomic.Int32
	e, op, _, who, whoOther := operatorEnv(t, func(op, _ string) string { return op })
	e2 := rbacEnv(t, func(o *hub.Options) {
		o.Store, o.OperatorTenant = e.st, op
		o.OperatorEmails, o.OperatorAudience, o.OperatorVerify = []string{operatorSA}, opWSAud, opWSVerify(&calls)
	})
	e2.st = e.st
	type caller struct{ name, token, as string }
	denied := []struct {
		caller
		code int
	}{
		{caller{"SA not listed", "unlisted", ""}, http.StatusUnauthorized},
		{caller{"right SA, wrong audience", "other-aud", ""}, http.StatusUnauthorized},
		{caller{"expired token", "expired", ""}, http.StatusUnauthorized},
		{caller{"forged token", "forged", ""}, http.StatusUnauthorized},
		{caller{"operator member, not admin", "", who[rbac.Developer]}, http.StatusForbidden},
		{caller{"operator biz_owner", "", who[rbac.BizOwner]}, http.StatusForbidden},
		{caller{"admin of another workspace", "", whoOther[rbac.Admin]}, http.StatusForbidden},
	}
	target := newTenantID("mt")
	mkTenant(t, e, target)
	for _, x := range opWSRoutes(target) {
		for _, c := range denied {
			if code, body := x.send(t, e2, op, c.token, c.as); code != c.code {
				t.Errorf("%s: %s %s = %d %v, want %d", c.name, x.method, x.path, code, body, c.code)
			}
		}
	}
	// CONTROL: nothing a denied caller sent was applied.
	if ws := getWS(t, e, target); ws.DisplayName != "" || !ws.SuspendedAt.IsZero() {
		t.Fatalf("a denied call changed %s: %+v", target, ws)
	}
	for _, c := range []caller{{"listed SA", "listed", ""}, {"admin human", "", who[rbac.Admin]},
		{"admin human with a view token", "view-token", who[rbac.Admin]}} {
		ws := newTenantID("mw")
		mkTenant(t, e, ws)
		for _, x := range opWSRoutes(ws) {
			if code, body := x.send(t, e2, op, c.token, c.as); code != x.ok {
				t.Errorf("%s: %s %s = %d %v, want %d", c.name, x.method, x.path, code, body, x.ok)
			}
		}
	}
}

// Who acted: the audit trail of an SA call names the SA's email, never a
// human, and the first-admin invite it stores is the operator's (no HUM id).
// CONTROL: the same read as the admin names the admin's HUM id.
func TestOperatorWorkspacesSAAudit(t *testing.T) {
	var calls atomic.Int32
	e, op, _, who, _ := operatorEnv(t, func(op, _ string) string { return op })
	e2 := rbacEnv(t, func(o *hub.Options) {
		o.Store, o.OperatorTenant = e.st, op
		o.OperatorEmails, o.OperatorAudience, o.OperatorVerify = []string{operatorSA}, opWSAud, opWSVerify(&calls)
	})
	e2.st = e.st
	id := newTenantID("au")
	code, body := opWSCall(t, e2, op, http.MethodPost, opPath, "listed", "",
		map[string]any{"id": id, "first_admin_email": "first-" + id + "@example.com", "no_mail": true})
	if inv, _ := body["invite"].(map[string]any); code != http.StatusCreated || inv["status"] != "invited" {
		t.Fatalf("SA create with a first admin: %d %v", code, body)
	}
	actors := func(token, as string) map[string]bool {
		code, body := opWSCall(t, e2, op, http.MethodGet, opPath+"/"+id, token, as, nil)
		if code != http.StatusOK {
			t.Fatalf("read %s: %d %v", id, code, body)
		}
		out := map[string]bool{}
		rows, _ := body["audit"].([]any)
		for _, r := range rows {
			m, _ := r.(map[string]any)
			out[m["action"].(string)+"|"+m["actor_hum"].(string)] = true
		}
		return out
	}
	if got := actors("listed", ""); !got["create|"+operatorSA] || !got["read|"+operatorSA] {
		t.Fatalf("SA audit rows %v, want create and read by %s", got, operatorSA)
	}
	if got := actors("", who[rbac.Admin]); !got["read|"+who[rbac.Admin]] {
		t.Fatalf("CONTROL: admin audit rows %v, want a read by %s", got, who[rbac.Admin])
	}
}

// Condition (c): with SPOOL_HUB_OPERATOR_EMAILS empty the routes behave as
// before: the verifier is never called, the listed SA's token gets exactly
// what an anonymous caller gets, and the admin passes. Condition (a): an
// operator route outside /v1/operator/workspaces gains no SA path.
// RED CONTROL: drop the operatorEnabled() guard of operatorWorkspaceActor ->
// the token gets 401 and the verifier is called.
func TestOperatorWorkspacesSAOffAndScope(t *testing.T) {
	var calls atomic.Int32
	e, op, _, who, _ := operatorEnv(t, func(op, _ string) string { return op })
	off := rbacEnv(t, func(o *hub.Options) {
		o.Store, o.OperatorTenant = e.st, op
		o.OperatorAudience, o.OperatorVerify = opWSAud, opWSVerify(&calls)
	})
	off.st = e.st
	ws := newTenantID("of")
	mkTenant(t, e, ws)
	for _, x := range opWSRoutes(ws) {
		if x.method == http.MethodDelete {
			continue
		}
		anonCode, anon := x.send(t, off, op, "", "")
		code, body := x.send(t, off, op, "listed", "")
		if code != anonCode || body["error"] != anon["error"] || body["permission"] != anon["permission"] {
			t.Errorf("allow-list empty: %s %s with a token = %d %v, anonymous = %d %v", x.method, x.path, code, body, anonCode, anon)
		}
		if code, body := x.send(t, off, op, "", who[rbac.Admin]); code != x.ok {
			t.Errorf("allow-list empty: admin %s %s = %d %v, want %d", x.method, x.path, code, body, x.ok)
		}
	}
	if n := calls.Load(); n != 0 {
		t.Fatalf("allow-list empty: the verifier was called %d times, want 0", n)
	}
	on := rbacEnv(t, func(o *hub.Options) {
		o.Store, o.OperatorTenant = e.st, op
		o.OperatorEmails, o.OperatorAudience, o.OperatorVerify = []string{operatorSA}, opWSAud, opWSVerify(&calls)
	})
	on.st = e.st
	if code, body := opWSCall(t, on, op, http.MethodGet, "/v1/operator/lane-console", "listed", "", nil); code != http.StatusForbidden {
		t.Fatalf("scope: the SA on the lane console = %d %v, want 403 (no SA path there)", code, body)
	}
}

// mkTenant creates workspace id in e's store.
func mkTenant(t *testing.T, e *env, id string) {
	t.Helper()
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := e.st.CreateTenant(context.Background(), store.Tenant{ID: id, RootPubKey: pub}); err != nil {
		t.Fatal(err)
	}
}

// getWS reads workspace id from e's store.
func getWS(t *testing.T, e *env, id string) store.Workspace {
	t.Helper()
	ws, err := e.st.(store.OperatorWorkspaces).GetWorkspace(context.Background(), id)
	if err != nil {
		t.Fatal(err)
	}
	return ws
}

// F6 (refactor round 17, row 06): a verified service account that is not on
// the allow-list is logged as email_digest = mail.Digest(email), never the
// address. RED CONTROL: on the base the line wrote Str("email", email), and
// opLogLine fails on the '@'.
func TestOperatorWorkspacesSANotAllowlistedLogsDigest(t *testing.T) {
	var calls atomic.Int32
	l := &logBuf{}
	e := rbacEnv(t, func(o *hub.Options) {
		o.Log = zerolog.New(l)
		o.OperatorEmails, o.OperatorAudience, o.OperatorVerify = []string{operatorSA}, opWSAud, opWSVerify(&calls)
	})
	tid, _ := e.tenant()
	if code, body := opWSCall(t, e, tid, http.MethodGet, opPath, "unlisted", "", nil); code != http.StatusUnauthorized {
		t.Fatalf("SA not listed: %d %v", code, body)
	}
	line := opLogLine(t, l.String(), "operator.workspace_not_allowlisted")
	if want := mail.Digest(opWSTokens["unlisted"].email); line["email_digest"] != want {
		t.Fatalf("email_digest = %v, want %s", line["email_digest"], want)
	}
}
