package hub_test

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Spec 203 row B4 (SPL-9509): the operator routes of the full workspace
// delete. Synthetic workspaces only.

const testOwnerGo = "0a1b2c3d"

// deleteEnv has the operator routes on ("good" is the env's service account,
// "stranger" a verified identity that is not) and files behind blob.Cached.
func deleteEnv(t *testing.T, mut ...func(*hub.Options)) *env {
	t.Helper()
	return rbacEnv(t, append([]func(*hub.Options){func(o *hub.Options) {
		o.Env = "dev"
		o.Blob = blob.NewCached(o.Blob, 1<<20, 1<<16, time.Hour)
		o.OperatorEmails = []string{operatorSA}
		o.OperatorVerify = func(_ context.Context, token, _ string) (string, error) {
			switch token {
			case "good":
				return operatorSA, nil
			case "stranger":
				return "someone@example.com", nil
			}
			return "", errors.New("token rejected")
		}
	}}, mut...)...)
}

func deletePath(tid, step string) string { return "/v1/operator/workspaces/" + tid + "/" + step }

func deleteBody(tid string) map[string]any {
	return map[string]any{"workspace_id": tid, "confirm_workspace_id": tid, "owner_go": testOwnerGo}
}

// deleteSteps are the four routes, in the order the action calls them.
var deleteSteps = []struct {
	step, method string
}{
	{"delete-inventory", http.MethodGet},
	{"freeze", http.MethodPost},
	{"delete", http.MethodPost},
	{"delete-verify", http.MethodGet},
}

// deleteStep calls one route as a member session (as) and / or a bearer.
func deleteStep(t *testing.T, e *env, tid, method, step, as, token string) (int, string) {
	t.Helper()
	var rd io.Reader
	if method == http.MethodPost {
		rd, _ = jsonBody(deleteBody(tid)) //nolint:errcheck
	}
	req, _ := http.NewRequest(method, e.url(tid)+deletePath(tid, step), rd)
	req.Header.Set("Content-Type", "application/json")
	if as != "" {
		req.Header.Set(memberHeader, as)
	}
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := e.client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	return resp.StatusCode, string(raw)
}

func suspended(t *testing.T, e *env, tid string) bool {
	t.Helper()
	ten, err := e.st.GetTenant(context.Background(), tid)
	if err != nil {
		t.Fatalf("GetTenant: %v", err)
	}
	return ten.Suspended()
}

// TestHandleWorkspaceDeleteAuth: caller x route. Nobody but the env's
// operator passes, whatever else the caller holds, and a refusal tells
// nothing and changes nothing. CONTROL: the operator's four calls are 200.
func TestHandleWorkspaceDeleteAuth(t *testing.T) {
	e := deleteEnv(t)
	tid, _ := e.tenant()
	other, _ := e.tenant()
	owner := seat(t, e, tid, rbac.BizOwner)
	b := e.box(tid, "box-del", "CLE-01")
	e.pin(tid, b)
	callers := []struct {
		name, as, token string
		want            int
	}{
		{"nobody", "", "", http.StatusUnauthorized},
		{"owner", owner, "", http.StatusUnauthorized},
		{"admin", seat(t, e, tid, rbac.Admin), "", http.StatusUnauthorized},
		{"member", seat(t, e, tid, rbac.RegularUser), "", http.StatusUnauthorized},
		{"guest", seat(t, e, tid, rbac.DemoUser), "", http.StatusUnauthorized},
		{"another workspace's owner", seat(t, e, other, rbac.BizOwner), "", http.StatusUnauthorized},
		{"a box's upload token", "", e.uploadToken(tid, b), http.StatusUnauthorized},
		{"a forged token", "", "forged", http.StatusUnauthorized},
		{"a verified identity, no operator", "", "stranger", http.StatusForbidden},
		{"the owner with that identity", owner, "stranger", http.StatusForbidden},
	}
	for _, c := range callers {
		for _, s := range deleteSteps {
			code, body := deleteStep(t, e, tid, s.method, s.step, c.as, c.token)
			if code != c.want {
				t.Errorf("%s, %s: %d %s, want %d", c.name, s.step, code, body, c.want)
			}
			if strings.Contains(body, "counts") || strings.Contains(body, "deletion_id") {
				t.Errorf("%s, %s: the refusal carries data: %s", c.name, s.step, body)
			}
		}
	}
	if t.Failed() {
		return // the workspace may be gone: the operator's calls would say nothing
	}
	if suspended(t, e, tid) {
		t.Fatal("a refused caller froze the workspace")
	}
	for _, s := range deleteSteps {
		if code, body := deleteStep(t, e, tid, s.method, s.step, "", "good"); code != http.StatusOK {
			t.Errorf("CONTROL: operator, %s: %d %s, want 200", s.step, code, body)
		}
	}
}

