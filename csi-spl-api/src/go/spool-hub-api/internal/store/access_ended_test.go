package store

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/auth"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// SPL-9978: a join token minted before its minter's access ended seats no box
// after it. CONTROLS: an end still ahead and a minter with no seat there (an
// operator, a removed member) redeem as before; the refused token stays unused
// and redeems once the end is cleared. An end of exactly now is refused.
func TestRedeemRefusesEndedMinter(t *testing.T) {
	ctx, now := context.Background(), time.Now().UTC().Truncate(time.Microsecond)
	past, future := now.Add(-time.Minute), now.Add(time.Hour)
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, s)
			admitAs(t, s.(Humans), tid, rbac.Admin)
			minter := admitAs(t, s.(Humans), tid, rbac.Admin)
			for _, c := range []struct {
				why, minter string
				until       *time.Time
				want        error
			}{
				{"no end", minter, nil, nil},
				{"end ahead", minter, &future, nil},
				{"ended", minter, &past, ErrJoinTokenRevoked},
				{"ends now", minter, &now, ErrJoinTokenRevoked},
				{"no seat", "HUM-999999999", nil, nil},
			} {
				if err := s.(MemberAccess).SetMemberAccessUntil(ctx, tid, minter, c.until); err != nil {
					t.Fatal(err)
				}
				jt := opJoinToken(tid, uid("vm-")[:12], now)
				jt.CreatedBy = c.minter
				if err := s.(JoinTokens).CreateJoinToken(ctx, jt); err != nil {
					t.Fatal(err)
				}
				got, err := s.(JoinTokens).RedeemJoinToken(ctx, tid, jt.Hash, jt.BoxID, pubkey(), BoxModeDedicated, now)
				if !errors.Is(err, c.want) || (err != nil && got.ConsumedAt != nil) {
					t.Errorf("%s: redeem %v (consumed %v), want %v", c.why, err, got.ConsumedAt, c.want)
				}
				if c.want == nil {
					continue
				}
				if err := s.(MemberAccess).SetMemberAccessUntil(ctx, tid, minter, nil); err != nil {
					t.Fatal(err)
				}
				if _, err := s.(JoinTokens).RedeemJoinToken(ctx, tid, jt.Hash, jt.BoxID, pubkey(), BoxModeDedicated, now); err != nil {
					t.Errorf("%s: redeem after the end is cleared: %v", c.why, err)
				}
			}
		})
	}
}

// A sign-in refused because the access ended names the human to AccessEnded;
// a live seat and a stranger do not.
func TestRegisterNamesEndedAccess(t *testing.T) {
	ctx, now := context.Background(), time.Now().UTC()
	past := now.Add(-time.Minute)
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid, h := newTenant(t, s), s.(Humans)
			admitAs(t, h, tid, rbac.Admin)
			id := auth.Identity{Provider: "google", Subject: uid("s-"), Email: uid("e-") + "@example.com"}
			if err := h.PutInvite(ctx, Invite{TenantID: tid, Email: id.Email, Role: rbac.Admin, InvitedBy: AdmittedOperator,
				ExpiresAt: now.Add(time.Hour)}, now); err != nil {
				t.Fatal(err)
			}
			var told []string
			hooks := AuthHooks{H: h, AccessEnded: func(hum, tenant string) { told = append(told, hum+"@"+tenant) }}
			hum, err := hooks.Register(ctx, id, tid)
			if err != nil {
				t.Fatal(err)
			}
			stranger := auth.Identity{Provider: "google", Subject: uid("x-"), Email: uid("x-") + "@example.com"}
			if _, err := hooks.Register(ctx, stranger, tid); !errors.Is(err, auth.ErrNotAllowed) || len(told) != 0 {
				t.Fatalf("CONTROL stranger: %v, told %v", err, told)
			}
			if err := s.(MemberAccess).SetMemberAccessUntil(ctx, tid, hum, &past); err != nil {
				t.Fatal(err)
			}
			if _, err := hooks.Register(ctx, id, tid); !errors.Is(err, auth.ErrNotAllowed) || len(told) != 1 || told[0] != hum+"@"+tid {
				t.Fatalf("ended: %v, told %v, want %s@%s", err, told, hum, tid)
			}
		})
	}
}
