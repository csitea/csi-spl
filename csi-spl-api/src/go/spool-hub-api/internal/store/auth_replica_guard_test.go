package store

import (
	"context"
	"errors"
	"sync"
	"testing"
	"time"
)

// TestAuthReplicaGuardNewestWins (SPL-8158): the guard's rules, one row
// each; every row also checks the generation and sign-in time stored.
func TestAuthReplicaGuardNewestWins(t *testing.T) {
	now := time.Date(2026, 12, 16, 12, 0, 0, 0, time.UTC)
	stored := &AuthReplicaBlob{AccountLabel: "acct-aaaaaaaa", ExpiresAt: now.Add(4 * time.Hour), PublishedBy: "box-a",
		SigninGen: 3, SignedInAt: now.Add(-2 * time.Hour)}
	claim := func(at time.Duration, base int64) *AuthReplicaSignIn {
		return &AuthReplicaSignIn{At: now.Add(at), BaseGen: base}
	}
	for _, c := range []struct {
		name    string
		old     *AuthReplicaBlob
		replica bool
		label   string
		exp     time.Duration
		in      *AuthReplicaSignIn
		want    error
		gen     int64
		at      time.Time
	}{
		{"first copy, the source's renewal", nil, false, "acct-aaaaaaaa", 8, nil, nil, 1, now},
		{"first copy, a replica's renewal", nil, true, "acct-aaaaaaaa", 8, nil, ErrAuthReplicaNoBlob, 0, time.Time{}},
		{"first copy, a replica's sign-in", nil, true, "acct-aaaaaaaa", 8, claim(-time.Minute, 0), nil, 1, now.Add(-time.Minute)},
		{"renewal, same account, later", stored, true, "acct-aaaaaaaa", 5, nil, nil, 3, stored.SignedInAt},
		{"renewal, same account, equal, other box", stored, true, "acct-aaaaaaaa", 4, nil, ErrAuthReplicaNotNewer, 0, time.Time{}},
		{"renewal, same account, equal, the source", stored, false, "acct-aaaaaaaa", 4, nil, nil, 3, stored.SignedInAt},
		{"renewal, same account, older, the source", stored, false, "acct-aaaaaaaa", 3, nil, ErrAuthReplicaNotNewer, 0, time.Time{}},
		{"renewal, other account, the source", stored, false, "acct-bbbbbbbb", 9, nil, ErrAuthReplicaOtherAccount, 0, time.Time{}},
		{"renewal, other account, a replica", stored, true, "acct-bbbbbbbb", 9, nil, ErrAuthReplicaOtherAccount, 0, time.Time{}},
		{"sign-in on the stored generation", stored, true, "acct-bbbbbbbb", 1, claim(-time.Minute, 3), nil, 4, now.Add(-time.Minute)},
		{"sign-in on an old generation, earlier", stored, true, "acct-bbbbbbbb", 9, claim(-3*time.Hour, 2), ErrAuthReplicaStaleSignIn, 0, time.Time{}},
		{"sign-in on an old generation, within the skew", stored, true, "acct-bbbbbbbb", 9, claim(-2*time.Hour+9*time.Minute, 2), ErrAuthReplicaStaleSignIn, 0, time.Time{}},
		{"sign-in on an old generation, clearly later", stored, true, "acct-bbbbbbbb", 9, claim(-time.Hour, 2), nil, 4, now.Add(-time.Hour)},
		{"sign-in ahead of the hub within the skew", stored, true, "acct-bbbbbbbb", 9, claim(5*time.Minute, 3), nil, 4, now},
		{"sign-in ahead of the hub beyond the skew, old generation", stored, true, "acct-bbbbbbbb", 9, claim(time.Hour, 2), ErrAuthReplicaSignInFuture, 0, time.Time{}},
		{"sign-in ahead of the hub beyond the skew, stored generation", stored, true, "acct-bbbbbbbb", 9, claim(time.Hour, 3), nil, 4, now},
		{"sign-in of the same account, older token", stored, false, "acct-aaaaaaaa", 1, claim(0, 3), nil, 4, now},
	} {
		b := AuthReplicaBlob{AccountLabel: c.label, ExpiresAt: now.Add(c.exp * time.Hour), PublishedBy: "box-b", PublishedAt: now, SignIn: c.in}
		var old *AuthReplicaBlob
		if c.old != nil {
			o := *c.old
			old = &o
		}
		err := AuthReplicaGuard{Replica: c.replica, Now: now}.Check(old, &b)
		if !errors.Is(err, c.want) || (err == nil) != (c.want == nil) {
			t.Errorf("%s: %v, want %v", c.name, err, c.want)
			continue
		}
		if err == nil && (b.SigninGen != c.gen || !b.SignedInAt.Equal(c.at)) {
			t.Errorf("%s: stored gen %d at %s, want gen %d at %s", c.name, b.SigninGen, b.SignedInAt, c.gen, c.at)
		}
	}
}

// TestAuthReplicaFirstSignInRace (SPL-8158): with no stored copy yet, two
// boxes' sign-ins land at once, 10 rounds on a fresh workspace each; on
// Memory and Postgres exactly one is stored as generation 1 and the other is
// stale_signin (the Postgres insert is ON CONFLICT DO NOTHING, then the
// loser checks again against the winner's row).
func TestAuthReplicaFirstSignInRace(t *testing.T) {
	for name, st := range vlStores(t) {
		ar := st.(AuthReplica)
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			now := time.Now().UTC().Truncate(time.Second)
			for i := 0; i < 10; i++ {
				ten := vlTenant(t, st)
				errs := make([]error, 2)
				var wg sync.WaitGroup
				for j, box := range []string{"box-a", "box-b"} {
					wg.Add(1)
					go func() {
						defer wg.Done()
						b := arTestBlob(box, now.Add(8*time.Hour))
						b.AccountLabel = []string{"acct-aaaaaaaa", "acct-bbbbbbbb"}[j]
						b.SignIn = &AuthReplicaSignIn{At: now}
						_, errs[j] = ar.PutAuthReplicaBlob(ctx, ten, b, AuthReplicaGuard{Replica: true, Now: now})
					}()
				}
				wg.Wait()
				ok, stale := 0, 0
				for _, err := range errs {
					switch {
					case err == nil:
						ok++
					case errors.Is(err, ErrAuthReplicaStaleSignIn):
						stale++
					default:
						t.Fatalf("round %d: %v", i, err)
					}
				}
				got, err := ar.GetAuthReplicaBlob(ctx, ten, "claude")
				if ok != 1 || stale != 1 || err != nil || got.SigninGen != 1 {
					t.Fatalf("round %d: stored %d, stale %d, gen %d (%v); want one stored as generation 1", i, ok, stale, got.SigninGen, err)
				}
			}
		})
	}
}