// TestHandleWorkspaceDeleteMismatch: every refusal of the two POSTs before
// the store writes, and the workspace is as it was after each.
func TestHandleWorkspaceDeleteMismatch(t *testing.T) {
	e := deleteEnv(t)
	tid, _ := e.tenant()
	other, _ := e.tenant()
	body := func(id, confirm, goID string) map[string]any {
		return map[string]any{"workspace_id": id, "confirm_workspace_id": confirm, "owner_go": goID}
	}
	for _, c := range []struct {
		name string
		body map[string]any
		want string
	}{
		{"confirm names another", body(tid, other, testOwnerGo), "workspace_id_mismatch"},
		{"workspace_id names another", body(other, tid, testOwnerGo), "workspace_id_mismatch"},
		{"both name another", body(other, other, testOwnerGo), "workspace_id_mismatch"},
		{"confirm in capitals", body(tid, strings.ToUpper(tid), testOwnerGo), "workspace_id_mismatch"},
		{"confirm with a space", body(tid, tid+" ", testOwnerGo), "workspace_id_mismatch"},
		{"no confirm", map[string]any{"workspace_id": tid}, "workspace_id_mismatch"},
		{"empty body", map[string]any{}, "workspace_id_mismatch"},
		{"unknown field", map[string]any{"workspace_id": tid, "confirm_workspace_id": tid, "force": true}, "bad_request"},
		{"owner_go is no message id", body(tid, tid, "yes"), "owner_go_required"},
		{"owner_go with a newline", body(tid, tid, testOwnerGo+"\n"), "owner_go_required"},
	} {
		for _, step := range []string{"freeze", "delete"} {
			code, out := opCall(t, e, tid, http.MethodPost, deletePath(tid, step), "good", c.body)
			if code != http.StatusBadRequest || out["error"] != c.want {
				t.Errorf("%s, %s: %d %v, want 400 %s", c.name, step, code, out, c.want)
			}
		}
	}
	if suspended(t, e, tid) {
		t.Fatal("a refused call froze the workspace")
	}
	if code, out := opCall(t, e, tid, http.MethodPost, deletePath(tid, "delete"), "good", deleteBody(tid)); code != http.StatusConflict || out["error"] != "workspace_not_frozen" {
		t.Errorf("delete before freeze: %d %v, want 409 workspace_not_frozen", code, out)
	}
	if code, out := opCall(t, e, tid, http.MethodPost, deletePath(tid, "freeze"), "good",
		map[string]any{"workspace_id": tid, "confirm_workspace_id": tid}); code != http.StatusOK {
		t.Errorf("CONTROL: freeze on dev without owner_go: %d %v, want 200", code, out)
	}
}

