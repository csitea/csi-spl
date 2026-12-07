package auth_test

import (
	"context"
	"fmt"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/csitea/csi-spl/spool-hub-api/internal/auth"
)

// r17-07 (spec 017 F7): native_login_failures holds no email and no client
// address. The Postgres store writes and reads both as hmac-sha256 hex keyed
// by a subkey of SPOOL_HUB_AUTH_SESSION_KEY, and the lockout still locks at
// the 11th wrong sign-in.

// TestMain runs this package's tests as a hub runs: with a session key in
// the environment, from which every keyless PgCredStore derives the key of
// native_login_failures. A test that needs none unsets it (t.Setenv).
func TestMain(m *testing.M) {
	if os.Getenv("SPOOL_HUB_AUTH_SESSION_KEY") == "" {
		_ = os.Setenv("SPOOL_HUB_AUTH_SESSION_KEY", strings.Repeat("t", 32))
	}
	os.Exit(m.Run())
}

// With no key the store refuses before it reaches the database, never
// writing plaintext (no Pool needed: the refusal comes first).
func TestLoginFailuresRefuseWithoutKey(t *testing.T) {
	t.Setenv("SPOOL_HUB_AUTH_SESSION_KEY", "")
	st := auth.PgCredStore{}
	ctx := context.Background()
	now := time.Now()
	if _, err := st.ClaimLoginAttempt(ctx, "nokey@example.com", "198.51.100.7", now, now.Add(-time.Hour), 10, 100); err == nil {
		t.Fatal("claim without a key: want an error")
	}
	if _, _, err := st.LoginFailures(ctx, "nokey@example.com", "198.51.100.7", now); err == nil {
		t.Fatal("count without a key: want an error")
	}
	if err := st.ReleaseLoginAttempt(ctx, "nokey@example.com", "198.51.100.7", now); err == nil {
		t.Fatal("release without a key: want an error")
	}
	if _, err := st.ClearLoginFailures(ctx, "nokey@example.com"); err == nil {
		t.Fatal("clear without a key: want an error")
	}
}

func hashStorePool(t *testing.T) *pgxpool.Pool {
	t.Helper()
	dsn := os.Getenv("SPOOL_TEST_PG_DSN")
	if dsn == "" {
		t.Skip("SPOOL_TEST_PG_DSN not set (hub-pg.tst.sh sets it)")
	}
	pool, err := pgxpool.New(context.Background(), dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	return pool
}

// The red control of row 07: after ten wrong sign-ins no row of the table
// holds an email or the address, each column is 64 hex chars, and the 11th
// is refused (FR-006b) while another address from the same client is free.
func TestLoginFailuresStoreHashed(t *testing.T) {
	pool := hashStorePool(t)
	t.Setenv("SPOOL_HUB_AUTH_SESSION_KEY", strings.Repeat("h", 32))
	st := auth.PgCredStore{Pool: pool}
	ctx := context.Background()
	stamp := time.Now().UnixNano()
	email, other := fmt.Sprintf("hashed-%d@example.com", stamp), fmt.Sprintf("free-%d@example.com", stamp)
	ip := "198.51.100.42"
	now := time.Now().UTC()
	since := now.Add(-15 * time.Minute)
	for i := 0; i < 10; i++ {
		if ok, err := st.ClaimLoginAttempt(ctx, email, ip, now, since, 10, 100); err != nil || !ok {
			t.Fatalf("claim %d: %v %v", i+1, ok, err)
		}
	}
	if ok, err := st.ClaimLoginAttempt(ctx, email, ip, now, since, 10, 100); err != nil || ok {
		t.Fatalf("11th claim: want refused, got %v %v", ok, err)
	}
	if ok, err := st.ClaimLoginAttempt(ctx, other, ip, now, since, 10, 100); err != nil || !ok {
		t.Fatalf("CONTROL: another address: %v %v", ok, err)
	}
	var plain, mine, notHex int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM native_login_failures WHERE subject LIKE '%@%'`).Scan(&plain); err != nil {
		t.Fatal(err)
	}
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM native_login_failures WHERE subject IN ($1, $2) OR client_ip = $3`,
		email, other, ip).Scan(&mine); err != nil {
		t.Fatal(err)
	}
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM native_login_failures
		WHERE subject !~ '^[0-9a-f]{64}$' OR client_ip !~ '^[0-9a-f]{64}$'`).Scan(&notHex); err != nil {
		t.Fatal(err)
	}
	if plain != 0 || mine != 0 || notHex != 0 {
		t.Fatalf("F7: plaintext at rest: %d rows with an email, %d of this test's email or address, %d not hex", plain, mine, notHex)
	}
	if fromIP, all, err := st.LoginFailures(ctx, email, ip, since); err != nil || fromIP != 10 || all != 10 {
		t.Fatalf("count by hash: %d %d %v, want 10 10", fromIP, all, err)
	}
	if n, err := st.ClearLoginFailures(ctx, email); err != nil || n != 10 {
		t.Fatalf("clear by hash: %d %v, want 10", n, err)
	}
	if ok, err := st.ClaimLoginAttempt(ctx, email, ip, now, since, 10, 100); err != nil || !ok {
		t.Fatalf("after the clear: %v %v", ok, err)
	}
}

// Another key reads none of the rows: the hash is keyed, not a bare digest.
func TestLoginFailuresHashIsKeyed(t *testing.T) {
	pool := hashStorePool(t)
	ctx := context.Background()
	email := fmt.Sprintf("keyed-%d@example.com", time.Now().UnixNano())
	now := time.Now().UTC()
	a := auth.PgCredStore{Pool: pool, LoginKey: []byte(strings.Repeat("a", 32))}
	b := auth.PgCredStore{Pool: pool, LoginKey: []byte(strings.Repeat("b", 32))}
	if ok, err := a.ClaimLoginAttempt(ctx, email, "198.51.100.9", now, now.Add(-time.Hour), 10, 100); err != nil || !ok {
		t.Fatalf("claim: %v %v", ok, err)
	}
	if _, all, err := b.LoginFailures(ctx, email, "198.51.100.9", now.Add(-time.Hour)); err != nil || all != 0 {
		t.Fatalf("another key counted %d (%v), want 0", all, err)
	}
	if _, all, err := a.LoginFailures(ctx, email, "198.51.100.9", now.Add(-time.Hour)); err != nil || all != 1 {
		t.Fatalf("CONTROL: the same key counted %d (%v), want 1", all, err)
	}
}
