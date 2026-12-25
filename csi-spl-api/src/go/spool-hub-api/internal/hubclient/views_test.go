package hubclient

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

// Spec 209 row C1: the views calls and the search carry the box's token, and
// a refusal is a *HubError with the hub's token.
func TestViewsSessionCalls(t *testing.T) {
	cfg, st, msgID := viewsHubCfg(t)
	ctx := context.Background()
	s, err := New(cfg).ViewsSession(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	out, err := s.SaveView(ctx, SavedViewIn{Name: "D", Q: "deploy"})
	if err != nil || !strings.Contains(string(out), `"sort":"newest"`) {
		t.Fatalf("save: %s %v", out, err)
	}
	vs, err := st.ListViews(ctx, "t1", "box:box-a")
	if err != nil || len(vs) != 1 {
		t.Fatalf("stored for box:box-a: %v %v", vs, err)
	}
	if out, err = s.ListViews(ctx); err != nil || !strings.Contains(string(out), vs[0].ViewID) {
		t.Fatalf("list: %s %v", out, err)
	}
	for _, sort := range []string{"", "relevance"} {
		if out, err = s.Search(ctx, "deploy", sort); err != nil || !strings.Contains(string(out), msgID) {
			t.Fatalf("search %q: %s %v", sort, out, err)
		}
	}
	if err := s.DeleteView(ctx, vs[0].ViewID); err != nil {
		t.Fatal(err)
	}
	var he *HubError
	if err := s.DeleteView(ctx, vs[0].ViewID); !errors.As(err, &he) || he.Token != "not_found" {
		t.Fatalf("delete again: %v, want not_found", err)
	}
}
