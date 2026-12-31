package store

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"slices"
	"testing"
	"time"
)

// SeatsOfBox (spec 199 2.3, SPL-7152) in Memory and, with a DSN, on Postgres:
// each desk that must not count differs from ws-a's in one thing. RED CONTROL:
// each condition of the read left out lets its desk in.
func TestSeatsOfBox(t *testing.T) {
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx, now := context.Background(), time.Now().UTC().Truncate(time.Microsecond)
			raw := make([]byte, 4)
			rand.Read(raw) //nolint:errcheck
			sfx := hex.EncodeToString(raw)
			box, since := "box-"+sfx, now.Add(-CapPresenceTTL)
			desk := func(ws, box string, hello time.Time, agents ...string) string {
				t.Helper()
				id := ws + "-" + sfx
				if err := st.CreateTenant(ctx, Tenant{ID: id, RootPubKey: pubkey()}); err != nil {
					t.Fatal(err)
				}
				if err := errors.Join(st.PutPin(ctx, id, box, pubkey(), false, now, now), st.SetRoster(ctx, id, box, agents, now),
					st.TouchBox(ctx, id, box, hello)); err != nil {
					t.Fatal(err)
				}
				return id
			}
			a := desk("ws-a", box, since, "c-502", "c-501")
			b := desk("ws-b", box, now, "c-501")
			desk("ws-c", "x-"+box, now, "c-503")
			desk("ws-d", box, since.Add(-time.Second), "c-504")
			gone := desk("ws-e", box, now, "c-505")
			arch := desk("ws-f", box, now, "c-506")
			ded := desk("ws-g", "x-"+box, now, "c-507")
			jt := JoinToken{Hash: hex.EncodeToString(append(make([]byte, 28), raw...)), TenantID: ded, CreatedBy: "HUM-1", CreatedAt: now, ExpiresAt: now.Add(time.Hour)}
			js := st.(JoinTokens)
			if err := errors.Join(st.RevokePin(ctx, gone, box, now.Add(time.Second), now),
				st.(OperatorWorkspaces).SetWorkspaceState(ctx, arch, true, true, now), js.CreateJoinToken(ctx, jt)); err != nil {
				t.Fatal(err)
			}
			if _, err := js.RedeemJoinToken(ctx, ded, jt.Hash, box, pubkey(), BoxModeDedicated, now); err != nil {
				t.Fatal(err)
			}
			if err := errors.Join(st.SetRoster(ctx, ded, box, []string{"c-507"}, now), st.TouchBox(ctx, ded, box, now)); err != nil {
				t.Fatal(err)
			}
			want := []BoxSeat{{a, "c-501"}, {a, "c-502"}, {b, "c-501"}}
			got, err := st.(BoxSeats).SeatsOfBox(ctx, box, since)
			if err != nil || !slices.Equal(got, want) {
				t.Errorf("got %v (%v), want %v", got, err, want)
			}
			// A retired agent leaves its box's roster.
			if err := st.SetRoster(ctx, a, box, []string{"c-502"}, now); err != nil {
				t.Fatal(err)
			}
			if got, err := st.(BoxSeats).SeatsOfBox(ctx, box, since); err != nil || !slices.Equal(got, []BoxSeat{{a, "c-502"}, {b, "c-501"}}) {
				t.Errorf("after c-501 left ws-a: %v %v", got, err)
			}
		})
	}
}
