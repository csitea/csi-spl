package store

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"os"
	"testing"
	"time"
)

// Spec 192 row L2 (rdb 0336): the audit, the label names and the waiting
// ops of the vendor logins, on Memory and (SPOOL_TEST_PG_DSN) Postgres. Red
// control R1 at the store: an email-shaped label name or actor, a URL in a
// result, is refused by the store AND by the table CHECK (raw insert,
// Postgres), so neither path writes one.

// seedVendorLogins writes one row of each rdb 0336 table for tenant
// (crosstenant_test.go's every-table seed).
func seedVendorLogins(ctx context.Context, st VendorLogins, tenant string, now time.Time) error {
	if err := st.AddVendorLoginAudit(ctx, tenant, VendorLoginAudit{Kind: "claude", Box: "box-a", Op: "login",
		Actor: "HUM-1", Result: "signed_in", AccountLabel: "acct-0123abcd", At: now}); err != nil {
		return err
	}
	if err := st.PutVendorLoginLabel(ctx, tenant, "acct-0123abcd", "seed account", "HUM-1", now); err != nil {
		return err
	}
	return st.PutVendorLoginPending(ctx, tenant, VendorLoginPending{Kind: "claude", Box: "box-b", Op: "logout", Actor: "HUM-1", At: now})
}

// vlStores is Memory, and Postgres when SPOOL_TEST_PG_DSN is set.
func vlStores(t *testing.T) map[string]Store {
	out := map[string]Store{"memory": NewMemory()}
	if os.Getenv("SPOOL_TEST_PG_DSN") != "" {
		out["postgres"] = rlsStore(t)
	}
	return out
}

func vlTenant(t *testing.T, st Store) string {
	t.Helper()
	b := make([]byte, 4)
	rand.Read(b) //nolint:errcheck
	id := "t" + hex.EncodeToString(b)
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := st.CreateTenant(context.Background(), Tenant{ID: id, RootPubKey: pub}); err != nil {
		t.Fatal(err)
	}
	return id
}

func TestVendorLoginsRoundTrip(t *testing.T) {
	for name, s := range vlStores(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			st := s.(VendorLogins)
			a, b := vlTenant(t, s), vlTenant(t, s)
			now := time.Now().UTC().Truncate(time.Microsecond)
			if err := seedVendorLogins(ctx, st, a, now); err != nil {
				t.Fatal(err)
			}
			if err := st.AddVendorLoginAudit(ctx, a, VendorLoginAudit{Kind: "grok", Box: "box-b", Op: "logout",
				Actor: "HUM-2", Result: "signed_out", At: now.Add(time.Second)}); err != nil {
				t.Fatal(err)
			}
			au, err := st.ListVendorLoginAudit(ctx, a, 0)
			if err != nil || len(au) != 2 || au[0].Op != "logout" || au[1].AccountLabel != "acct-0123abcd" {
				t.Fatalf("audit of a = %+v (%v), want the logout first, then the login with its label", au, err)
			}
			if one, _ := st.ListVendorLoginAudit(ctx, a, 1); len(one) != 1 {
				t.Errorf("limit 1 read %d rows", len(one))
			}
			if err := st.PutVendorLoginLabel(ctx, a, "acct-0123abcd", "renamed", "HUM-2", now); err != nil {
				t.Fatal(err)
			}
			if l, _ := st.ListVendorLoginLabels(ctx, a); l["acct-0123abcd"] != "renamed" || len(l) != 1 {
				t.Errorf("labels of a = %v, want the one renamed", l)
			}
			if err := st.PutVendorLoginPending(ctx, a, VendorLoginPending{Kind: "claude", Box: "box-b", Op: "copy", Actor: "HUM-2", At: now}); err != nil {
				t.Fatal(err)
			}
			if p, _ := st.ListVendorLoginPending(ctx, a, "box-b"); len(p) != 1 || p[0].Op != "copy" {
				t.Errorf("pending of box-b = %+v, want the newer copy only", p)
			}
			if p, _ := st.ListVendorLoginPending(ctx, a, "box-z"); len(p) != 0 {
				t.Errorf("pending of another box = %+v", p)
			}
			if err := st.DeleteVendorLoginPending(ctx, a, "claude", "box-b", now.Add(-time.Second)); err != nil {
				t.Fatal(err)
			}
			if p, _ := st.ListVendorLoginPending(ctx, a, "box-b"); len(p) != 1 {
				t.Errorf("a delete for an older put dropped the newer row: %+v", p)
			}
			if err := st.DeleteVendorLoginPending(ctx, a, "claude", "box-b", now); err != nil {
				t.Fatal(err)
			}
			if p, _ := st.ListVendorLoginPending(ctx, a, ""); len(p) != 0 {
				t.Errorf("pending after delete = %+v", p)
			}
			// R3 at the store: b reads none of a's rows.
			au, _ = st.ListVendorLoginAudit(ctx, b, 0)
			l, _ := st.ListVendorLoginLabels(ctx, b)
			if len(au) != 0 || len(l) != 0 {
				t.Errorf("tenant b reads a's rows: audit %d, labels %d", len(au), len(l))
			}
		})
	}
}

