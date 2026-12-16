package hub_test

import (
	"context"
	"sync"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
)

// The newest login wins (SPL-8158, spec 058 "Auth Replicator" section 2.6;
// owner HUM-10 t1 45c362c9 msgs 928986ac, f444589e, form e35ddebb answer
// 6e8417bd): a human sign-in on ANY trusted box, with ANY account, spreads
// to every other trusted box; a stale copy never wins. One test each:
//   - an account switch on a replica (not the source) spreads, and a
//     renewal of the new account keeps its generation -> TestAuthReplicaSignInSpreads;
//   - an older or stale copy never wins: a renewal of the old account, a
//     claim based on an old generation, such a claim from a fast clock
//     -> TestAuthReplicaStaleNeverWins;
//   - a box that signed in while it could not reach the hub wins only by a
//     sign-in time clearly later than the stored one -> TestAuthReplicaOfflineSignIn;
//   - two sign-ins at once: exactly one wins, every box opens the same one
//     -> TestAuthReplicaConcurrentSignIns;
//   - a sign-in at an equal (or earlier) expiry still wins: sign-ins are
//     ordered by generation, never by expiry -> TestAuthReplicaSignInEqualExpiry.

// arSignInAs publishes marker's sign-in from b as a sign-in claim (at, base
// generation); the stored generation and the refusal token ("" = stored).
func arSignInAs(t *testing.T, b *box, label string, exp, at time.Time, base int64, marker string) (int64, string) {
	t.Helper()
	res, err := action.AuthReplicaPublish(context.Background(), b.cfg, action.AuthReplicaArgs{
		Kind: "claude", Dir: arSigninWith(t, marker), AccountLabel: label, ExpiresAt: exp,
		SignedInAt: at, BaseGen: base, Hub: b.c})
	return res.SigninGen, arToken(err)
}

// arGen is the stored copy's sign-in generation, as b reads it.
func arGen(t *testing.T, b *box) int64 {
	t.Helper()
	rc, err := action.AuthReplicaRecipients(context.Background(), b.cfg, action.AuthReplicaArgs{Kind: "claude", Hub: b.c})
	if err != nil {
		t.Fatalf("recipients: %v", err)
	}
	return rc.SigninGen
}

// TestAuthReplicaSignInSpreads: the source publishes account A; the owner
// signs in with account B on a replica; the source and the other replica
// take B; a renewal of B keeps generation 2.
func TestAuthReplicaSignInSpreads(t *testing.T) {
	_, src, rep, rep2 := arThree(t)
	now := time.Now()
	if tok := arPublishAs(t, src, "acct-0123abcd", now.Add(8*time.Hour), "a-on-source"); tok != "" {
		t.Fatalf("the source's first copy = %q", tok)
	}
	if g := arGen(t, rep); g != 1 {
		t.Fatalf("the first copy's generation = %d, want 1", g)
	}
	// CONTROL: without a sign-in claim the replica's other account is refused
	if tok := arPublishAs(t, rep, "acct-ffffffff", now.Add(9*time.Hour), "b-renewal"); tok != "other_account" {
		t.Fatalf("CONTROL: a replica's other account with no sign-in = %q, want other_account", tok)
	}
	gen, tok := arSignInAs(t, rep, "acct-ffffffff", now.Add(8*time.Hour), now, 1, "b-signed-in-on-replica")
	if tok != "" || gen != 2 {
		t.Fatalf("an account switch signed in on a replica = gen %d %q, want gen 2 stored", gen, tok)
	}
	for name, b := range map[string]*box{"the source": src, "the other replica": rep2} {
		if m, tok := arFetched(t, b); tok != "" || m != "b-signed-in-on-replica" {
			t.Errorf("%s fetches %q %q, want the replica's sign-in", name, m, tok)
		}
	}
	if tok := arPublishAs(t, src, "acct-ffffffff", now.Add(16*time.Hour), "b-renewed-on-source"); tok != "" {
		t.Fatalf("the source's renewal of the new account = %q, want stored", tok)
	}
	if g := arGen(t, rep2); g != 2 {
		t.Errorf("a renewal moved the generation to %d, want 2 kept", g)
	}
}

// TestAuthReplicaStaleNeverWins: after the owner's switch to B, a box that
// still holds A never puts A back.
func TestAuthReplicaStaleNeverWins(t *testing.T) {
	_, src, rep, rep2 := arThree(t)
	now := time.Now()
	arPublishAs(t, src, "acct-0123abcd", now.Add(8*time.Hour), "a")
	if _, tok := arSignInAs(t, rep, "acct-ffffffff", now.Add(8*time.Hour), now, 1, "b"); tok != "" {
		t.Fatalf("the switch to B = %q", tok)
	}
	for _, c := range []struct {
		name, want string
		put        func() string
	}{
		{"a renewal of A, later expiry, from the source", "other_account", func() string {
			return arPublishAs(t, src, "acct-0123abcd", now.Add(30*time.Hour), "stale-a")
		}},
		{"a renewal of A, later expiry, from a replica", "other_account", func() string {
			return arPublishAs(t, rep2, "acct-0123abcd", now.Add(30*time.Hour), "stale-a")
		}},
		{"a sign-in of A based on generation 1, at the same time", "stale_signin", func() string {
			_, tok := arSignInAs(t, rep2, "acct-0123abcd", now.Add(30*time.Hour), now, 1, "stale-a")
			return tok
		}},
		{"a sign-in of A based on generation 1, a day older", "stale_signin", func() string {
			_, tok := arSignInAs(t, src, "acct-0123abcd", now.Add(30*time.Hour), now.Add(-24*time.Hour), 1, "stale-a")
			return tok
		}},
		{"a sign-in of A based on generation 1 from a clock 2 h ahead", "signin_future", func() string {
			_, tok := arSignInAs(t, src, "acct-0123abcd", now.Add(30*time.Hour), now.Add(2*time.Hour), 1, "stale-a")
			return tok
		}},
	} {
		if tok := c.put(); tok != c.want {
			t.Errorf("%s = %q, want %q", c.name, tok, c.want)
		}
	}
	if m, tok := arFetched(t, src); tok != "" || m != "b" {
		t.Errorf("the source fetches %q %q after the stale tries, want B kept", m, tok)
	}
}

