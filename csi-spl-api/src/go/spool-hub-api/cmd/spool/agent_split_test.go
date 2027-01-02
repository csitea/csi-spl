package main

import (
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/sign"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/testkit"
)

// splitHub is a real hub on a memory store with tenant t1 and box-a pinned;
// cfg is box-a's hub-mode config.
func splitHub(t *testing.T) (*store.Memory, *config.Config) {
	t.Helper()
	ctx, st := context.Background(), store.NewMemory()
	rootPub, _, _ := ed25519.GenerateKey(nil)
	if err := st.CreateTenant(ctx, store.Tenant{ID: "t1", RootPubKey: rootPub}); err != nil {
		t.Fatal(err)
	}
	srv, err := hub.New(hub.Options{Store: st, Blob: blob.Dir{Root: t.TempDir()}, Log: zerolog.Nop(),
		TenantHostPattern: "{tenant}.hub.test", HelloSkew: 300 * time.Second, HelloTimeout: 2 * time.Second,
		UploadTokenTTL: time.Hour, QueueTTL: 24 * time.Hour, QueueMaxPerBox: 100, Version: "test"})
	if err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(srv.Handler())
	t.Cleanup(func() { srv.Shutdown(); ts.Close() })
	cfg := testkit.NewConfig(t)
	pubB64, err := sign.GenerateKey(cfg.KeysDir, "box-a", false)
	if err != nil {
		t.Fatal(err)
	}
	pub, _ := base64.StdEncoding.DecodeString(strings.TrimSpace(pubB64))
	if err := st.PutPin(ctx, "t1", "box-a", pub, true, time.Now(), time.Now()); err != nil {
		t.Fatal(err)
	}
	cfg.HubURL, cfg.BoxID, cfg.Tenant, cfg.SubmitSocket = ts.URL, "box-a", "t1", "off"
	return st, cfg
}

// SPL-10431: `spool agent-split get --kind` against the real hub prints the
// saved row as do_spl_agent_split_show --kind prints it, "default" (exit 4)
// for a kind the workspace has not saved, and a member's change at the next
// read. RED CONTROL: on origin/master the hub has no route, so the first
// read is exit 3 and the test fails.
func TestAgentSplitGetKind(t *testing.T) {
	st, cfg := splitHub(t)
	get := func(args ...string) (int, string, string) {
		return capture(t, "", func() int { return cmdAgentSplit(cfg, append([]string{"get"}, args...)) })
	}
	if rc, out, errOut := get("--kind", "hard"); rc != 4 || out != "default\n" {
		t.Fatalf("not saved: rc %d out %q err %q, want 4 default", rc, out, errOut)
	}
	save := func(w map[string]int, backup string) {
		t.Helper()
		if err := st.SetSplitKinds(context.Background(), "t1", store.SplitKindPatch{By: "HUM-1",
			Set: []store.SplitKind{{Kind: "complex_coding", Weights: w, Backup: backup}}}, time.Now()); err != nil {
			t.Fatal(err)
		}
	}
	save(map[string]int{"claude": 80, "mistral": 20}, "grok")
	if rc, out, errOut := get("--kind", "complex_coding"); rc != 0 || out != "claude=80 grok=0 agy=0 qwen=0 mistral=20 codex=0 backup=grok\n" {
		t.Fatalf("saved: rc %d out %q err %q", rc, out, errOut)
	}
	save(map[string]int{"claude": 40, "grok": 60}, "agy")
	if rc, out, _ := get("--kind", "hard"); rc != 0 || out != "claude=40 grok=60 agy=0 qwen=0 mistral=0 codex=0 backup=agy\n" {
		t.Fatalf("a member's change at the next read: rc %d out %q", rc, out)
	}
	if rc, out, _ := get(); rc != 0 || !strings.Contains(out, `"kind":"complex_coding"`) || !strings.Contains(out, `"set":true`) {
		t.Fatalf("all kinds: rc %d out %q", rc, out)
	}
	for _, a := range [][]string{{"--kind", "nope"}} {
		if rc, _, _ := get(a...); rc != 1 {
			t.Errorf("%v: rc %d, want 1", a, rc)
		}
	}
	if rc, _, _ := capture(t, "", func() int { return cmdAgentSplit(cfg, nil) }); rc != 1 {
		t.Errorf("no sub-verb: rc %d, want 1", rc)
	}
}

// A row the line cannot carry is refused whole (exit 1, nothing printed):
// a share on a vendor with no column, a sum other than 100, a backup that is
// no vendor. A hub without the route and no hub mode are off (3).
func TestAgentSplitGetRefusesAndOff(t *testing.T) {
	for _, body := range []string{
		`{"kinds":[{"kind":"tests","weights":{"claude":90,"gone":10},"backup":"agy","set":true}]}`,
		`{"kinds":[{"kind":"tests","weights":{"claude":90},"backup":"agy","set":true}]}`,
		`{"kinds":[{"kind":"tests","weights":{"claude":100},"backup":"x; rm","set":true}]}`,
	} {
		h := newScriptHub(t, nil, func(w http.ResponseWriter, r *http.Request) {
			if r.Method != http.MethodGet || r.URL.Path != "/v1/boxes/box-a/agent-split" {
				http.NotFound(w, r)
				return
			}
			io.WriteString(w, body) //nolint:errcheck
		})
		cfg := hubCfg(t, h.URL)
		if rc, out, errOut := capture(t, "", func() int { return cmdAgentSplit(cfg, []string{"get", "--kind", "tests"}) }); rc != 1 || out != "" || !strings.Contains(errOut, "refused") {
			t.Errorf("%s: rc %d out %q err %q, want 1, nothing printed", body, rc, out, errOut)
		}
	}
	cfg := hubCfg(t, newScriptHub(t, nil, nil).URL)
	if rc, _, errOut := capture(t, "", func() int { return cmdAgentSplit(cfg, []string{"get", "--kind", "tests"}) }); rc != 3 || !strings.Contains(errOut, "no agent-split route (404)") {
		t.Fatalf("a hub without the route: rc %d %q, want 3", rc, errOut)
	}
	if rc, _, _ := capture(t, "", func() int { return cmdAgentSplit(testkit.NewConfig(t), []string{"get"}) }); rc != 3 {
		t.Fatalf("no hub mode: rc %d, want 3", rc)
	}
}
