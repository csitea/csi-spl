package hub_test

import (
	"encoding/json"
	"net/http"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

func getBoxSplit(t *testing.T, e *env, host, tok, box string) (int, map[string]any) {
	t.Helper()
	req, _ := http.NewRequest(http.MethodGet, e.url(host)+"/v1/boxes/"+box+"/agent-split", nil)
	if tok != "" {
		req.Header.Set("Authorization", "Bearer "+tok)
	}
	resp, err := e.client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	out := map[string]any{}
	json.NewDecoder(resp.Body).Decode(&out) //nolint:errcheck
	return resp.StatusCode, out
}

// boxSplitKind is the row of kind in a box read, or nil.
func boxSplitKind(body map[string]any, kind string) map[string]any {
	list, _ := body["kinds"].([]any)
	for _, x := range list {
		if m, _ := x.(map[string]any); m != nil && m["kind"] == kind {
			return m
		}
	}
	return nil
}

// SPL-10431: GET /v1/boxes/{box}/agent-split, the box's read of its own
// workspace's vendor split per kind: kind, weights, backup and set only.
// A member's change shows at the next read. RED CONTROLS: another
// workspace's box never reads our row; another box's path 403; a WUI token
// 403; no token and a token the hub does not hold 401 door.
func TestBoxAgentSplit(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	other, _ := e.tenant()
	admin := seat(t, e, tid, rbac.Admin)
	ba, bx := e.box(tid, "box-a"), e.box(other, "box-x")
	e.pin(tid, ba)
	e.pin(other, bx)
	tok, otherTok := e.uploadToken(tid, ba), e.uploadToken(other, bx)

	code, body := getBoxSplit(t, e, tid, tok, "box-a")
	if k := boxSplitKind(body, "simple_coding"); code != 200 || k == nil || k["set"] != false {
		t.Fatalf("default read: %d %v", code, body)
	}
	if code, body := call(t, e, tid, http.MethodPatch, "/v1/agent-split", admin, map[string]any{
		"kinds": map[string]any{"simple_coding": map[string]any{
			"weights": map[string]int{"mistral": 60, "claude": 30, "grok": 10}, "backup": "claude"}},
	}); code != 200 {
		t.Fatalf("patch: %d %v", code, body)
	}
	code, body = getBoxSplit(t, e, tid, tok, "box-a")
	k := boxSplitKind(body, "simple_coding")
	if code != 200 || k == nil || k["set"] != true || k["backup"] != "claude" || len(k) != 4 {
		t.Fatalf("saved read: %d %v", code, body)
	}
	if w := k["weights"].(map[string]any); w["mistral"] != 60.0 || w["claude"] != 30.0 || w["grok"] != 10.0 || w["agy"] != 0.0 {
		t.Fatalf("saved weights: %v", w)
	}
	if code, body = getBoxSplit(t, e, other, otherTok, "box-x"); code != 200 || boxSplitKind(body, "simple_coding")["set"] != false {
		t.Fatalf("CONTROL another workspace's box read our row: %d %v", code, body)
	}
	wui := uploadToken(t, e, tid, admin)
	for _, c := range []struct {
		label, host, tok, box string
		code                  int
		token                 string
	}{
		{"another workspace's host on our token", other, tok, "box-a", 403, "tenant_mismatch"},
		{"another box's path", tid, tok, "box-b", 403, "box_mismatch"},
		{"a WUI token", tid, wui, "box-wui", 403, "box_only"},
		{"no token", tid, "", "box-a", 401, "door"},
		{"a token the hub does not hold", tid, tok + "x", "box-a", 401, "door"},
	} {
		if code, body := getBoxSplit(t, e, c.host, c.tok, c.box); code != c.code || body["error"] != c.token || body["kinds"] != nil {
			t.Errorf("CONTROL %s: %d %v, want %d %s and no kinds", c.label, code, body, c.code, c.token)
		}
	}
}