// TestAuthReplicaOfflineSignIn: a box that could not reach the hub saw
// generation 1 last. Its sign-in, made after the stored one by more than
// the skew, wins; one made within the skew does not (the stored one landed
// first and the clocks cannot tell them apart).
func TestAuthReplicaOfflineSignIn(t *testing.T) {
	_, src, rep, rep2 := arThree(t)
	now := time.Now()
	arPublishAs(t, src, "acct-0123abcd", now.Add(8*time.Hour), "a")
	if _, tok := arSignInAs(t, rep, "acct-ffffffff", now.Add(8*time.Hour), now.Add(-3*time.Hour), 1, "b"); tok != "" {
		t.Fatalf("the switch to B 3 h ago = %q", tok)
	}
	if _, tok := arSignInAs(t, rep2, "acct-0000aaaa", now.Add(8*time.Hour), now.Add(-3*time.Hour+5*time.Minute), 1, "c-near"); tok != "stale_signin" {
		t.Errorf("an offline sign-in 5 min after the stored one (within the skew) = %q, want stale_signin", tok)
	}
	gen, tok := arSignInAs(t, rep2, "acct-0000aaaa", now.Add(8*time.Hour), now.Add(-time.Hour), 1, "c-offline")
	if tok != "" || gen != 3 {
		t.Fatalf("an offline sign-in 2 h after the stored one = gen %d %q, want gen 3 stored", gen, tok)
	}
	if m, tok := arFetched(t, rep); tok != "" || m != "c-offline" {
		t.Errorf("the replica fetches %q %q, want the offline sign-in", m, tok)
	}
}

// TestAuthReplicaConcurrentSignIns: in each of 10 rounds two boxes sign in
// with different accounts at once, both based on the generation they read;
// exactly one is stored, the other is stale_signin, and the third box opens
// the winner. Then the loser's box opens it too.
func TestAuthReplicaConcurrentSignIns(t *testing.T) {
	_, src, rep, rep2 := arThree(t)
	now := time.Now()
	arPublishAs(t, src, "acct-0123abcd", now.Add(8*time.Hour), "seed")
	for i := 1; i <= 10; i++ {
		base := arGen(t, rep2)
		var wg sync.WaitGroup
		toks := make([]string, 2)
		marks := []string{"src-signin", "rep-signin"}
		wg.Add(2)
		go func() {
			defer wg.Done()
			_, toks[0] = arSignInAs(t, src, "acct-aaaa0001", now.Add(8*time.Hour), time.Now(), base, marks[0])
		}()
		go func() {
			defer wg.Done()
			_, toks[1] = arSignInAs(t, rep, "acct-bbbb0002", now.Add(8*time.Hour), time.Now(), base, marks[1])
		}()
		wg.Wait()
		won := -1
		switch {
		case toks[0] == "" && toks[1] == "stale_signin":
			won = 0
		case toks[1] == "" && toks[0] == "stale_signin":
			won = 1
		default:
			t.Fatalf("round %d: the two sign-ins = %q %q, want exactly one stored and one stale_signin", i, toks[0], toks[1])
		}
		if g := arGen(t, rep2); g != base+1 {
			t.Fatalf("round %d: generation %d, want %d", i, g, base+1)
		}
		if m, tok := arFetched(t, rep2); tok != "" || m != marks[won] {
			t.Fatalf("round %d: the third box fetches %q %q, want %s", i, m, tok, marks[won])
		}
		loser := []*box{src, rep}[1-won]
		if m, tok := arFetched(t, loser); tok != "" || m != marks[won] {
			t.Fatalf("round %d: the losing box fetches %q %q, want the winner %s", i, m, tok, marks[won])
		}
	}
}

// TestAuthReplicaSignInEqualExpiry: a sign-in is ordered by generation,
// not by expiry: one whose token expires at the stored expiry, or earlier,
// still wins; a renewal at an equal expiry from another box does not.
func TestAuthReplicaSignInEqualExpiry(t *testing.T) {
	_, src, rep, rep2 := arThree(t)
	now := time.Now()
	exp := now.Add(8 * time.Hour)
	arPublishAs(t, src, "acct-0123abcd", exp, "a")
	if tok := arPublishAs(t, rep, "acct-0123abcd", exp, "a-equal"); tok != "not_newer" {
		t.Errorf("CONTROL: a replica's renewal at the stored expiry = %q, want not_newer", tok)
	}
	if _, tok := arSignInAs(t, rep, "acct-ffffffff", exp, now, 1, "b-equal"); tok != "" {
		t.Errorf("a sign-in at the stored expiry = %q, want stored", tok)
	}
	if _, tok := arSignInAs(t, rep2, "acct-0123abcd", exp.Add(-time.Hour), now, 2, "a-again-earlier"); tok != "" {
		t.Errorf("a sign-in back to A expiring earlier = %q, want stored (the owner's newest login)", tok)
	}
	if m, tok := arFetched(t, src); tok != "" || m != "a-again-earlier" {
		t.Errorf("the source fetches %q %q, want the newest sign-in", m, tok)
	}
}