// TestHandleWorkspaceDeleteOwnerGo: off lde and dev, an unset env included,
// the hub itself asks for the owner's message id.
func TestHandleWorkspaceDeleteOwnerGo(t *testing.T) {
	for _, envName := range []string{"prd", ""} {
		e := deleteEnv(t, func(o *hub.Options) { o.Env = envName })
		tid, _ := e.tenant()
		for _, step := range []string{"freeze", "delete"} {
			code, out := opCall(t, e, tid, http.MethodPost, deletePath(tid, step), "good",
				map[string]any{"workspace_id": tid, "confirm_workspace_id": tid})
			if code != http.StatusBadRequest || out["error"] != "owner_go_required" {
				t.Errorf("env %q, %s without owner_go: %d %v, want 400 owner_go_required", envName, step, code, out)
			}
		}
		if suspended(t, e, tid) {
			t.Errorf("env %q: frozen without the owner's go", envName)
		}
	}
}

// TestHandleWorkspaceDeleteProtected: the static list and the hub's own
// configured workspaces, on all four routes, in any spelling.
func TestHandleWorkspaceDeleteProtected(t *testing.T) {
	const op, apex, admin = "ws-operator", "ws-apex", "ws-admin"
	e := deleteEnv(t, func(o *hub.Options) { o.OperatorTenant, o.WUIApexTenant, o.InstanceAdminWorkspace = op, apex, admin })
	host, _ := e.tenant()
	for _, id := range []string{"t1", "csitea", "system", "T1", op, apex, admin} {
		for _, s := range deleteSteps {
			var body any
			if s.method == http.MethodPost {
				body = deleteBody(id)
			}
			if code, out := opCall(t, e, host, s.method, deletePath(id, s.step), "good", body); code != http.StatusForbidden || out["error"] != "protected_workspace" {
				t.Errorf("%s, %s: %d %v, want 403 protected_workspace", id, s.step, code, out)
			}
		}
	}
	if code, out := opCall(t, e, host, http.MethodGet, deletePath("Ws-Other", "delete-inventory"), "good", nil); code != http.StatusBadRequest || out["error"] != "workspace_id_not_canonical" {
		t.Errorf("capital letters: %d %v, want 400 workspace_id_not_canonical", code, out)
	}
	for _, s := range deleteSteps[1:] {
		var body any
		if s.method == http.MethodPost {
			body = deleteBody("ws-none")
		}
		if code, out := opCall(t, e, host, s.method, deletePath("ws-none", s.step), "good", body); code != http.StatusNotFound {
			t.Errorf("no such workspace, %s: %d %v, want 404", s.step, code, out)
		}
	}
}

// liveWorkspace is a workspace with a box socket, a browser socket and one
// file the hub has read, so its bytes are cached.
type liveWorkspace struct {
	tid   string
	box   *rawBox
	wui   *wuiClient
	token string // the box's upload token
	key   string // the cached file
}

const liveBox = "box-live-secret-name"

func openWorkspace(t *testing.T, e *env, files blob.Store) liveWorkspace {
	t.Helper()
	ctx := context.Background()
	tid, _ := e.tenant()
	b := e.box(tid, liveBox, "CLE-01")
	e.pin(tid, b)
	l := liveWorkspace{tid: tid, box: e.rawBox(tid, b, []string{"CLE-01"}, nil), wui: dialWUI(t, e, tid, "HUM-1")}
	// The token of this very socket: e.uploadToken dials a second (cli) one,
	// which the hub still counts until it has read that it is gone (SPL-10226).
	if l.token = l.box.token; l.token == "" {
		t.Fatal("the box's welcome carried no upload token")
	}
	t.Cleanup(func() { l.box.c.CloseNow() }) //nolint:errcheck
	data := []byte("file of " + tid)
	sum := sha256.Sum256(data)
	l.key, _ = blob.Key(tid, hex.EncodeToString(sum[:]))
	if err := files.Put(ctx, l.key, data); err != nil {
		t.Fatal(err)
	}
	if !cacheServes(t, files, l.key) {
		t.Fatal("the file is not there")
	}
	// Phase 4 purges the bucket past the hub.
	if err := (blob.Dir{Root: e.blobs}).Delete(ctx, l.key); err != nil {
		t.Fatal(err)
	}
	if !cacheServes(t, files, l.key) {
		t.Fatal("CONTROL: the purged file must still be served from the cache here")
	}
	return l
}

