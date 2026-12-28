package main

import (
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"net/http/httptest"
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
	"github.com/csitea/csi-spl/spool-hub-api/internal/testkit"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 209 row C1 (SPL-8764): `spool view` against the real hub (memory
// store) through this box's own token. Every id and name here is invented.
//
// RED CONTROL: the hub answering an agent token with a person's list
// (viewsCaller's owner = "HUM-2") makes TestViewPersonsViewIsNotFound fail.

// viewHub is a real hub on http://t1.localhost, and the config of its box box-a.
func viewHub(t *testing.T, door string) (*config.Config, *store.Memory) {
	t.Helper()
	ctx, st := context.Background(), store.NewMemory()
	rootPub, _, _ := ed25519.GenerateKey(nil)
	if err := st.CreateTenant(ctx, store.Tenant{ID: "t1", RootPubKey: rootPub}); err != nil {
		t.Fatal(err)
	}
	srv, err := hub.New(hub.Options{Store: st, Blob: blob.Dir{Root: t.TempDir()}, Log: zerolog.Nop(), ViewDoor: door,
		TenantHostPattern: "{tenant}.localhost", HelloSkew: 300 * time.Second, HelloTimeout: 2 * time.Second,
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
	cfg.HubURL, cfg.BoxID, cfg.Tenant, cfg.SubmitSocket = strings.Replace(ts.URL, "127.0.0.1", "t1.localhost", 1), "box-a", "t1", "off"
	return cfg, st
}

// spoolView runs `spool view args` and answers its exit code, its one JSON
// answer and its stderr.
func spoolView(t *testing.T, cfg *config.Config, args ...string) (int, map[string]any, string) {
	t.Helper()
	rc, out, errOut := capture(t, "", func() int { return runBoxCmd(cfg, "view", args) })
	res := map[string]any{}
	if rc == 0 {
		if err := json.Unmarshal([]byte(out), &res); err != nil {
			t.Fatalf("view %v: stdout is not one JSON object: %q", args, out)
		}
	}
	return rc, res, errOut
}

func viewNames(t *testing.T, cfg *config.Config) string {
	t.Helper()
	rc, out, errOut := spoolView(t, cfg, "list")
	if rc != 0 {
		t.Fatalf("list: rc %d %q", rc, errOut)
	}
	var names []string
	for _, v := range out["views"].([]any) {
		names = append(names, v.(map[string]any)["name"].(string))
	}
	return strings.Join(names, "|")
}

// putViewMsg stores one channel message of t1.
func putViewMsg(t *testing.T, st *store.Memory, body string) string {
	t.Helper()
	now := time.Now().UTC()
	m := store.Message{TenantID: "t1", MsgID: uid.New(), TaskID: uid.New(), Channel: "general", TS: now, FromBox: "box-a", FromID: "c-101",
		ToBox: "box-b", ToID: "HUM-2", Kind: "note", Body: body, Files: []byte("[]"), Msg: []byte(`{"v":1}`), EnvSig: "sig",
		Env: []byte("env-" + body), ReceivedAt: now, ExpiresAt: now.Add(24 * time.Hour)}
	if _, err := st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	return m.MsgID
}

// Save, list, run and delete through the box's token; run answers byte for
// byte what the search answers this box for that line, kinds and sort included.
func TestViewSaveListRunDelete(t *testing.T) {
	cfg, st := viewHub(t, hub.ViewDoorOff)
	hit := putViewMsg(t, st, "deploy failed on the test box")
	miss := putViewMsg(t, st, "lunch at noon")
	rc, out, errOut := spoolView(t, cfg, "save", "--name", "Q4 Déploys", "--q", "deploy OR nosuchword", "--types", "message", "--sort", "relevance")
	if rc != 0 {
		t.Fatalf("save: rc %d %q", rc, errOut)
	}
	v := out["view"].(map[string]any)
	id := v["view_id"].(string)
	if v["types"] != "message" || v["sort"] != "relevance" || v["q"] != "deploy OR nosuchword" {
		t.Fatalf("saved %v", v)
	}
	if rc, _, errOut = spoolView(t, cfg, "save", "--name", "Plain", "--q", "lunch"); rc != 0 {
		t.Fatalf("save plain: rc %d %q", rc, errOut)
	}
	if got := viewNames(t, cfg); got != "Q4 Déploys|Plain" {
		t.Fatalf("list %q", got)
	}
	want := searchAnswer(t, cfg, "type:message (deploy OR nosuchword)", "relevance")
	if !strings.Contains(want, hit) || strings.Contains(want, miss) {
		t.Fatalf("the search itself: %s", want)
	}
	for _, ref := range []string{id, "Q4 Déploys", " q4 deploys "} {
		rc, got, errOut := capture(t, "", func() int { return runBoxCmd(cfg, "view", []string{"run", ref}) })
		if rc != 0 || strings.TrimSpace(got) != strings.TrimSpace(want) {
			t.Errorf("run %q: rc %d %q\n got %s\nwant %s", ref, rc, errOut, got, want)
		}
	}
	rc, got, errOut := capture(t, "", func() int { return runBoxCmd(cfg, "view", []string{"run", "plain"}) })
	if rc != 0 || strings.TrimSpace(got) != strings.TrimSpace(searchAnswer(t, cfg, "lunch", "newest")) || !strings.Contains(got, miss) {
		t.Errorf("run plain: rc %d %q %s", rc, errOut, got)
	}
	if rc, out, errOut = spoolView(t, cfg, "rm", "q4 deploys"); rc != 0 || out["deleted"] != id {
		t.Fatalf("rm: rc %d %v %q", rc, out, errOut)
	}
	if got := viewNames(t, cfg); got != "Plain" {
		t.Fatalf("list after rm %q", got)
	}
}

// searchAnswer is GET /v1/view/search asked directly, with this box's token.
func searchAnswer(t *testing.T, cfg *config.Config, q, sort string) string {
	t.Helper()
	sess, err := hubclient.New(cfg).ViewsSession(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	defer sess.Close()
	out, err := sess.Search(context.Background(), q, sort)
	if err != nil {
		t.Fatalf("search %q: %v", q, err)
	}
	return string(out)
}

// A person's view (HUM-2's) is not_found by id and by name, is not listed,
// and stays.
func TestViewPersonsViewIsNotFound(t *testing.T) {
	cfg, st := viewHub(t, hub.ViewDoorOff)
	ctx, id := context.Background(), uid.New()
	if _, err := st.CreateView(ctx, "t1", "HUM-2", store.SavedView{ViewID: id, Name: "Mine", Q: "deploy", Sort: "newest"}, time.Now()); err != nil {
		t.Fatal(err)
	}
	if got := viewNames(t, cfg); got != "" {
		t.Errorf("the box lists a person's view: %q", got)
	}
	for _, args := range [][]string{{"run", id}, {"run", "Mine"}, {"rm", id}, {"rm", "Mine"}} {
		if rc, _, errOut := spoolView(t, cfg, args...); rc != 1 || !strings.Contains(errOut, "not_found") {
			t.Errorf("%v: rc %d %q, want 1 not_found", args, rc, errOut)
		}
	}
	if vs, err := st.ListViews(ctx, "t1", "HUM-2"); err != nil || len(vs) != 1 {
		t.Errorf("the person's view is gone: %v %v", vs, err)
	}
}

// Behind a closed door run answers this box's own token (SPL-9573): its own
// message, not one between others.
func TestViewRunBehindTheSessionDoor(t *testing.T) {
	cfg, st := viewHub(t, hub.ViewDoorToken)
	mine := putViewMsg(t, st, "deploy failed")
	other := store.Message{TenantID: "t1", MsgID: uid.New(), TaskID: uid.New(), TS: time.Now(), FromBox: "box-wui", FromID: "HUM-1",
		ToBox: "box-wui", ToID: "HUM-2", Kind: "note", Body: "deploy secret", Files: []byte("[]"), Msg: []byte(`{"v":1}`), EnvSig: "sig",
		Env: []byte("env-other"), ReceivedAt: time.Now(), ExpiresAt: time.Now().Add(time.Hour)}
	if _, err := st.InsertMessage(context.Background(), other); err != nil {
		t.Fatal(err)
	}
	if rc, _, errOut := spoolView(t, cfg, "save", "--name", "D", "--q", "deploy"); rc != 0 {
		t.Fatalf("save: rc %d %q", rc, errOut)
	}
	rc, out, errOut := spoolView(t, cfg, "run", "D")
	if rc != 0 {
		t.Fatalf("run: rc %d %q", rc, errOut)
	}
	if raw, _ := json.Marshal(out); !strings.Contains(string(raw), mine) || strings.Contains(string(raw), other.MsgID) {
		t.Errorf("run: %s, want %s and never %s", raw, mine, other.MsgID)
	}
}

// The hub's refusals and the usage errors exit 1 and say why.
func TestViewRefusals(t *testing.T) {
	cfg, _ := viewHub(t, hub.ViewDoorOff)
	if rc, _, errOut := spoolView(t, cfg, "save", "--name", "D", "--q", "deploy"); rc != 0 {
		t.Fatalf("save: rc %d %q", rc, errOut)
	}
	for _, c := range []struct {
		want string
		args []string
	}{
		{"view_name_taken", []string{"save", "--name", "d", "--q", "x"}},
		{"bad_query", []string{"save", "--name", "n", "--q", "(a OR"}},
		{"bad_query", []string{"save", "--name", "n", "--q", "type:topic x", "--types", "message"}},
		{"bad_sort", []string{"save", "--name", "n", "--q", "x", "--sort", "oldest"}},
		{"save needs a name", []string{"save", "--q", "x"}},
		{"takes 1 argument(s), got 0", []string{"run"}},
		{"takes 1 argument(s), got 2", []string{"rm", "two", "words"}},
		{"takes 0 argument(s), got 1", []string{"list", "x"}},
		{"no such subcommand", []string{"rename", "x"}},
		{"not defined", []string{"list", "--nope"}},
		{"usage: spool view", nil},
		{"usage: spool view", []string{"save", "-h"}},
	} {
		if rc, _, errOut := spoolView(t, cfg, c.args...); rc != 1 || !strings.Contains(errOut, c.want) {
			t.Errorf("%v: rc %d %q, want 1 %q", c.args, rc, errOut, c.want)
		}
	}
	if got := viewNames(t, cfg); got != "D" {
		t.Errorf("a refusal stored something: %q", got)
	}
	if rc, _, errOut := spoolView(t, testkit.NewConfig(t), "list"); rc != 1 || !strings.Contains(errOut, "hub mode") {
		t.Errorf("no hub: rc %d %q", rc, errOut)
	}
}
