package hub_test

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"filippo.io/age"
	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/keydesk"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// SPL-7854 (spec 058 "Auth Replicator"): a trusted box fetches the
// workspace's Claude Code sign-in from the hub; the source box publishes it.
// Red controls of the brief:
//   - an untrusted box, a revoked box, another workspace's box and a stale
//     desk key are each refused -> TestAuthReplicaRefusals;
//   - no credential byte in a log line, a response header, an error or a
//     stored row -> TestAuthReplicaNeverLeaks;
//   - only biz_owner and admin trust or revoke -> TestAuthReplicaPermission.

// arSecret is the sign-in content of every test: a marker no other path holds.
const arSecret = "sk-ant-oat01-AUTHREPLICA-SECRET-7854"

// arEnv is an rbac hub whose log goes to logs (nil = none).
func arEnv(t *testing.T, logs io.Writer) *env {
	return rbacEnv(t, func(o *hub.Options) {
		if logs != nil {
			o.Log = zerolog.New(logs).Level(zerolog.DebugLevel)
		}
	})
}

// arBox pins id to tid with a desk identity, written where `spool
// auth-replica fetch` reads it.
func arBox(t *testing.T, e *env, tid, id string) (*box, *age.X25519Identity) {
	t.Helper()
	b := e.box(tid, id)
	e.pin(tid, b)
	desk := enrolDesk(t, e, tid, id)
	writeDesk(t, b, desk)
	return b, desk
}

