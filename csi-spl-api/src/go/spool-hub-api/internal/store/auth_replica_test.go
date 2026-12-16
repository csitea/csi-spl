package store

import (
	"context"
	"crypto/ed25519"
	"errors"
	"strings"
	"testing"
	"time"
)

// SPL-7854: rdb 0386 auth_replica_boxes, _blobs, _audit through the store
// API, on Memory and (SPOOL_TEST_PG_DSN) Postgres. Synthetic ciphertext only.

// arTestRecipient is a well-formed, synthetic desk recipient.
var arTestRecipient = "age1" + strings.Repeat("q", 58)

// arTestBlob is a sealed copy of fake bytes.
func arTestBlob(by string, exp time.Time) AuthReplicaBlob {
	return AuthReplicaBlob{Kind: "claude", Sealed: AuthReplicaArmor + "\nZmFrZQ==\n-----END AGE ENCRYPTED FILE-----\n",
		Recipients: []string{arTestRecipient}, AccountLabel: "acct-0123abcd", ExpiresAt: exp, PublishedBy: by, PublishedAt: exp.Add(-time.Hour)}
}

// seedAuthReplica writes one trust, one sealed copy and one audit row for
// tenant (crosstenant_test.go's every-table seed).
func seedAuthReplica(ctx context.Context, st AuthReplica, tenant string, now time.Time) error {
	if err := st.TrustAuthReplicaBox(ctx, tenant, "box-a", AuthReplicaSource, "HUM-1", now); err != nil {
		return err
	}
	if _, err := st.PutAuthReplicaBlob(ctx, tenant, arTestBlob("box-a", now.Add(time.Hour)), AuthReplicaGuard{}); err != nil {
		return err
	}
	return st.AddAuthReplicaAudit(ctx, tenant, AuthReplicaAudit{Kind: "claude", Box: "box-a", Op: "publish", Actor: "box-a",
		Result: "ok", AccountLabel: "acct-0123abcd", At: now})
}

func TestAuthReplicaStore(t *testing.T) {
	for name, st := range vlStores(t) {
		ar, ok := st.(AuthReplica)
		if !ok {
			t.Fatalf("%s: no AuthReplica", name)
		}
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			now := time.Now().UTC().Truncate(time.Second)
			ten := vlTenant(t, st)
			if err := seedAuthReplica(ctx, ar, ten, now); err != nil {
				t.Fatal(err)
			}
			if err := ar.TrustAuthReplicaBox(ctx, ten, "box-b", AuthReplicaReplica, "HUM-1", now); err != nil {
				t.Fatal(err)
			}
			if err := ar.TrustAuthReplicaBox(ctx, ten, "box-c", AuthReplicaSource, "HUM-1", now); !errors.Is(err, ErrConflict) {
				t.Errorf("a second live source: %v", err)
			}
			if err := ar.TrustAuthReplicaBox(ctx, ten, "Box_X", AuthReplicaReplica, "HUM-1", now); !errors.Is(err, ErrAuthReplicaRow) {
				t.Errorf("a bad box: %v", err)
			}
			b, err := ar.GetAuthReplicaBox(ctx, ten, "box-b")
			if err != nil || !b.Live() || b.Role != AuthReplicaReplica || b.TrustedBy != "HUM-1" {
				t.Fatalf("box-b %+v %v", b, err)
			}
			if err := ar.RevokeAuthReplicaBox(ctx, ten, "box-b", "HUM-1", now.Add(time.Second)); err != nil {
				t.Fatal(err)
			}
			if err := ar.RevokeAuthReplicaBox(ctx, ten, "box-b", "HUM-1", now.Add(time.Second)); !errors.Is(err, ErrNotFound) {
				t.Errorf("a second revoke: %v", err)
			}
			if err := ar.RevokeAuthReplicaBox(ctx, ten, "Box_X", "HUM-1", now); !errors.Is(err, ErrAuthReplicaRow) {
				t.Errorf("a bad revoke: %v", err)
			}
			if b, err = ar.GetAuthReplicaBox(ctx, ten, "box-b"); err != nil || b.Live() || b.RevokedBy != "HUM-1" {
				t.Fatalf("revoked box-b %+v %v", b, err)
			}
			if _, err := ar.GetAuthReplicaBox(ctx, ten, "box-z"); !errors.Is(err, ErrNotFound) {
				t.Errorf("never trusted: %v", err)
			}
			if bs, err := ar.ListAuthReplicaBoxes(ctx, ten); err != nil || len(bs) != 2 || bs[0].Box != "box-a" || bs[1].Box != "box-b" {
				t.Fatalf("list %+v %v", bs, err)
			}
			// the sealed copy and its guard
			got, err := ar.GetAuthReplicaBlob(ctx, ten, "claude")
			if err != nil || got.PublishedBy != "box-a" || got.AccountLabel != "acct-0123abcd" || len(got.Recipients) != 1 {
				t.Fatalf("blob %+v %v", got, err)
			}
			old := arTestBlob("box-b", now.Add(30*time.Minute))
			if _, err := ar.PutAuthReplicaBlob(ctx, ten, old, AuthReplicaGuard{Replica: true}); !errors.Is(err, ErrAuthReplicaNotNewer) {
				t.Errorf("a replica's older copy: %v", err)
			}
			newer := arTestBlob("box-b", now.Add(2*time.Hour))
			if _, err := ar.PutAuthReplicaBlob(ctx, ten, newer, AuthReplicaGuard{Replica: true}); err != nil {
				t.Fatal(err)
			}
			if got, _ = ar.GetAuthReplicaBlob(ctx, ten, "claude"); got.PublishedBy != "box-b" {
				t.Errorf("the newer copy did not replace: %+v", got.PublishedBy)
			}
			bad := newer
			bad.Sealed = "plain"
			if _, err := ar.PutAuthReplicaBlob(ctx, ten, bad, AuthReplicaGuard{}); !errors.Is(err, ErrAuthReplicaRow) {
				t.Errorf("an unsealed copy: %v", err)
			}
			other := vlTenant(t, st)
			if _, err := ar.GetAuthReplicaBlob(ctx, other, "claude"); !errors.Is(err, ErrNotFound) {
				t.Errorf("another tenant's copy: %v", err)
			}
			if _, err := ar.PutAuthReplicaBlob(ctx, other, newer, AuthReplicaGuard{Replica: true}); !errors.Is(err, ErrAuthReplicaNoBlob) {
				t.Errorf("a replica's first copy: %v", err)
			}
			// audit
			if err := ar.AddAuthReplicaAudit(ctx, ten, AuthReplicaAudit{Kind: "claude", Box: "box-b", Op: "fetch", Actor: "box-b", Result: "ok", At: now.Add(time.Second)}); err != nil {
				t.Fatal(err)
			}
			if err := ar.AddAuthReplicaAudit(ctx, ten, AuthReplicaAudit{Kind: "claude", Box: "box-b", Op: "steal", Actor: "box-b", Result: "ok", At: now}); !errors.Is(err, ErrAuthReplicaRow) {
				t.Errorf("a bad audit op: %v", err)
			}
			as, err := ar.ListAuthReplicaAudit(ctx, ten, 0)
			if err != nil || len(as) != 2 || as[0].Op != "fetch" {
				t.Fatalf("audit %+v %v", as, err)
			}
			if as, _ = ar.ListAuthReplicaAudit(ctx, ten, 1); len(as) != 1 {
				t.Errorf("limit 1: %d rows", len(as))
			}
			if as, _ = ar.ListAuthReplicaAudit(ctx, other, 0); len(as) != 0 {
				t.Errorf("another tenant's audit: %d rows", len(as))
			}
		})
	}
}

