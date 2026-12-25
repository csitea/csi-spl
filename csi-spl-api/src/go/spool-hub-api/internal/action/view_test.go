package action

import (
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"errors"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/sign"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// viewsHubCfg is a real hub (memory store, no browser door) holding one
// message, and the config of its box box-a. The message id is the third value.
func viewsHubCfg(t *testing.T) (*config.Config, *store.Memory, string) {
	t.Helper()
	ctx, st, now := context.Background(), store.NewMemory(), time.Now().UTC()
	rootPub, _, _ := ed25519.GenerateKey(nil)
	if err := st.CreateTenant(ctx, store.Tenant{ID: "t1", RootPubKey: rootPub}); err != nil {
		t.Fatal(err)
	}
	srv, err := hub.New(hub.Options{Store: st, Blob: blob.Dir{Root: t.TempDir()}, Log: zerolog.Nop(), ViewDoor: hub.ViewDoorOff,
		TenantHostPattern: "{tenant}.localhost", HelloSkew: 300 * time.Second, HelloTimeout: 2 * time.Second,
		UploadTokenTTL: time.Hour, QueueTTL: 24 * time.Hour, QueueMaxPerBox: 100, Version: "test"})
	if err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(srv.Handler())
	t.Cleanup(func() { srv.Shutdown(); ts.Close() })
	root := t.TempDir()
	keys := filepath.Join(root, "keys")
	pubB64, err := sign.GenerateKey(keys, "box-a", false)
	if err != nil {
		t.Fatal(err)
	}
	pub, _ := base64.StdEncoding.DecodeString(strings.TrimSpace(pubB64))
	if err := st.PutPin(ctx, "t1", "box-a", pub, true, now, now); err != nil {
		t.Fatal(err)
	}
	m := store.Message{TenantID: "t1", MsgID: uid.New(), TaskID: uid.New(), Channel: "general", TS: now, FromBox: "box-a", FromID: "c-101",
		ToBox: "box-b", ToID: "HUM-2", Kind: "note", Body: "deploy failed", Files: []byte("[]"), Msg: []byte(`{"v":1}`),
		EnvSig: "sig", Env: []byte("env"), ReceivedAt: now, ExpiresAt: now.Add(24 * time.Hour)}
	if _, err := st.InsertMessage(ctx, m); err != nil {
		t.Fatal(err)
	}
	return &config.Config{SpoolRoot: filepath.Join(root, "spool"), KeysDir: keys, PinsDir: filepath.Join(root, "spool", "pins"),
		BoxID: "box-a", Tenant: "t1", HubURL: strings.Replace(ts.URL, "127.0.0.1", "t1.localhost", 1), SubmitSocket: "off"}, st, m.MsgID
}

// Spec 209 row C1 (SPL-8764): the four ops of View on this box's views.
func TestViewOps(t *testing.T) {
	cfg, st, msgID := viewsHubCfg(t)
	ctx := context.Background()
	person := uid.New()
	if _, err := st.CreateView(ctx, "t1", "HUM-2", store.SavedView{ViewID: person, Name: "Mine", Q: "deploy", Sort: "newest"}, time.Now()); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		in         ViewArgs
		want, fail string // part of the answer, or of the error
	}{
		{ViewArgs{Op: "save", Name: "Deploys", Q: "deploy", Types: "message"}, `"types":"message"`, ""},
		{ViewArgs{Op: "save", Name: "deploys", Q: "deploy"}, "", "view_name_taken"},
		{ViewArgs{Op: "list", Hub: hubclient.New(cfg)}, `"name":"Deploys"`, ""},
		{ViewArgs{Op: "run", View: "DEPLOYS"}, msgID, ""},
		{ViewArgs{Op: "run", View: person}, "", "not_found"},
		{ViewArgs{Op: "delete", View: "Mine"}, "", "not_found"},
		{ViewArgs{Op: "delete", View: "deploys"}, `"deleted":"`, ""},
		{ViewArgs{Op: "list"}, `{"views":[]}`, ""},
		{ViewArgs{Op: "save", Name: " ", Q: "x"}, "", "needs a name"},
		{ViewArgs{Op: "delete"}, "", "needs the view's name or id"},
		{ViewArgs{Op: "drop"}, "", "op must be"},
	} {
		out, err := View(ctx, cfg, c.in)
		if c.fail != "" {
			if err == nil || !strings.Contains(err.Error(), c.fail) {
				t.Errorf("%+v: %s %v, want an error with %q", c.in, out, err, c.fail)
			}
			continue
		}
		if err != nil || !strings.Contains(string(out), c.want) {
			t.Errorf("%+v: %s %v, want %q", c.in, out, err, c.want)
		}
	}
	if _, err := View(ctx, &config.Config{}, ViewArgs{Op: "list"}); err == nil || !strings.Contains(err.Error(), "hub mode") {
		t.Errorf("no hub: %v", err)
	}
	if _, err := View(ctx, sgCfg("http://127.0.0.1:1"), ViewArgs{Op: "list"}); err == nil {
		t.Error("a dead hub answered")
	}
	var he *hubclient.HubError
	if _, err := View(ctx, cfg, ViewArgs{Op: "run", View: "gone"}); !errors.As(err, &he) || he.Status != 404 {
		t.Errorf("an unknown view: %v, want a 404 HubError", err)
	}
}

// The kinds join the line as the web UI joins them; an OR goes in brackets,
// so type: stays at the top level.
func TestViewLine(t *testing.T) {
	for _, c := range [][3]string{
		{"deploy", "", "deploy"},
		{"deploy", "message,topic", "type:message,topic deploy"},
		{"a OR b", "message", "type:message (a OR b)"},
		{"a OR b", "", "a OR b"},
		{"ORder TOR x", "message", "type:message ORder TOR x"},
	} {
		if got := viewLine(hubclient.SavedView{Q: c[0], Types: c[1]}); got != c[2] {
			t.Errorf("viewLine(%q, %q) = %q, want %q", c[0], c[1], got, c[2])
		}
	}
}

// Only the closed search door gets the plain words; any other error, and
// none, pass as they are.
func TestSearchRefusal(t *testing.T) {
	v := hubclient.SavedView{Name: "D", Q: "deploy"}
	door := &hubclient.HubError{Token: "view_door", Status: 401}
	if err := searchRefusal(v, door); !errors.Is(err, door) || !strings.Contains(err.Error(), "not an agent yet") {
		t.Errorf("the door: %v", err)
	}
	other := &hubclient.HubError{Token: "rate_limited", Status: 429}
	if err := searchRefusal(v, other); err != error(other) {
		t.Errorf("another refusal: %v", err)
	}
	if err := searchRefusal(v, nil); err != nil {
		t.Errorf("no error: %v", err)
	}
}