func writeDesk(t *testing.T, b *box, desk *age.X25519Identity) {
	t.Helper()
	os.MkdirAll(b.cfg.HubDir(), 0o700) //nolint:errcheck
	if err := os.WriteFile(keydesk.IdentityPath(b.cfg.HubDir()), []byte(desk.String()+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
}

// arTrust trusts box as role through the owner route; its code.
func arTrust(t *testing.T, e *env, tid, as, box, role string) (int, map[string]any) {
	t.Helper()
	return call(t, e, tid, http.MethodPut, "/v1/auth-replica/boxes/"+box, as, map[string]any{"role": role})
}

// arSignin is a sign-in directory holding the secret, like a Claude login.
func arSignin(t *testing.T) string {
	t.Helper()
	d := t.TempDir()
	os.MkdirAll(filepath.Join(d, ".claude"), 0o700) //nolint:errcheck
	cred := `{"claudeAiOauth":{"accessToken":"` + arSecret + `","expiresAt":1999999999000}}`
	if err := os.WriteFile(filepath.Join(d, ".claude", ".credentials.json"), []byte(cred), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(d, ".claude.json"), []byte(`{"oauthAccount":{"accountUuid":"u-1"}}`), 0o600); err != nil {
		t.Fatal(err)
	}
	return d
}

func arArgs(b *box, dir string) action.AuthReplicaArgs {
	return action.AuthReplicaArgs{Kind: "claude", Dir: dir, AccountLabel: "acct-0123abcd",
		ExpiresAt: time.Now().Add(8 * time.Hour), Hub: b.c}
}

// arPublish publishes the sign-in from src.
func arPublish(t *testing.T, src *box) action.AuthReplicaPublishResult {
	t.Helper()
	res, err := action.AuthReplicaPublish(context.Background(), src.cfg, arArgs(src, arSignin(t)))
	if err != nil {
		t.Fatalf("publish: %v", err)
	}
	return res
}

// arFetch fetches into a fresh 0700 dir: the dir and the refusal token.
func arFetch(t *testing.T, b *box) (string, string) {
	t.Helper()
	d := filepath.Join(t.TempDir(), "in")
	os.Mkdir(d, 0o700) //nolint:errcheck
	_, err := action.AuthReplicaFetch(context.Background(), b.cfg, arArgs(b, d))
	return d, arToken(err)
}

// arToken is the hub's refusal token of err, "" = none.
func arToken(err error) string {
	var he *hubclient.HubError
	if errors.As(err, &he) {
		return he.Token
	}
	if err != nil {
		return "error: " + err.Error()
	}
	return ""
}

// TestAuthReplicaRoundTrip: the source seals to the trusted replica, the
// replica opens it into the same files, mode 0600; GET shows the copy
// without its ciphertext, and the audit holds publish, fetch and trust.
func TestAuthReplicaRoundTrip(t *testing.T) {
	e := arEnv(t, nil)
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	src, _ := arBox(t, e, tid, "home-box")
	rep, _ := arBox(t, e, tid, "far-box")
	for _, c := range []struct{ box, role string }{{"home-box", "source"}, {"far-box", "replica"}} {
		if code, b := arTrust(t, e, tid, biz, c.box, c.role); code != http.StatusNoContent {
			t.Fatalf("trust %s = %d %v", c.box, code, b)
		}
	}
	if res := arPublish(t, src); res.State != "published" || len(res.SealedTo) != 1 || res.SealedTo[0] != "far-box" || res.Files != 2 {
		t.Fatalf("publish = %+v, want published to far-box, 2 files", res)
	}
	d, tok := arFetch(t, rep)
	if tok != "" {
		t.Fatalf("fetch refused: %s", tok)
	}
	got, err := os.ReadFile(filepath.Join(d, ".claude", ".credentials.json"))
	if err != nil || !strings.Contains(string(got), arSecret) {
		t.Fatalf("the fetched credential is not the published one: %v", err)
	}
	if st, _ := os.Stat(filepath.Join(d, ".claude", ".credentials.json")); st == nil || st.Mode().Perm() != 0o600 {
		t.Errorf("the fetched credential is not mode 0600: %v", st)
	}
	code, view := call(t, e, tid, http.MethodGet, "/v1/auth-replica", biz, nil)
	raw, _ := json.Marshal(view)
	if code != http.StatusOK || strings.Contains(string(raw), "AGE ENCRYPTED") || !strings.Contains(string(raw), `"sealed_to":1`) {
		t.Fatalf("GET = %d %s, want the copy without its ciphertext", code, raw)
	}
	for _, want := range []string{`"op":"publish"`, `"op":"fetch"`, `"op":"trust"`} {
		if !strings.Contains(string(raw), want) {
			t.Errorf("the audit lacks %s: %s", want, raw)
		}
	}
}

// TestAuthReplicaRefusals is the brief's four red controls, and the role
// and shape refusals around them. CONTROL: the same replica fetches once
// trusted, so each refusal is the rule's, not a broken path.
func TestAuthReplicaRefusals(t *testing.T) {
	e := arEnv(t, nil)
	tid, _ := e.tenant()
	other, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	src, _ := arBox(t, e, tid, "home-box")
	rep, _ := arBox(t, e, tid, "far-box")
	stranger, _ := arBox(t, e, tid, "stranger")
	twin, _ := arBox(t, e, other, "far-box") // another workspace's box, same id
	arTrust(t, e, tid, biz, "home-box", "source")
	arTrust(t, e, tid, biz, "far-box", "replica")
	if _, tok := arFetch(t, rep); tok != "no_blob" {
		t.Errorf("fetch before any publish = %q, want no_blob", tok)
	}
	arPublish(t, src)
	if _, tok := arFetch(t, rep); tok != "" {
		t.Fatalf("CONTROL: the trusted replica's fetch = %q, want ok", tok)
	}
	for _, c := range []struct {
		name string
		b    *box
		want string
	}{{"untrusted box", stranger, "untrusted"}, {"another workspace's box", twin, "untrusted"}, {"the source, its own copy", src, "own_copy"}} {
		if _, tok := arFetch(t, c.b); tok != c.want {
			t.Errorf("%s fetch = %q, want %s", c.name, tok, c.want)
		}
	}
	if tok := arPublishAs(t, rep, "acct-0123abcd", time.Now().Add(time.Hour), "older"); tok != "not_newer" {
		t.Errorf("a replica's publish of an older sign-in = %q, want not_newer", tok)
	}
	// stale key: the replica re-joins with a new desk key; the stored copy is not sealed to it
	writeDesk(t, rep, enrolDesk(t, e, tid, "far-box"))
	if _, tok := arFetch(t, rep); tok != "stale_key" {
		t.Errorf("fetch with a re-joined desk key = %q, want stale_key", tok)
	}
	arPublish(t, src) // the source re-seals: the new key opens it
	if _, tok := arFetch(t, rep); tok != "" {
		t.Errorf("CONTROL: fetch after the re-seal = %q, want ok", tok)
	}
	if code, _ := call(t, e, tid, http.MethodDelete, "/v1/auth-replica/boxes/far-box", biz, nil); code != http.StatusNoContent {
		t.Fatalf("revoke = %d", code)
	}
	if _, tok := arFetch(t, rep); tok != "revoked" {
		t.Errorf("fetch after the revoke = %q, want revoked", tok)
	}
	arRouteRefusals(t, e, tid, biz)
}

// arRouteRefusals: the owner routes' own refusals.
func arRouteRefusals(t *testing.T, e *env, tid, biz string) {
	t.Helper()
	for _, c := range []struct {
		method, path string
		body         map[string]any
		code         int
		tok          string
	}{
		{http.MethodPut, "/v1/auth-replica/boxes/far-box", map[string]any{"role": "boss"}, http.StatusBadRequest, "bad_role"},
		{http.MethodPut, "/v1/auth-replica/boxes/nowhere", map[string]any{"role": "replica"}, http.StatusNotFound, "unknown_box"},
		{http.MethodPut, "/v1/auth-replica/boxes/stranger", map[string]any{"role": "source"}, http.StatusConflict, "source_taken"},
		{http.MethodDelete, "/v1/auth-replica/boxes/far-box", nil, http.StatusNotFound, "not_trusted"},
	} {
		if code, b := call(t, e, tid, c.method, c.path, biz, c.body); code != c.code || b["error"] != c.tok {
			t.Errorf("%s %s = %d %v, want %d %s", c.method, c.path, code, b, c.code, c.tok)
		}
	}
}

// TestAuthReplicaRecipientsChanged: a put sealed to a key that is no live
// replica's is refused, so a revoked box's key never gets a new copy.
func TestAuthReplicaRecipientsChanged(t *testing.T) {
	e := arEnv(t, nil)
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	src, _ := arBox(t, e, tid, "home-box")
	arBox(t, e, tid, "far-box")
	arTrust(t, e, tid, biz, "home-box", "source")
	arTrust(t, e, tid, biz, "far-box", "replica")
	foreign, _ := age.GenerateX25519Identity()
	row, _ := json.Marshal(wire.AuthReplicaPut{Kind: "claude", Sealed: store.AuthReplicaArmor + "\nx\n", Recipients: []string{foreign.Recipient().String()},
		AccountLabel: "acct-0123abcd", ExpiresAt: time.Now().Add(time.Hour).UTC().Format(time.RFC3339)})
	if _, err := src.c.Lane(context.Background(), wire.AuthReplicaOpPut, "", row); arToken(err) != "recipients_changed" {
		t.Errorf("put to a foreign key = %q, want recipients_changed", arToken(err))
	}
}

// TestAuthReplicaPermission: only admin and biz_owner trust, revoke and read.
func TestAuthReplicaPermission(t *testing.T) {
	e := arEnv(t, nil)
	tid, _ := e.tenant()
	arBox(t, e, tid, "far-box")
	for _, r := range rbac.Defaults {
		as := seat(t, e, tid, r.ID)
		want := http.StatusForbidden
		if r.ID == rbac.Admin || r.ID == rbac.BizOwner {
			want = http.StatusOK
		}
		if code, _ := call(t, e, tid, http.MethodGet, "/v1/auth-replica", as, nil); code != want {
			t.Errorf("%s GET = %d, want %d", r.ID, code, want)
		}
		if want == http.StatusForbidden {
			if code, _ := arTrust(t, e, tid, as, "far-box", "replica"); code != http.StatusForbidden {
				t.Errorf("%s PUT = %d, want 403", r.ID, code)
			}
		}
	}
}

// TestAuthReplicaNeverLeaks: after a publish, a fetch and every refusal, no
// hub log line, owner-route body or header, lane error or stored row holds a
// byte of the sign-in. CONTROL: the fetched file holds it (the search would
// see it), and the log saw the fetch (the log is captured).
func TestAuthReplicaNeverLeaks(t *testing.T) {
	logs := &syncBuf{}
	e := arEnv(t, logs)
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	src, _ := arBox(t, e, tid, "home-box")
	rep, _ := arBox(t, e, tid, "far-box")
	stranger, _ := arBox(t, e, tid, "stranger")
	arTrust(t, e, tid, biz, "home-box", "source")
	arTrust(t, e, tid, biz, "far-box", "replica")
	arPublish(t, src)
	d, tok := arFetch(t, rep)
	got, _ := os.ReadFile(filepath.Join(d, ".claude", ".credentials.json"))
	if tok != "" || !strings.Contains(string(got), arSecret) {
		t.Fatalf("CONTROL: the replica did not get the sign-in (%q)", tok)
	}
	_, refused := action.AuthReplicaFetch(context.Background(), stranger.cfg, arArgs(stranger, d))
	if refused == nil || strings.Contains(refused.Error(), arSecret) || strings.Contains(refused.Error(), "AGE ENCRYPTED") {
		t.Errorf("a refusal error carries the sign-in or its ciphertext: %v", refused)
	}
	if !logs.contains("auth_replica.fetch") {
		t.Fatal("CONTROL: the hub log never saw the fetch: it captures nothing")
	}
	for _, needle := range []string{arSecret, "AGE ENCRYPTED"} {
		if logs.contains(needle) {
			t.Errorf("the hub log holds %q", needle)
		}
	}
	arRouteNeverLeaks(t, e, tid, biz)
	storeHolds(t, e, tid, "far-box", arSecret)
}

// arRouteNeverLeaks reads every owner route raw: body and headers.
func arRouteNeverLeaks(t *testing.T, e *env, tid, biz string) {
	t.Helper()
	for _, c := range []struct{ method, path, body string }{
		{http.MethodGet, "/v1/auth-replica", ""},
		{http.MethodPut, "/v1/auth-replica/boxes/far-box", `{"role":"boss"}`},
		{http.MethodDelete, "/v1/auth-replica/boxes/nowhere", ""},
	} {
		req, _ := http.NewRequest(c.method, e.url(tid)+c.path, bytes.NewReader([]byte(c.body)))
		req.Header.Set(memberHeader, biz)
		resp, err := e.client.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		raw, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		hdr, _ := json.Marshal(resp.Header)
		for _, needle := range []string{arSecret, "AGE ENCRYPTED"} {
			if bytes.Contains(raw, []byte(needle)) || bytes.Contains(hdr, []byte(needle)) {
				t.Errorf("%s %s answers %q in its body or headers", c.method, c.path, needle)
			}
		}
	}
}

// arEnroll registers b's desk key; the state or the refusal token.
func arEnroll(b *box) string {
	res, err := action.AuthReplicaEnroll(context.Background(), b.cfg, action.AuthReplicaArgs{Kind: "claude", Hub: b.c})
	if err != nil {
		return arToken(err)
	}
	return res.State
}

// TestAuthReplicaEnroll (SPL-8077): a shared box, whose join sent no desk
// key, enrolls its own and then fetches. CONTROL: before that the publisher
// has nobody to seal to. A box nobody trusts, a revoked one and one re-pinned
// since are refused or no longer sealed to; the pin's own column, which the
// sign-in relay picks its box by, stays empty.
func TestAuthReplicaEnroll(t *testing.T) {
	e := arEnv(t, nil)
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	src, _ := arBox(t, e, tid, "home-box")
	rep := e.box(tid, "far-box") // shared: pinned, no desk key on the pin
	e.pin(tid, rep)
	if got := arEnroll(rep); got != "untrusted" {
		t.Errorf("enroll of an untrusted box = %q, want untrusted", got)
	}
	arTrust(t, e, tid, biz, "home-box", "source")
	arTrust(t, e, tid, biz, "far-box", "replica")
	if res := arPublish(t, src); res.State != "no_replicas" || len(res.Unenrolled) != 1 {
		t.Fatalf("CONTROL: publish before the enroll = %+v, want no_replicas, far-box unenrolled", res)
	}
	if got := arEnroll(rep); got != "enrolled" {
		t.Fatalf("enroll = %q, want enrolled", got)
	}
	if got := arEnroll(rep); got != "unchanged" {
		t.Errorf("a second enroll = %q, want unchanged", got)
	}
	if x, err := e.st.(store.PinX25519).PinBoxX25519(context.Background(), tid, "far-box"); err != nil || x != "" {
		t.Errorf("the pin's desk key = %q %v, want none", x, err)
	}
	if res := arPublish(t, src); res.State != "published" || len(res.SealedTo) != 1 {
		t.Fatalf("publish after the enroll = %+v", res)
	}
	d, tok := arFetch(t, rep)
	if tok != "" {
		t.Fatalf("fetch after the enroll refused: %s", tok)
	}
	if got, err := os.ReadFile(filepath.Join(d, ".claude", ".credentials.json")); err != nil || !strings.Contains(string(got), arSecret) {
		t.Fatalf("the fetched credential is not the published one: %v", err)
	}
	// re-pinned to another key: the old enrollment no longer counts
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := e.st.PutPin(context.Background(), tid, "far-box", pub, true, time.Now().Add(time.Minute), time.Now()); err != nil {
		t.Fatal(err)
	}
	if res := arPublish(t, src); res.State != "no_replicas" {
		t.Errorf("publish after far-box was re-pinned = %+v, want no_replicas", res)
	}
}

// TestAuthReplicaEnrollRevoked: a revoked box registers nothing.
func TestAuthReplicaEnrollRevoked(t *testing.T) {
	e := arEnv(t, nil)
	tid, _ := e.tenant()
	biz := seat(t, e, tid, rbac.BizOwner)
	rep := e.box(tid, "far-box")
	e.pin(tid, rep)
	arTrust(t, e, tid, biz, "far-box", "replica")
	if code, _ := call(t, e, tid, http.MethodDelete, "/v1/auth-replica/boxes/far-box", biz, nil); code != http.StatusNoContent {
		t.Fatalf("revoke = %d", code)
	}
	if got := arEnroll(rep); got != "revoked" {
		t.Errorf("enroll of a revoked box = %q, want revoked", got)
	}
}
