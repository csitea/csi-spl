package store

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// SPL-8611 (spec 058 auth-replicator.md section 6, "Hub after that change"):
// the hub takes any kind token that matches ^[a-z][a-z0-9-]{0,15}$, in Go and
// in the table checks (rdb 0411). Synthetic ciphertext only.

// arBadKinds are malformed tokens: upper case and a bang, a leading digit,
// 17 characters, empty, a leading dash. "other" is NOT here: it matches.
var arBadKinds = []string{"Other!", "9x", "a" + strings.Repeat("b", 16), "", "-grok"}

// TestAuthReplicaKindToken: a grok copy round-trips publish -> fetch beside
// the claude one; a malformed kind is refused by the Go check.
func TestAuthReplicaKindToken(t *testing.T) {
	for name, st := range vlStores(t) {
		ar := st.(AuthReplica)
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			now := time.Now().UTC().Truncate(time.Second)
			ten := vlTenant(t, st)
			if err := seedAuthReplica(ctx, ar, ten, now); err != nil {
				t.Fatal(err)
			}
			g := arTestBlob("box-a", now.Add(3*time.Hour))
			g.Kind, g.AccountLabel = "grok", "acct-89abcdef"
			if _, err := ar.PutAuthReplicaBlob(ctx, ten, g, AuthReplicaGuard{}); err != nil {
				t.Fatalf("publish grok: %v", err)
			}
			got, err := ar.GetAuthReplicaBlob(ctx, ten, "grok")
			if err != nil || got.Sealed != g.Sealed || got.AccountLabel != "acct-89abcdef" || !got.ExpiresAt.Equal(g.ExpiresAt) {
				t.Fatalf("fetch grok %+v %v", got, err)
			}
			if c, err := ar.GetAuthReplicaBlob(ctx, ten, "claude"); err != nil || c.AccountLabel != "acct-0123abcd" {
				t.Fatalf("the claude copy moved: %+v %v", c, err)
			}
			// the kinds the store holds, claude first, then by name ("agy" < "claude")
			g2 := g
			g2.Kind = "agy"
			if _, err := ar.PutAuthReplicaBlob(ctx, ten, g2, AuthReplicaGuard{}); err != nil {
				t.Fatalf("publish agy: %v", err)
			}
			if ks, err := ar.ListAuthReplicaKinds(ctx, ten); err != nil || strings.Join(ks, ",") != "claude,agy,grok" {
				t.Errorf("kinds %v %v", ks, err)
			}
			if ks, err := ar.ListAuthReplicaKinds(ctx, vlTenant(t, st)); err != nil || len(ks) != 0 {
				t.Errorf("an empty tenant's kinds %v %v", ks, err)
			}
			if err := ar.AddAuthReplicaAudit(ctx, ten, AuthReplicaAudit{Kind: "grok", Box: "box-a", Op: "publish", Actor: "box-a", Result: "ok", At: now}); err != nil {
				t.Fatalf("audit grok: %v", err)
			}
			for _, k := range arBadKinds {
				b := g
				b.Kind = k
				if _, err := ar.PutAuthReplicaBlob(ctx, ten, b, AuthReplicaGuard{}); !errors.Is(err, ErrAuthReplicaRow) {
					t.Errorf("publish kind %q: %v", k, err)
				}
				if err := ar.AddAuthReplicaAudit(ctx, ten, AuthReplicaAudit{Kind: k, Box: "box-a", Op: "publish", Actor: "box-a", Result: "ok", At: now}); !errors.Is(err, ErrAuthReplicaRow) {
					t.Errorf("audit kind %q: %v", k, err)
				}
			}
		})
	}
}

// TestAuthReplicaKindTableCheck: the table checks alone (no Go check in the
// way) take grok and refuse a malformed kind, on both tables.
func TestAuthReplicaKindTableCheck(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	ten := vlTenant(t, pg)
	const armor = AuthReplicaArmor + "\nZmFrZQ==\n"
	ins := func(kind string) (blob, audit error) {
		blob = pg.inTenant(ctx, ten, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, `INSERT INTO auth_replica_blobs (tenant_id, kind, sealed, recipients, account_label, expires_at, published_by)
				VALUES ($1, $2, $3, $4, 'acct-0123abcd', now(), 'box-a')`, ten, kind, armor, []string{arTestRecipient})
			return err
		})
		audit = pg.inTenant(ctx, ten, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, `INSERT INTO auth_replica_audit (tenant_id, kind, box_id, op, actor, result)
				VALUES ($1, $2, 'box-a', 'publish', 'box-a', 'ok')`, ten, kind)
			return err
		})
		return blob, audit
	}
	if b, a := ins("grok"); b != nil || a != nil {
		t.Errorf("grok refused by the table: blob %v, audit %v", b, a)
	}
	for _, k := range arBadKinds {
		b, a := ins(k)
		if !isCheckViolation(b) || !isCheckViolation(a) {
			t.Errorf("kind %q: blob %v, audit %v (want 23514 on both)", k, b, a)
		}
	}
}

// isCheckViolation is a PostgreSQL CHECK refusal (23514).
func isCheckViolation(err error) bool {
	var pe *pgconn.PgError
	return errors.As(err, &pe) && pe.Code == "23514"
}
