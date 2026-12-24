package main

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/auth"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

func TestHubNativeCredentialRestoreFlags(t *testing.T) {
	t.Setenv("SPOOL_HUB_DB_DSN", "")
	const cmd, down = "hub-native-credential-restore", "postgres://spool@127.0.0.1:1/spool?connect_timeout=1"
	for _, args := range [][]string{
		{"--mode", "undo", "--human", "HUM-4", "--file", "x", "--db", down},
		{"--mode", "restore", "--human", "person@example.com", "--file", "x", "--db", down},
		{"--mode", "restore", "--human", "HUM-4", "--db", down},
		{"--mode", "restore", "--human", "HUM-4", "--file", "x"},
		{"--mode", "restore", "--human", "HUM-4", "--file", "x", "--db", down},
	} {
		if rc, out, _ := captureRun(t, append([]string{cmd}, args...)); rc != 1 || out != "" {
			t.Errorf("%v: rc %d out %q, want rc 1 and no verdict", args, rc, out)
		}
	}
}

// SPL-9421 on Postgres, through the CLI: the snapshot is a new 0600 file, an
// existing path is refused, the three modes run, a refusal exits non-zero,
// and no output holds a hash or an email.
func TestHubNativeCredentialRestorePostgres(t *testing.T) {
	dsn, sqlDir := os.Getenv("SPOOL_TEST_PG_DSN"), os.Getenv("SPOOL_TEST_SQL_DIR")
	if dsn == "" || sqlDir == "" {
		t.Skip("SPOOL_TEST_PG_DSN / SPOOL_TEST_SQL_DIR not set")
	}
	ctx := context.Background()
	pg, err := store.OpenPostgres(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer pg.Close()
	if _, err := store.Migrate(ctx, pg.Pool(), sqlDir); err != nil {
		t.Fatal(err)
	}
	stamp := time.Now().UnixNano()
	tid, email := fmt.Sprintf("e2e-%d", stamp), fmt.Sprintf("undo-%d@example.com", stamp)
	if err := pg.CreateTenant(ctx, store.Tenant{ID: tid, RootPubKey: make([]byte, 32)}); err != nil {
		t.Fatal(err)
	}
	seat := func(pw string) string {
		hash, _ := auth.HashPassword(pw, auth.Argon2Params{MemoryKiB: 64, Iterations: 1})
		hum, _, err := pg.ProvisionMember(ctx, store.ProvisionInput{Tenant: tid, Email: email, Role: store.RoleTenantOwner, PasswordHash: hash}, time.Now().UTC())
		if err != nil {
			t.Fatal(err)
		}
		return hum
	}
	hum := seat("the-first-pass")
	file := filepath.Join(t.TempDir(), "snap.json")
	step := func(mode, path string, wantRC int, want string) {
		t.Helper()
		rc, out, errOut := captureRun(t, []string{"hub-native-credential-restore", "--mode", mode, "--human", hum, "--file", path, "--db", dsn})
		if all := out + errOut; rc != wantRC || !strings.Contains(all, want) || strings.Contains(all, "argon2") || strings.Contains(all, email) {
			t.Fatalf("%s: rc %d out %q err %q, want rc %d and %q, no hash, no email", mode, rc, out, errOut, wantRC, want)
		}
	}
	passes := func(pw string) bool {
		c, err := (auth.PgCredStore{Pool: pg.Pool()}).GetCredential(ctx, email)
		return err == nil && auth.VerifyPassword(c.PasswordHash, pw) == nil
	}
	step("snapshot", file, 0, `"password_credentials":1`)
	if fi, err := os.Stat(file); err != nil || fi.Mode().Perm() != 0o600 {
		t.Fatalf("snapshot file: %v %v, want 0600", fi, err)
	}
	step("snapshot", file, 1, "file exists")
	seat("the-test-pass")
	step("rehearse", file, 0, `"status":"rehearsed"`)
	if !passes("the-test-pass") {
		t.Fatal("rehearse changed the password")
	}
	raw, _ := os.ReadFile(file)
	bad := filepath.Join(t.TempDir(), "bad.json")
	if err := os.WriteFile(bad, []byte(strings.ReplaceAll(string(raw), `\"created_at\": \"20`, `\"created_at\": \"19`)), 0o600); err != nil {
		t.Fatal(err)
	}
	step("restore", bad, 1, `"status":"refused"`)
	if err := os.WriteFile(bad, raw[:len(raw)/2], 0o600); err != nil {
		t.Fatal(err)
	}
	step("restore", bad, 1, "not a complete one")
	step("restore", file, 0, `"status":"restored"`)
	if !passes("the-first-pass") {
		t.Fatal("restore left the test password")
	}
}