// TestAuthReplicaEnrollStore (SPL-8077, rdb 0392): the desk key a trusted box
// registered reads back, survives a trust renewal, and needs a live trust.
func TestAuthReplicaEnrollStore(t *testing.T) {
	for name, st := range vlStores(t) {
		ar := st.(AuthReplica)
		t.Run(name, func(t *testing.T) {
			ctx, now := context.Background(), time.Now().UTC().Truncate(time.Second)
			ten := vlTenant(t, st)
			pub, _, _ := ed25519.GenerateKey(nil)
			if err := ar.EnrollAuthReplicaBox(ctx, ten, "box-a", arTestRecipient, pub); !errors.Is(err, ErrNotFound) {
				t.Errorf("never trusted: %v", err)
			}
			if err := seedAuthReplica(ctx, ar, ten, now); err != nil {
				t.Fatal(err)
			}
			if b, err := ar.GetAuthReplicaBox(ctx, ten, "box-a"); err != nil || b.DeskRecipient != "" || len(b.DeskPubKey) != 0 {
				t.Fatalf("before: %+v %v", b, err)
			}
			if err := ar.EnrollAuthReplicaBox(ctx, ten, "box-a", "plain", pub); !errors.Is(err, ErrAuthReplicaRow) {
				t.Errorf("a bad recipient: %v", err)
			}
			if err := ar.EnrollAuthReplicaBox(ctx, ten, "box-a", arTestRecipient, pub); err != nil {
				t.Fatal(err)
			}
			if err := ar.TrustAuthReplicaBox(ctx, ten, "box-a", AuthReplicaSource, "HUM-1", now); err != nil {
				t.Fatal(err)
			}
			bs, err := ar.ListAuthReplicaBoxes(ctx, ten)
			if err != nil || len(bs) != 1 || bs[0].DeskRecipient != arTestRecipient || !pub.Equal(bs[0].DeskPubKey) {
				t.Fatalf("after: %+v %v", bs, err)
			}
			if err := ar.AddAuthReplicaAudit(ctx, ten, AuthReplicaAudit{Kind: "claude", Box: "box-a", Op: "enroll", Actor: "box-a", Result: "ok", At: now}); err != nil {
				t.Errorf("the enroll audit row: %v", err)
			}
			if err := ar.RevokeAuthReplicaBox(ctx, ten, "box-a", "HUM-1", now); err != nil {
				t.Fatal(err)
			}
			if err := ar.EnrollAuthReplicaBox(ctx, ten, "box-a", arTestRecipient, pub); !errors.Is(err, ErrNotFound) {
				t.Errorf("revoked: %v", err)
			}
		})
	}
}