func cacheServes(t *testing.T, files blob.Store, key string) bool {
	t.Helper()
	rc, err := files.Get(context.Background(), key)
	if errors.Is(err, blob.ErrNotFound) {
		return false
	}
	if err != nil {
		t.Fatal(err)
	}
	rc.Close()
	return true
}

// deleteClose reads c to its end and answers the close it got, "" when the
// socket is still open after 3 s.
func deleteClose(c *websocket.Conn) (websocket.StatusCode, string) {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	for {
		var f json.RawMessage
		if err := wsjson.Read(ctx, c, &f); err != nil {
			var ce websocket.CloseError
			if errors.As(err, &ce) {
				return ce.Code, ce.Reason
			}
			return 0, ""
		}
	}
}

func wantClosed(t *testing.T, l liveWorkspace) {
	t.Helper()
	if code, reason := deleteClose(l.box.c); code != wire.CloseUnauthorized || reason != "unpinned_box" {
		t.Errorf("box socket: close %d %q, want 4401 unpinned_box (0 = still open)", code, reason)
	}
	if code, reason := deleteClose(l.wui.c); code != wire.CloseUnauthorized || reason != "workspace_suspended" {
		t.Errorf("browser socket: close %d %q, want 4401 workspace_suspended (0 = still open)", code, reason)
	}
}

// wantOpen: both sockets of l still answer, its token and its file still serve.
func wantOpen(t *testing.T, e *env, files blob.Store, l liveWorkspace) {
	t.Helper()
	ctx := context.Background()
	wsjson.Write(ctx, l.box.c, wire.Frame{Type: "token"}) //nolint:errcheck
	l.box.next("token")
	wsjson.Write(ctx, l.wui.c, map[string]string{"type": "token"}) //nolint:errcheck
	l.wui.read("token")
	if code, body := e.getFile(l.tid, strings.Repeat("0", 64), l.token); code != http.StatusNotFound {
		t.Errorf("the other workspace's upload token: %d %s, want 404 (no such file)", code, body)
	}
	if !cacheServes(t, files, l.key) {
		t.Error("the other workspace's cached file was evicted")
	}
}

// TestHandleWorkspaceDeleteEvictsSocketsAndBlobCache: freeze and delete each
// close the workspace's box and browser sockets and drop its upload tokens;
// delete evicts its cached files. Another workspace keeps all of it, and no
// answer names a box.
func TestHandleWorkspaceDeleteEvictsSocketsAndBlobCache(t *testing.T) {
	for _, step := range []string{"freeze", "delete"} {
		t.Run(step, func(t *testing.T) {
			var files blob.Store
			e := deleteEnv(t, func(o *hub.Options) { files = o.Blob })
			ws, sibling := openWorkspace(t, e, files), openWorkspace(t, e, files)
			if step == "delete" {
				// frozen by another instance: the sockets here are still open
				if _, err := e.st.(store.WorkspaceDeletes).FreezeWorkspace(context.Background(),
					store.WorkspaceDeleteAct{Tenant: ws.tid, ActorTenant: "operator", ActorHum: operatorSA, Env: "dev"}, time.Now()); err != nil {
					t.Fatal(err)
				}
			}
			code, raw := deleteStep(t, e, ws.tid, http.MethodPost, step, "", "good")
			if code != http.StatusOK {
				t.Fatalf("%s = %d %s", step, code, raw)
			}
			if strings.Contains(raw, liveBox) {
				t.Errorf("the answer names a box: %s", raw)
			}
			wantClosed(t, ws)
			if code, body := e.getFile(ws.tid, strings.Repeat("0", 64), ws.token); code != http.StatusUnauthorized {
				t.Errorf("the upload token after %s: %d %s, want 401 (forgotten)", step, code, body)
			}
			var out struct {
				workspaceEvictedJSON
				Evicted workspaceEvictedJSON `json:"evicted"`
			}
			if err := json.Unmarshal([]byte(raw), &out); err != nil {
				t.Fatal(err)
			}
			got, want := out.workspaceEvictedJSON, workspaceEvictedJSON{Box: 1, WUI: 1}
			if step == "delete" {
				got, want.Files = out.Evicted, 1
				if cacheServes(t, files, ws.key) {
					t.Error("stale bytes: the deleted workspace's file is still served from the cache")
				}
			}
			if got.Tokens < 1 {
				t.Errorf("dropped_upload_tokens = %d, want at least 1", got.Tokens)
			}
			got.Tokens = 0
			if got != want {
				t.Errorf("counts = %+v, want %+v", got, want)
			}
			wantOpen(t, e, files, sibling)
		})
	}
}

