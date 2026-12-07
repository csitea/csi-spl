package main

import (
	"bytes"
	"context"
	"errors"
	"os"
	"strings"
	"sync"
	"testing"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// r17-02 (017 FR-SEC-013/014): `spool serve` refuses a database role that
// tenant row level security does not bind (superuser or BYPASSRLS, or one
// that could lift FORCE itself), unless an lde hub sets
// SPOOL_HUB_ALLOW_RLS_BYPASS=1, which only warns.

// rlsFakeStore is a memory store that answers the two role probes the way a
// Postgres role would.
type rlsFakeStore struct {
	*store.Memory
	bypassed bool
	lift     []string
	probeErr error
}

func (f rlsFakeStore) RLSBypassed(context.Context) (bool, error) { return f.bypassed, f.probeErr }
func (f rlsFakeStore) HubRoleCanLiftRLS(context.Context) ([]string, error) {
	return f.lift, f.probeErr
}

// lockedLog is a log sink safe for the goroutines hubOptions starts (the
// background mail preflight writes to the same logger).
type lockedLog struct {
	mu  sync.Mutex
	buf bytes.Buffer
}

func (l *lockedLog) Write(p []byte) (int, error) {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.buf.Write(p)
}

func (l *lockedLog) String() string {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.buf.String()
}

// rlsStart runs the hub's start wiring on st under env and the override,
// and returns its log and its error. Its context ends with the test, which
// stops the goroutines the wiring started.
func rlsStart(t *testing.T, st store.Store, env, allow string) (string, error) {
	t.Helper()
	hubEnv(t)
	t.Setenv("SPOOL_HUB_OPERATOR_EMAILS", "")
	t.Setenv("SPOOL_HUB_OPERATOR_AUDIENCE", "")
	t.Setenv("SPOOL_HUB_ENV", env)
	t.Setenv("SPOOL_HUB_ALLOW_RLS_BYPASS", allow)
	hc, err := config.LoadHub()
	if err != nil {
		t.Fatalf("LoadHub: %v", err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	var out lockedLog
	_, err = hubOptions(ctx, hc, zerolog.New(&out), st, blob.Dir{Root: t.TempDir()})
	return out.String(), err
}

func TestHubRefusesRLSBypassRole(t *testing.T) {
	const refused = "row level security does not bind the hub's database role"
	for _, c := range []struct {
		name, env, allow string
		st               rlsFakeStore
		wantErr, wantLog string
	}{
		{name: "bound role starts", env: "dev", wantLog: "db.rls_not_liftable"},
		{name: "bypass role refused", env: "dev", st: rlsFakeStore{bypassed: true, lift: []string{"superuser or BYPASSRLS"}},
			wantErr: refused, wantLog: "db.rls_bypassed"},
		{name: "table owner refused", env: "dev", st: rlsFakeStore{lift: []string{"owns or can SET ROLE to the owner of channels"}},
			wantErr: "owns or can SET ROLE to the owner of channels", wantLog: "db.rls_liftable"},
		{name: "override ignored off lde", env: "dev", allow: "1", st: rlsFakeStore{bypassed: true},
			wantErr: "honoured on lde only"},
		{name: "lde without override refused", env: "lde", st: rlsFakeStore{bypassed: true}, wantErr: refused},
		{name: "lde override starts with a warning", env: "lde", allow: "1",
			st: rlsFakeStore{bypassed: true, lift: []string{"superuser or BYPASSRLS"}}, wantLog: "db.rls_bypass_allowed"},
		{name: "probe error only warns", env: "dev", st: rlsFakeStore{probeErr: errors.New("probe down")},
			wantLog: "db.rls_lift_unknown"},
	} {
		t.Run(c.name, func(t *testing.T) {
			c.st.Memory = store.NewMemory()
			logs, err := rlsStart(t, c.st, c.env, c.allow)
			if c.wantErr == "" && err != nil {
				t.Fatalf("start refused: %v", err)
			}
			if c.wantErr != "" && (err == nil || !strings.Contains(err.Error(), c.wantErr)) {
				t.Fatalf("err = %v, want %q (the start went on)", err, c.wantErr)
			}
			if c.wantLog != "" && !strings.Contains(logs, c.wantLog) {
				t.Fatalf("log lacks %q: %s", c.wantLog, logs)
			}
		})
	}
}

// With SPOOL_TEST_PG_DSN (the schema owner, as hub-live-stack.sh and
// hub-pg.tst.sh give it): the owner can lift FORCE, so the start is refused;
// with SPOOL_TEST_PG_RUNTIME_DSN as well, the runtime login starts.
func TestHubRefusesRLSBypassRolePostgres(t *testing.T) {
	dsn := os.Getenv("SPOOL_TEST_PG_DSN")
	if dsn == "" {
		t.Skip("SPOOL_TEST_PG_DSN not set")
	}
	ctx := context.Background()
	pg, err := store.OpenPostgres(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer pg.Close()
	if logs, err := rlsStart(t, pg, "dev", ""); err == nil || !strings.Contains(err.Error(), "could switch it off") {
		t.Fatalf("owner DSN: err = %v, want the refusal; log: %s", err, logs)
	}
	rt := os.Getenv("SPOOL_TEST_PG_RUNTIME_DSN")
	if rt == "" {
		return
	}
	rpg, err := store.OpenPostgres(ctx, rt)
	if err != nil {
		t.Fatal(err)
	}
	defer rpg.Close()
	if logs, err := rlsStart(t, rpg, "dev", ""); err != nil || !strings.Contains(logs, "db.rls_not_liftable") {
		t.Fatalf("runtime DSN: err = %v; log: %s", err, logs)
	}
}
