package action

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"filippo.io/age"
	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/keydesk"
	"github.com/csitea/csi-spl/spool-hub-api/internal/sign"
	"github.com/csitea/csi-spl/spool-hub-api/internal/testkit"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// SPL-7854: the Auth Replicator's box side against a fake hub: publish
// seals to the listed replicas and stores ciphertext only; fetch opens it
// with the desk identity and writes 0600 files; every refusal before a byte
// is written. The test bytes are synthetic, never a real sign-in.

// arHub answers the three auth replica lane ops; it keeps the last put.
type arHub struct {
	url      string
	mu       sync.Mutex
	rc       wire.AuthReplicaRecipients
	put      wire.AuthReplicaPut
	copy     wire.AuthReplicaSealedCopy
	enrolled string // the recipient of the last enroll
	fail     string // a lane op answered with a refusal
	bad      string // a lane op answered with junk
}

func (h *arHub) answer(f wire.Frame) wire.Frame {
	h.mu.Lock()
	defer h.mu.Unlock()
	if f.Type != wire.TLane {
		return wire.Frame{Type: wire.TError, Error: "unexpected_frame"}
	}
	if f.LaneOp == h.fail {
		return wire.Frame{Type: wire.TError, MsgID: f.MsgID, Error: "not_trusted", Status: http.StatusForbidden}
	}
	var v any
	switch f.LaneOp {
	case wire.AuthReplicaOpRecipients:
		v = h.rc
	case wire.AuthReplicaOpPut:
		_ = json.Unmarshal(f.Lane, &h.put)
		v = map[string]string{"kind": h.put.Kind, "published_at": "2026-12-15T11:00:00Z"}
	case wire.AuthReplicaOpGet:
		v = h.copy
	case wire.AuthReplicaOpEnroll:
		var in wire.AuthReplicaEnroll
		_ = json.Unmarshal(f.Lane, &in)
		h.enrolled = in.Recipient
		v = map[string]string{"state": "enrolled"}
	}
	raw, _ := json.Marshal(v)
	if f.LaneOp == h.bad {
		raw = json.RawMessage(`{"kind":"Other!"}`)
	}
	return wire.Frame{Type: wire.TLane, MsgID: f.MsgID, Lane: raw}
}

func newARHub(t *testing.T) *arHub {
	t.Helper()
	h := &arHub{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{InsecureSkipVerify: true})
		if err != nil {
			return
		}
		defer conn.CloseNow() //nolint:errcheck
		ctx := r.Context()
		if wsjson.Write(ctx, conn, wire.Frame{Type: wire.TChallenge, Nonce: "nonce-nonce-nonce"}) != nil {
			return
		}
		var hello wire.Frame
		if wsjson.Read(ctx, conn, &hello) != nil {
			return
		}
		if wsjson.Write(ctx, conn, wire.Frame{Type: wire.TWelcome, BoxID: hello.BoxID, UploadToken: "tok",
			Features:             []string{wire.FeatureRecordOnly},
			UploadTokenExpiresAt: time.Now().Add(time.Hour).UTC().Format(time.RFC3339)}) != nil {
			return
		}
		for {
			var f wire.Frame
			if wsjson.Read(ctx, conn, &f) != nil {
				return
			}
			if wsjson.Write(ctx, conn, h.answer(f)) != nil {
				return
			}
		}
	}))
	t.Cleanup(srv.Close)
	h.url = srv.URL
	return h
}

func arCfg(t *testing.T, h *arHub) *config.Config {
	t.Helper()
	cfg := testkit.NewConfig(t)
	if _, err := sign.GenerateKey(cfg.KeysDir, "box-a", false); err != nil {
		t.Fatal(err)
	}
	cfg.HubURL, cfg.BoxID, cfg.Tenant, cfg.SubmitSocket = h.url, "box-a", "t1", "off"
	return cfg
}

// arDesk writes a desk identity for cfg (mode perm) and returns it.
func arDesk(t *testing.T, cfg *config.Config, perm os.FileMode) *age.X25519Identity {
	t.Helper()
	id, err := age.GenerateX25519Identity()
	if err != nil {
		t.Fatal(err)
	}
	p := keydesk.IdentityPath(cfg.HubDir())
	if err := os.MkdirAll(filepath.Dir(p), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p, []byte(id.String()+"\n"), perm); err != nil {
		t.Fatal(err)
	}
	return id
}

