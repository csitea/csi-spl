package main

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/auth"
	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9978: a sign-in refused because the member's access has ended leaves one
// log line with the reason and the human id, never the address; also from a new
// provider account with the member's address. CONTROLS: a live member, a
// stranger and a suspended member leave none.
func TestSigninRefusedAccessEndedLogged(t *testing.T) {
	hubEnv(t)
	stores := map[string]store.Store{"memory": store.NewMemory()}
	if dsn := os.Getenv("SPOOL_TEST_PG_DSN"); dsn != "" { // a migrated database (hub-live-stack.sh)
		pg, err := store.OpenPostgres(context.Background(), dsn)
		if err != nil {
			t.Fatal(err)
		}
		defer pg.Close()
		stores["postgres"] = pg
	}
	for name, st := range stores {
		t.Run(name, func(t *testing.T) {
			ctx, now, tid := context.Background(), time.Now().UTC(), fmt.Sprintf("ended-%d", time.Now().UnixNano())
			var buf bytes.Buffer
			reg := authOptions(loadHub(t), zerolog.New(&buf), st, blob.Dir{Root: t.TempDir()}, nil).Registrar
			check := func(err error) {
				t.Helper()
				if err != nil {
					t.Fatal(err)
				}
			}
			signIn := func(provider, who string, want error, logs int) string {
				t.Helper()
				buf.Reset()
				hum, err := reg.Register(ctx, auth.Identity{Provider: provider, Subject: who + tid, Email: who + tid + "@example.com"}, tid)
				if got := strings.Count(buf.String(), "\n"); !errors.Is(err, want) || got != logs {
					t.Fatalf("%s %s: %v, want %v; %d lines, want %d: %s", provider, who, err, want, got, logs, buf.String())
				}
				return hum
			}
			check(st.CreateTenant(ctx, store.Tenant{ID: tid, RootPubKey: make([]byte, 32)}))
			hum := ""
			for _, who := range []string{"admin", "member"} { // an admin stays: the last-admin guard
				check(st.(store.Humans).PutInvite(ctx, store.Invite{TenantID: tid, Email: who + tid + "@example.com", Role: rbac.Admin,
					InvitedBy: store.AdmittedOperator, ExpiresAt: now.Add(time.Hour)}, now))
				hum = signIn("google", who, nil, 0)
			}
			signIn("google", "stranger", auth.ErrNotAllowed, 0)
			check(st.(store.TenantSettings).SetMemberDisabled(ctx, tid, hum, true, now))
			signIn("google", "member", auth.ErrNotAllowed, 0)
			check(st.(store.TenantSettings).SetMemberDisabled(ctx, tid, hum, false, now))
			past := now.Add(-time.Minute)
			check(st.(store.MemberAccess).SetMemberAccessUntil(ctx, tid, hum, &past))
			for _, provider := range []string{"google", "facebook"} {
				signIn(provider, "member", auth.ErrNotAllowed, 1)
				want := `{"level":"warn","human_id":"` + hum + `","tenant":"` + tid + `","message":"auth.signin_refused_access_ended"}`
				if got := strings.TrimSpace(buf.String()); got != want {
					t.Fatalf("log line %s, want %s", got, want)
				}
			}
		})
	}
}
