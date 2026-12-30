package auth_test

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/auth"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9799: a member of one workspace (not the main page's) signed in with
// the right password on the main page and read "no access here yet": the main
// page named its own workspace as the sign-in's tenant, and the Registrar
// refuses a non-member of a named workspace (spec 010 FR-008, kept). The WUI
// now names no tenant on the main page; this pins the hub half it relies on,
// store-backed, on memory and, with SPOOL_TEST_PG_DSN, Postgres: a password
// sign-in that names no tenant lands in the person's one workspace, by the
// same registerLanding + bindTenant the social callback runs (spec 026
// FR-005). A wrong password and an unknown address answer the same 401, body
// for body, with or without a tenant (015 FR-005).

type landingStores struct {
	hum   fenceStore
	creds auth.CredStore
}

func apexLandingStores(t *testing.T) map[string]landingStores {
	t.Helper()
	out := map[string]landingStores{"memory": {hum: store.NewMemory(), creds: auth.NewMemoryCredStore()}}
	if dsn := os.Getenv("SPOOL_TEST_PG_DSN"); dsn != "" {
		pg, err := store.OpenPostgres(context.Background(), dsn)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(pg.Close)
		pool, err := pgxpool.New(context.Background(), dsn)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(pool.Close)
		out["postgres"] = landingStores{hum: pg, creds: auth.PgCredStore{Pool: pool}}
	}
	return out
}

func landingID() string {
	b := make([]byte, 4)
	rand.Read(b) //nolint:errcheck
	return hex.EncodeToString(b)
}

// seedPasswordMember makes the tenants, a verified password credential for a
// fresh address, and seats it (by invite) as a developer in each of seats.
func seedPasswordMember(t *testing.T, st landingStores, pw string, tenants, seats []string) string {
	t.Helper()
	ctx, now := context.Background(), time.Now()
	email := "m-" + landingID() + "@example.com"
	for _, tid := range tenants {
		pub, _, _ := ed25519.GenerateKey(nil)
		if err := st.hum.CreateTenant(ctx, store.Tenant{ID: tid, RootPubKey: pub}); err != nil {
			t.Fatal(err)
		}
	}
	who := store.Identity{Provider: auth.ProviderPassword, Subject: email, Email: email}
	for _, tid := range seats {
		if err := st.hum.PutInvite(ctx, store.Invite{TenantID: tid, Email: email, Role: rbac.Developer,
			InvitedBy: store.AdmittedOperator, ExpiresAt: now.Add(time.Hour)}, now); err != nil {
			t.Fatal(err)
		}
		if _, err := st.hum.Admit(ctx, who, tid, store.AdmitPolicy{}, now); err != nil {
			t.Fatalf("admit to %s: %v", tid, err)
		}
	}
	seedCredential(t, st, email, pw)
	return email
}

// seedCredential stores a verified password credential for email.
func seedCredential(t *testing.T, st landingStores, email, pw string) {
	t.Helper()
	now := time.Now()
	hash, err := auth.HashPassword(pw, auth.Argon2Params{MemoryKiB: 64, Iterations: 1})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.creds.CreateCredential(context.Background(), auth.Credential{Subject: email, PasswordHash: hash,
		EmailVerifiedAt: &now, CreatedAt: now}, now); err != nil {
		t.Fatal(err)
	}
}

// apexLoginHandler is a store-backed hub auth handler with native sign-in.
func apexLoginHandler(t *testing.T, st landingStores) http.Handler {
	t.Helper()
	hooks := store.AuthHooks{H: st.hum}
	return apexLoginHandlerWith(t, st, auth.Options{Registrar: hooks, Membership: hooks})
}

func apexLoginHandlerWith(t *testing.T, st landingStores, o auth.Options) http.Handler {
	t.Helper()
	cfg, err := auth.LoadFrom("lde", map[string]string{"SPOOL_HUB_AUTH_SESSION_KEY": strings.Repeat("k", 32),
		"SPOOL_HUB_AUTH_APP_URL": "http://app.example.test", "SPOOL_HUB_AUTH_COOKIE_SECURE": "false"})
	if err != nil {
		t.Fatal(err)
	}
	logs := &syncBuf{}
	t.Cleanup(func() { // a refused sign-in answers only "registrar": the hub's own lines say what failed
		if t.Failed() {
			t.Logf("the hub's log:\n%s", logs.String())
		}
	})
	h := auth.New(cfg, zerolog.New(logs).With().Timestamp().Logger(), o)
	nc, err := auth.LoadNativeFrom("lde", nativeBase)
	if err != nil {
		t.Fatal(err)
	}
	if err := h.EnableNative(nc, auth.NativeDeps{Store: st.creds}); err != nil {
		t.Fatal(err)
	}
	return h
}

