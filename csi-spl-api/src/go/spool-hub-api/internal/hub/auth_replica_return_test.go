package hub_test

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// The return path (SPL-7854, owner HUM-10 poll 884e6c2e Q1 = B, msg
// 57d3813f): a replica whose own claude renewed the sign-in publishes it
// back, sealed to every other trusted box, the source included. The rules,
// one test each:
//   - a replica's newer copy of the same account reaches the source
//     -> TestAuthReplicaReturnPath;
//   - a replica never stores an older copy (not_newer), another account
//     (other_account), or a first copy (no_blob), and re-seals at the same
//     expiry only its own copy; the source never stores an older copy of
//     the same account, and switches the account only with a sign-in claim
//     like any box (SPL-8158, auth_replica_newest_test.go) -> TestAuthReplicaReturnRules;
//   - a box's fetch of its own copy is own_copy -> TestAuthReplicaReturnPath;
//   - two boxes publishing at once leave the newer copy stored, and every
//     other box opens it -> TestAuthReplicaConcurrentPublish (c-003 7fe1f8d9).

// arSigninWith is a sign-in directory whose token carries marker.
func arSigninWith(t *testing.T, marker string) string {
	t.Helper()
	d := t.TempDir()
	os.MkdirAll(filepath.Join(d, ".claude"), 0o700) //nolint:errcheck
	cred := `{"claudeAiOauth":{"accessToken":"` + arSecret + "-" + marker + `"}}`
	if err := os.WriteFile(filepath.Join(d, ".claude", ".credentials.json"), []byte(cred), 0o600); err != nil {
		t.Fatal(err)
	}
	return d
}

// arPublishAs publishes marker's sign-in from b as label, expiring at exp;
// the refusal token ("" = stored).
func arPublishAs(t *testing.T, b *box, label string, exp time.Time, marker string) string {
	t.Helper()
	_, err := action.AuthReplicaPublish(context.Background(), b.cfg, action.AuthReplicaArgs{
		Kind: "claude", Dir: arSigninWith(t, marker), AccountLabel: label, ExpiresAt: exp, Hub: b.c})
	return arToken(err)
}

// arFetched fetches into a fresh dir: the marker of the token it holds, and
// the refusal token.
func arFetched(t *testing.T, b *box) (string, string) {
	t.Helper()
	d, tok := arFetch(t, b)
	if tok != "" {
		return "", tok
	}
	raw, _ := os.ReadFile(filepath.Join(d, ".claude", ".credentials.json"))
	s := string(raw)
	i := strings.Index(s, arSecret+"-")
	if i < 0 {
		return "?", ""
	}
	s = s[i+len(arSecret)+1:]
	return s[:strings.IndexByte(s, '"')], ""
}

// arThree is a workspace with a trusted source and two trusted replicas.
func arThree(t *testing.T) (e *env, src, rep, rep2 *box) {
	t.Helper()
	e = arEnv(t, nil)
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	src, _ = arBox(t, e, tid, "home-box")
	rep, _ = arBox(t, e, tid, "far-box")
	rep2, _ = arBox(t, e, tid, "third-box")
	arTrust(t, e, tid, biz, "home-box", "source")
	arTrust(t, e, tid, biz, "far-box", "replica")
	arTrust(t, e, tid, biz, "third-box", "replica")
	return e, src, rep, rep2
}

// TestAuthReplicaReturnPath: the source publishes, a replica renews and
// publishes back, the source and the other replica take the renewal; each
// box's fetch of its own copy is own_copy.
func TestAuthReplicaReturnPath(t *testing.T) {
	_, src, rep, rep2 := arThree(t)
	now := time.Now()
	if tok := arPublishAs(t, src, "acct-0123abcd", now.Add(8*time.Hour), "from-source"); tok != "" {
		t.Fatalf("the source's publish = %q", tok)
	}
	if m, tok := arFetched(t, rep); tok != "" || m != "from-source" {
		t.Fatalf("CONTROL: the replica's fetch = %q %q, want from-source", m, tok)
	}
	if tok := arPublishAs(t, rep, "acct-0123abcd", now.Add(9*time.Hour), "renewed-on-replica"); tok != "" {
		t.Fatalf("a replica's newer copy of the same account = %q, want stored", tok)
	}
	for name, b := range map[string]*box{"the source": src, "the other replica": rep2} {
		if m, tok := arFetched(t, b); tok != "" || m != "renewed-on-replica" {
			t.Errorf("%s fetches %q %q, want the replica's renewal", name, m, tok)
		}
	}
	if _, tok := arFetched(t, rep); tok != "own_copy" {
		t.Errorf("the publishing replica's own fetch = %q, want own_copy", tok)
	}
}