type workspaceEvictedJSON struct {
	Box    int `json:"closed_box_sockets"`
	WUI    int `json:"closed_wui_sockets"`
	Tokens int `json:"dropped_upload_tokens"`
	Files  int `json:"evicted_cached_files"`
}

// TestHandleWorkspaceDeleteFlow: the steps in their order on one workspace
// with a web address. Its tenant_hosts row stays until the deprovision (Phase
// 6) says removed, so the first verify is incomplete and names it; a second
// delete clears it under the same journal row, and the verify is verified_zero.
func TestHandleWorkspaceDeleteFlow(t *testing.T) {
	e := deleteEnv(t)
	tid, _ := e.tenant()
	host, _ := e.tenant()
	seat(t, e, tid, rbac.BizOwner)
	hostStatus := func(status string) {
		t.Helper()
		if err := e.st.SetTenantHost(context.Background(), tid, status, "", time.Now()); err != nil {
			t.Fatal(err)
		}
	}
	hostStatus(store.HostReady)
	step := func(i int) map[string]any {
		t.Helper()
		s := deleteSteps[i]
		var body any
		if s.method == http.MethodPost {
			body = deleteBody(tid)
		}
		code, out := opCall(t, e, host, s.method, deletePath(tid, s.step), "good", body)
		if code != http.StatusOK {
			t.Fatalf("%s = %d %v", s.step, code, out)
		}
		return out
	}
	inv := step(0)
	counts, _ := inv["counts"].(map[string]any)
	if inv["exists"] != true || inv["suspended_at"] != nil || inv["solo_accounts"] != float64(1) || counts["tenant_memberships"] != float64(1) {
		t.Errorf("inventory = %v", inv)
	}
	if out := step(1); out["suspended_at"] == nil {
		t.Errorf("freeze = %v", out)
	}
	first := step(2)
	if first["status"] != store.DeletionInProgress || first["deletion_id"] == "" {
		t.Errorf("delete = %v", first)
	}
	out := step(3)
	left, _ := out["leftover"].(map[string]any)
	if out["status"] != store.DeletionIncomplete || len(left) != 1 || left["tenant_hosts"] != float64(1) {
		t.Errorf("verify before the host is released: status %v, leftover %v; want incomplete, tenant_hosts 1", out["status"], left)
	}
	hostStatus(store.HostRemoved)
	if again := step(2); again["deletion_id"] != first["deletion_id"] {
		t.Errorf("a second delete opened another journal row: %v", again)
	}
	out = step(3)
	left, _ = out["leftover"].(map[string]any)
	if out["status"] != store.DeletionVerifiedZero || out["finished_at"] == nil || out["deletion_id"] != first["deletion_id"] || len(left) != 0 {
		t.Errorf("last verify: status %v, finished_at %v, leftover %v; want verified_zero", out["status"], out["finished_at"], left)
	}
	if out := step(0); out["exists"] != false {
		t.Errorf("inventory after the delete = %v", out)
	}
}