var landingIP atomic.Int32

// apexLogin posts a native login; tenant "" sends none. Each call comes from
// its own address, so the per-IP ceiling never interferes.
func apexLogin(t *testing.T, h http.Handler, email, pw, tenant string) (int, string, map[string]any) {
	t.Helper()
	return apexLoginTo(t, h, email, pw, tenant, "")
}

func apexLoginTo(t *testing.T, h http.Handler, email, pw, tenant, redirect string) (int, string, map[string]any) {
	t.Helper()
	body := map[string]string{"email": email, "password": pw, "redirect": redirect}
	if tenant != "" {
		body["tenant"] = tenant
	}
	raw, _ := json.Marshal(body)
	req := httptest.NewRequest(http.MethodPost, "/api/v1/auth/login", strings.NewReader(string(raw)))
	req.Header.Set("Content-Type", "application/json")
	req.RemoteAddr = fmt.Sprintf("192.0.2.%d:1234", 1+landingIP.Add(1)%250)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	out, _ := io.ReadAll(rec.Body)
	var m map[string]any
	_ = json.Unmarshal(out, &m)
	return rec.Code, string(out), m
}

func TestApexPasswordLoginLandsInOwnWorkspace(t *testing.T) {
	const pw = "right-password-9799"
	for name, st := range apexLandingStores(t) {
		t.Run(name, func(t *testing.T) {
			apex, own := "t"+landingID(), "t"+landingID()
			email := seedPasswordMember(t, st, pw, []string{apex, own}, []string{own})
			h := apexLoginHandler(t, st)
			// The WUI's path since SPL-9799: no tenant named, the one
			// membership is bound.
			code, raw, body := apexLogin(t, h, email, pw, "")
			if code != http.StatusOK || body["t"] != own {
				t.Fatalf("no tenant named: %d %s, want 200 with t=%s", code, raw, own)
			}
			// Spec 010 FR-008, unchanged: a sign-in that NAMES a workspace
			// the person is not a member of is refused (the old main page).
			code, raw, body = apexLogin(t, h, email, pw, apex)
			if code != http.StatusForbidden || body["error"] != auth.ErrCodeNotAllowed {
				t.Fatalf("named non-member workspace: %d %s, want 403 not_allowed", code, raw)
			}
			if code, raw, body = apexLogin(t, h, email, pw, own); code != http.StatusOK || body["t"] != own {
				t.Fatalf("named own workspace: %d %s", code, raw)
			}
		})
	}
}

// Do 4: a wrong password and an unknown address answer the same 401 body,
// with and without a tenant, so nothing tells a stranger which exists.
func TestApexPasswordLoginStrangerAnswerUnchanged(t *testing.T) {
	const pw = "right-password-9799"
	for name, st := range apexLandingStores(t) {
		t.Run(name, func(t *testing.T) {
			apex, own := "t"+landingID(), "t"+landingID()
			email := seedPasswordMember(t, st, pw, []string{apex, own}, []string{own})
			h := apexLoginHandler(t, st)
			want := ""
			for _, c := range []struct{ email, pw, tenant string }{
				{email, "wrong-password-9799", ""},
				{email, "wrong-password-9799", apex},
				{"nobody-" + landingID() + "@example.com", pw, ""},
				{"nobody-" + landingID() + "@example.com", pw, apex},
			} {
				code, raw, _ := apexLogin(t, h, c.email, c.pw, c.tenant)
				if code != http.StatusUnauthorized {
					t.Fatalf("%+v: %d %s, want 401", c, code, raw)
				}
				if want == "" {
					want = raw
				}
				if raw != want {
					t.Fatalf("%+v: body %s differs from %s", c, raw, want)
				}
			}
		})
	}
}