// TestAuthReplicaReturnRules: what a replica and the source may store.
func TestAuthReplicaReturnRules(t *testing.T) {
	_, src, rep, _ := arThree(t)
	now := time.Now()
	if tok := arPublishAs(t, rep, "acct-0123abcd", now.Add(8*time.Hour), "first"); tok != "no_blob" {
		t.Errorf("a replica's publish before any source copy = %q, want no_blob", tok)
	}
	arPublishAs(t, src, "acct-0123abcd", now.Add(8*time.Hour), "s1")
	for _, c := range []struct {
		name, label, want string
		exp               time.Duration
	}{
		{"a replica's older copy", "acct-0123abcd", "not_newer", 7 * time.Hour},
		{"a replica's newer copy of another account", "acct-ffffffff", "other_account", 9 * time.Hour},
		{"the source's older copy of the same account", "acct-0123abcd", "not_newer", 6 * time.Hour},
		{"the source's copy of another account with no sign-in claim (SPL-8158)", "acct-ffffffff", "other_account", 9 * time.Hour},
	} {
		b := rep
		if strings.HasPrefix(c.name, "the source") {
			b = src
		}
		if tok := arPublishAs(t, b, c.label, now.Add(c.exp), "x"); tok != c.want {
			t.Errorf("%s = %q, want %q", c.name, tok, c.want)
		}
	}
	// the owner's own switch on the source is a sign-in claim (SPL-8158)
	if _, tok := arSignInAs(t, src, "acct-ffffffff", now.Add(5*time.Hour), now, 1, "switch"); tok != "" {
		t.Fatalf("the source's sign-in of another account = %q, want stored", tok)
	}
	// an equal expiry re-seals (a new replica joined): never refused as older
	if tok := arPublishAs(t, src, "acct-ffffffff", now.Add(5*time.Hour), "reseal"); tok != "" {
		t.Errorf("the source's re-seal at the same expiry = %q, want stored", tok)
	}
	// a replica re-seals only the copy it published itself: no other box holds it
	if tok := arPublishAs(t, rep, "acct-ffffffff", now.Add(5*time.Hour), "x"); tok != "not_newer" {
		t.Errorf("a replica's copy at the source's expiry = %q, want not_newer", tok)
	}
	arPublishAs(t, rep, "acct-ffffffff", now.Add(6*time.Hour), "rep-renewal")
	if tok := arPublishAs(t, rep, "acct-ffffffff", now.Add(6*time.Hour), "rep-reseal"); tok != "" {
		t.Errorf("a replica's re-seal of its own copy at the same expiry = %q, want stored", tok)
	}
}

// TestAuthReplicaConcurrentPublish (c-003 7fe1f8d9): the source and a
// replica publish the same account at once, 10 rounds, each with a later
// pair of expiries; every round leaves the newer copy stored and the other
// replica opens it: no loss, whichever lands first.
func TestAuthReplicaConcurrentPublish(t *testing.T) {
	_, src, rep, rep2 := arThree(t)
	base := time.Now().Add(time.Hour)
	arPublishAs(t, src, "acct-0123abcd", base, "seed")
	for i := 1; i <= 10; i++ {
		older, newer := base.Add(time.Duration(2*i)*time.Minute), base.Add(time.Duration(2*i+1)*time.Minute)
		a, b := src, rep // the newer side alternates between the source and the replica
		if i%2 == 0 {
			a, b = rep, src
		}
		var wg sync.WaitGroup
		toks := make([]string, 2)
		wg.Add(2)
		go func() { defer wg.Done(); toks[0] = arPublishAs(t, a, "acct-0123abcd", older, "older") }()
		go func() { defer wg.Done(); toks[1] = arPublishAs(t, b, "acct-0123abcd", newer, "newer") }()
		wg.Wait()
		if toks[1] != "" || (toks[0] != "" && toks[0] != "not_newer") {
			t.Fatalf("round %d: the older publish = %q, the newer = %q; want the newer stored", i, toks[0], toks[1])
		}
		if m, tok := arFetched(t, rep2); tok != "" || m != "newer" {
			t.Fatalf("round %d: the other replica fetches %q %q, want newer (a lost renewal)", i, m, tok)
		}
	}
}