// TestVendorLoginsRefuseSecrets is R1 at the store: every field out of its
// bounds is refused before a row is written.
func TestVendorLoginsRefuseSecrets(t *testing.T) {
	for name, s := range vlStores(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			st := s.(VendorLogins)
			tid := vlTenant(t, s)
			now := time.Now()
			ok := VendorLoginAudit{Kind: "claude", Box: "box-a", Op: "login", Actor: "HUM-1", Result: "signed_in", At: now}
			if err := st.AddVendorLoginAudit(ctx, tid, ok); err != nil {
				t.Fatalf("CONTROL a valid row: %v", err)
			}
			bad := []VendorLoginAudit{ok, ok, ok, ok, ok, ok}
			bad[0].Actor = "x@example.com"
			bad[1].Result = "https://example.com/oauth?code=1"
			bad[2].AccountLabel = "x@example.com"
			bad[3].Kind = "nope"
			bad[4].Op = "status"
			bad[5].Box = "Box A"
			for _, a := range bad {
				if err := st.AddVendorLoginAudit(ctx, tid, a); !errors.Is(err, ErrVendorLoginRow) {
					t.Errorf("audit %+v: %v, want ErrVendorLoginRow", a, err)
				}
			}
			for _, n := range []string{"x@example.com", "", "a\nb", "<b>", string(make([]byte, 41))} {
				if err := st.PutVendorLoginLabel(ctx, tid, "acct-0123abcd", n, "HUM-1", now); !errors.Is(err, ErrVendorLoginRow) {
					t.Errorf("label name %q: %v, want ErrVendorLoginRow", n, err)
				}
			}
			if err := st.PutVendorLoginPending(ctx, tid, VendorLoginPending{Kind: "claude", Box: "box-a", Op: "login", Actor: "HUM-1"}); !errors.Is(err, ErrVendorLoginRow) {
				t.Errorf("pending op login: %v, want ErrVendorLoginRow", err)
			}
			if au, _ := st.ListVendorLoginAudit(ctx, tid, 0); len(au) != 1 {
				t.Errorf("audit holds %d rows, want the control only", len(au))
			}
		})
	}
}

// TestVendorLoginsTableChecks: the rdb 0336 CHECKs refuse what the store
// refuses, so a writer that skips the store still writes no email; the
// audit is append-only.
func TestVendorLoginsTableChecks(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	tid := vlTenant(t, pg)
	for _, q := range []string{
		`INSERT INTO workspace_vendor_login_audit (tenant_id, kind, box_id, op, actor, result) VALUES ($1, 'claude', 'box-a', 'login', 'x@example.com', 'ok')`,
		`INSERT INTO workspace_vendor_login_audit (tenant_id, kind, box_id, op, actor, result) VALUES ($1, 'claude', 'box-a', 'login', 'HUM-1', 'code=SECRET')`,
		`INSERT INTO workspace_vendor_login_labels (tenant_id, account_label, name, set_by) VALUES ($1, 'acct-0123abcd', 'x@example.com', 'HUM-1')`,
		`INSERT INTO workspace_vendor_login_pending (tenant_id, kind, box_id, op, actor) VALUES ($1, 'claude', 'box-a', 'login', 'HUM-1')`,
	} {
		if _, err := pg.execTenant(ctx, tid, q, tid); err == nil {
			t.Errorf("the table took %s", q)
		}
	}
	ok := `INSERT INTO workspace_vendor_login_audit (tenant_id, kind, box_id, op, actor, result) VALUES ($1, 'claude', 'box-a', 'login', 'HUM-1', 'signed_in')`
	if _, err := pg.execTenant(ctx, tid, ok, tid); err != nil {
		t.Fatalf("CONTROL a valid raw row: %v", err)
	}
	if _, err := pg.execTenant(ctx, tid, `UPDATE workspace_vendor_login_audit SET result = 'x' WHERE tenant_id = $1`, tid); err == nil {
		t.Error("the audit took an UPDATE")
	}
}