// arSrc is a sign-in directory of synthetic files.
func arSrc(t *testing.T) string {
	t.Helper()
	d := t.TempDir()
	if err := os.WriteFile(filepath.Join(d, "a.json"), []byte(`{"x":1}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(d, "sub"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(d, "sub", "b"), []byte("bee"), 0o600); err != nil {
		t.Fatal(err)
	}
	return d
}

func arDir(t *testing.T) string {
	t.Helper()
	d := filepath.Join(t.TempDir(), "out")
	if err := os.Mkdir(d, 0o700); err != nil {
		t.Fatal(err)
	}
	return d
}

func TestAuthReplicaRoundTrip(t *testing.T) {
	h := newARHub(t)
	cfg := arCfg(t, h)
	id := arDesk(t, cfg, 0o600)
	h.rc = wire.AuthReplicaRecipients{Kind: "claude", Recipients: []wire.AuthReplicaRecipient{{Box: "box-b", Recipient: id.Recipient().String()}}, Unenrolled: []string{"box-c"}}
	ctx := context.Background()
	exp := time.Date(2026, 12, 16, 0, 0, 0, 0, time.UTC)
	pub, err := AuthReplicaPublish(ctx, cfg, AuthReplicaArgs{Kind: "claude", Dir: arSrc(t), AccountLabel: "acct-0123abcd", ExpiresAt: exp})
	if err != nil {
		t.Fatal(err)
	}
	if pub.State != "published" || pub.Files != 2 || len(pub.SealedTo) != 1 || pub.SealedTo[0] != "box-b" || pub.Unenrolled[0] != "box-c" || pub.PublishedAt == "" {
		t.Fatalf("publish %+v", pub)
	}
	if strings.Contains(h.put.Sealed, "bee") || !strings.Contains(h.put.Sealed, "AGE ENCRYPTED") || h.put.ExpiresAt != "2026-12-16T00:00:00Z" {
		t.Fatalf("the hub got a put that is not sealed ciphertext: %+v", h.put.ExpiresAt)
	}
	h.copy = wire.AuthReplicaSealedCopy{Kind: "claude", Sealed: h.put.Sealed, AccountLabel: "acct-0123abcd", ExpiresAt: h.put.ExpiresAt, PublishedAt: "p"}
	out := arDir(t)
	got, err := AuthReplicaFetch(ctx, cfg, AuthReplicaArgs{Kind: "claude", Dir: out})
	if err != nil {
		t.Fatal(err)
	}
	if strings.Join(got.Files, ",") != "a.json,sub/b" || got.AccountLabel != "acct-0123abcd" {
		t.Fatalf("fetch %+v", got)
	}
	st, err := os.Stat(filepath.Join(out, "sub", "b"))
	if err != nil || st.Mode().Perm() != 0o600 {
		t.Fatalf("fetched file mode %v err %v", st, err)
	}
	if b, _ := os.ReadFile(filepath.Join(out, "sub", "b")); string(b) != "bee" {
		t.Fatalf("fetched content differs")
	}
	// no replica: nothing is sealed or sent
	h.rc.Recipients = nil
	h.put = wire.AuthReplicaPut{}
	pub, err = AuthReplicaPublish(ctx, cfg, AuthReplicaArgs{Kind: "claude", Dir: arSrc(t), AccountLabel: "acct-0123abcd", ExpiresAt: exp})
	if err != nil || pub.State != "no_replicas" || h.put.Sealed != "" {
		t.Fatalf("no replicas: %+v %v", pub, err)
	}
}

// SPL-9953: box-m is trusted with the Claude sign-in and not on the list, so
// the copy of another kind is not sealed to it and its key does not open it.
func TestAuthReplicaPublishOnlyListedBoxes(t *testing.T) {
	h := newARHub(t)
	cfg := arCfg(t, h)
	listed, err := age.GenerateX25519Identity()
	if err != nil {
		t.Fatal(err)
	}
	member, err := age.GenerateX25519Identity()
	if err != nil {
		t.Fatal(err)
	}
	h.rc = wire.AuthReplicaRecipients{Kind: "github", Recipients: []wire.AuthReplicaRecipient{
		{Box: "box-m", Recipient: member.Recipient().String()}, {Box: "box-b", Recipient: listed.Recipient().String()}}}
	for _, c := range []struct {
		name  string
		boxes []string
		state string // "" = refused
		to    string
	}{
		{"no list: every trusted box, as before", nil, "published", "box-m,box-b"},
		{"the listed box only", []string{"box-b"}, "published", "box-b"},
		{"a listed box the hub does not trust is not sealed to", []string{"box-b", "box-x"}, "published", "box-b"},
		{"a prefix of a name is another box", []string{"box"}, "no_replicas", ""},
		{"an empty list = nobody", []string{}, "", ""},
		{"an empty name = nobody", []string{""}, "", ""},
	} {
		h.put = wire.AuthReplicaPut{}
		pub, err := AuthReplicaPublish(context.Background(), cfg, AuthReplicaArgs{Kind: "github", Dir: arSrc(t),
			AccountLabel: "acct-0123abcd", ExpiresAt: time.Now().Add(time.Hour), Boxes: c.boxes})
		if (err != nil) != (c.state == "") || (err == nil && pub.State != c.state) || strings.Join(pub.SealedTo, ",") != c.to {
			t.Errorf("%s: %+v %v", c.name, pub, err)
		}
		if (h.put.Sealed != "") != (c.state == "published") {
			t.Errorf("%s: a copy reached the hub: %v", c.name, h.put.Sealed != "")
		}
		if c.to != "box-b" {
			continue
		}
		if _, err := openAuthReplica(listed, h.put.Sealed); err != nil {
			t.Errorf("%s: the listed box cannot open its copy: %v", c.name, err)
		}
		if _, err := openAuthReplica(member, h.put.Sealed); err == nil {
			t.Errorf("%s: the member's box opened the copy", c.name)
		}
	}
}

func TestAuthReplicaRefusals(t *testing.T) {
	ctx := context.Background()
	exp := time.Now().Add(time.Hour)
	h := newARHub(t)
	cfg := arCfg(t, h)
	id := arDesk(t, cfg, 0o600)
	good := []wire.AuthReplicaRecipient{{Box: "box-b", Recipient: id.Recipient().String()}}
	h.rc = wire.AuthReplicaRecipients{Kind: "claude", Recipients: good}
	ok := AuthReplicaArgs{Kind: "claude", Dir: arSrc(t), AccountLabel: "acct-0123abcd", ExpiresAt: exp}

	noHub := *cfg
	noHub.HubURL = ""
	if _, err := AuthReplicaPublish(ctx, &noHub, ok); err == nil {
		t.Error("publish without a hub")
	}
	bad := ok
	// a malformed kind token: "other" matches ^[a-z][a-z0-9-]{0,15}$ (SPL-8611)
	for _, k := range []string{"Other!", "9x", "a" + strings.Repeat("b", 16)} {
		bad.Kind = k
		if _, err := AuthReplicaRecipients(ctx, cfg, bad); err == nil {
			t.Errorf("a malformed kind %q", k)
		}
	}
	bad = ok
	bad.AccountLabel = "x"
	if _, err := AuthReplicaPublish(ctx, cfg, bad); err == nil {
		t.Error("a bad account label")
	}
	bad = ok
	bad.Dir = ""
	if _, err := AuthReplicaPublish(ctx, cfg, bad); err == nil {
		t.Error("no dir")
	}
	bad.Dir = t.TempDir()
	if _, err := AuthReplicaPublish(ctx, cfg, bad); err == nil {
		t.Error("an empty dir")
	}
	big := t.TempDir()
	if err := os.WriteFile(filepath.Join(big, "big"), make([]byte, AuthReplicaBundleMax), 0o600); err != nil {
		t.Fatal(err)
	}
	bad.Dir = big
	if _, err := AuthReplicaPublish(ctx, cfg, bad); err == nil {
		t.Error("a bundle over the cap")
	}
	lnk := arSrc(t)
	if err := os.Symlink("/dev/null", filepath.Join(lnk, "l")); err != nil {
		t.Fatal(err)
	}
	bad.Dir = lnk
	if _, err := AuthReplicaPublish(ctx, cfg, bad); err == nil {
		t.Error("a symlink in the dir")
	}
	h.rc.Recipients = []wire.AuthReplicaRecipient{{Box: "box-b", Recipient: "nope"}}
	if _, err := AuthReplicaPublish(ctx, cfg, ok); err == nil {
		t.Error("a bad recipient")
	}
	h.rc.Recipients = good
	for _, op := range []string{wire.AuthReplicaOpRecipients, wire.AuthReplicaOpPut} {
		h.fail = op
		if _, err := AuthReplicaPublish(ctx, cfg, ok); err == nil {
			t.Errorf("hub refused %s", op)
		}
		h.fail = ""
		h.bad = op
		if _, err := AuthReplicaPublish(ctx, cfg, ok); err == nil {
			t.Errorf("hub junk on %s", op)
		}
		h.bad = ""
	}

	// fetch refusals
	out := arDir(t)
	open := t.TempDir()
	if err := os.Chmod(open, 0o755); err != nil {
		t.Fatal(err)
	}
	if _, err := AuthReplicaFetch(ctx, cfg, AuthReplicaArgs{Kind: "claude", Dir: open}); err == nil {
		t.Error("a dir not 0700")
	}
	if _, err := AuthReplicaFetch(ctx, &noHub, AuthReplicaArgs{Kind: "claude", Dir: out}); err == nil {
		t.Error("fetch without a hub")
	}
	if _, err := AuthReplicaPublish(ctx, cfg, ok); err != nil {
		t.Fatal(err)
	}
	h.copy = wire.AuthReplicaSealedCopy{Kind: "claude", Sealed: h.put.Sealed}
	h.fail = wire.AuthReplicaOpGet
	if _, err := AuthReplicaFetch(ctx, cfg, AuthReplicaArgs{Kind: "claude", Dir: out}); err == nil {
		t.Error("hub refused the get")
	}
	h.fail, h.bad = "", wire.AuthReplicaOpGet
	if _, err := AuthReplicaFetch(ctx, cfg, AuthReplicaArgs{Kind: "claude", Dir: out}); err == nil {
		t.Error("hub junk on the get")
	}
	h.bad = ""
	// stale key: the copy is sealed to another identity
	other := newARHub(t)
	ocfg := arCfg(t, other)
	arDesk(t, ocfg, 0o600)
	ocfg.HubURL = h.url
	if _, err := AuthReplicaFetch(ctx, ocfg, AuthReplicaArgs{Kind: "claude", Dir: out}); err == nil || !strings.Contains(err.Error(), "stale_key") {
		t.Errorf("stale key: %v", err)
	}
	// desk identity refusals
	ncfg := arCfg(t, h)
	if _, err := AuthReplicaFetch(ctx, ncfg, AuthReplicaArgs{Kind: "claude", Dir: out}); err == nil {
		t.Error("no desk identity")
	}
	arDesk(t, ncfg, 0o644)
	if _, err := AuthReplicaFetch(ctx, ncfg, AuthReplicaArgs{Kind: "claude", Dir: out}); err == nil {
		t.Error("a desk identity not 0600")
	}
	if err := os.WriteFile(keydesk.IdentityPath(ncfg.HubDir()), []byte("junk"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(keydesk.IdentityPath(ncfg.HubDir()), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := AuthReplicaFetch(ctx, ncfg, AuthReplicaArgs{Kind: "claude", Dir: out}); err == nil {
		t.Error("a desk identity that does not parse")
	}
	// a sealed copy that is not a bundle, or of another kind
	for _, plain := range []string{`junk`, `{"v":1,"kind":"9x","files":{"a":"YQ=="}}`} {
		s, _, err := sealAuthReplica([]byte(plain), good)
		if err != nil {
			t.Fatal(err)
		}
		h.copy.Sealed = s
		if _, err := AuthReplicaFetch(ctx, cfg, AuthReplicaArgs{Kind: "claude", Dir: out}); err == nil {
			t.Errorf("sealed %q", plain)
		}
	}
}

func TestWriteAuthReplicaRefusesEscapes(t *testing.T) {
	for _, n := range []string{"", ".", "..", "../x", "/abs"} {
		if _, err := writeAuthReplica(t.TempDir(), map[string][]byte{n: []byte("x")}); err == nil {
			t.Errorf("%q was written", n)
		}
	}
}

// TestAuthReplicaEnroll: the first enroll makes the desk key 0600 and sends
// its public half; the next sends the same one; a key others can read is
// refused before any call.
func TestAuthReplicaEnroll(t *testing.T) {
	h := newARHub(t)
	cfg := arCfg(t, h)
	path := keydesk.IdentityPath(cfg.HubDir())
	os.Remove(path) //nolint:errcheck
	run := func() (AuthReplicaEnrollResult, error) {
		return AuthReplicaEnroll(context.Background(), cfg, AuthReplicaArgs{Kind: "claude"})
	}
	res, err := run()
	if err != nil || res.State != "enrolled" {
		t.Fatalf("enroll = %+v %v", res, err)
	}
	id, err := keydesk.LoadOrCreateIdentity(path)
	if err != nil || h.enrolled != id.Recipient().String() {
		t.Fatalf("the hub got another recipient than the desk's: %v", err)
	}
	h.enrolled = ""
	if _, err = run(); err != nil || h.enrolled != id.Recipient().String() {
		t.Errorf("the second enroll sent another key: %v", err)
	}
	h.bad = wire.AuthReplicaOpEnroll
	if _, err = run(); err == nil {
		t.Error("a junk answer passed")
	}
	h.bad, h.fail = "", wire.AuthReplicaOpEnroll
	if _, err = run(); err == nil {
		t.Error("a refusal passed")
	}
	h.fail, h.enrolled = "", ""
	if err := os.Chmod(path, 0o660); err != nil { // #nosec G302 -- the case under test
		t.Fatal(err)
	}
	if _, err = run(); err == nil || h.enrolled != "" {
		t.Errorf("a group readable key was used: %v", err)
	}
}
