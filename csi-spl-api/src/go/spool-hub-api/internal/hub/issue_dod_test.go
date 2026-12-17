package hub_test

import (
	"fmt"
	"net/http"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// dodDesc is a description with a Definition of Done block; each value is
// one line's evidence, in the order AC, review, GO, checks, traceability, deploy.
func dodDesc(ev ...string) string {
	names := []string{"AC verified", "Review passed", "GO given", "Checks green", "Traceability complete", "Deployed"}
	b := "Context / Why: a reader grasps the issue.\n\nDefinition of Done:\n"
	for n, name := range names {
		b += "- " + name + ": " + ev[n] + "\n"
	}
	return b + "\nTraceability anchor: epic SPL-1.\n"
}

// SPL-8208 (owner HUM-10, t1 457d4cd2): an issue cannot move to done while
// a Definition of Done line has no evidence; the refusal names the line.
func TestIssueDoDGate(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	dev := seat(t, e, tid, rbac.Developer)
	post := func(body map[string]any) string {
		t.Helper()
		code, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, body)
		if code != http.StatusCreated {
			t.Fatalf("create %v: %d %v", body, code, out)
		}
		return issueOf(t, out)["key"].(string)
	}
	patch := func(key string, body map[string]any) (int, map[string]any) {
		t.Helper()
		return call(t, e, tid, http.MethodPatch, "/v1/issues/"+key, dev, body)
	}
	said := func(out map[string]any) string { return fmt.Sprint(out) }
	epic := post(map[string]any{"title": "Work", "kind": "epic"})
	ok := []string{"go test ./internal/hub -run X: ok", "R7 PASS msg 1234abcd", "GO msg 5678abcd", "CI run 99", "sha 1a2b3c cites SPL-3", "dev+prd lag 0"}

	// 1. One line pending: refused, 409 dod_incomplete, the line named.
	gated := post(map[string]any{"title": "gated", "epic": epic, "description": dodDesc(ok[0], "pending", ok[2], ok[3], ok[4], "")})
	code, out := patch(gated, map[string]any{"status": "done"})
	if code != http.StatusConflict || !strings.Contains(said(out), "dod_incomplete") || !strings.Contains(said(out), `"Review passed"`) || !strings.Contains(said(out), "Deployed") {
		t.Fatalf("pending line: want 409 dod_incomplete naming Review passed and Deployed, got %d %v", code, out)
	}
	// 2. A line missing from the block is a line with no evidence.
	short := strings.Replace(dodDesc(ok...), "- Checks green: CI run 99\n", "", 1)
	cut := post(map[string]any{"title": "cut", "epic": epic, "description": short})
	if code, out := patch(cut, map[string]any{"status": "done"}); code != http.StatusConflict || !strings.Contains(said(out), `"Checks green"`) {
		t.Fatalf("missing line: %d %v", code, out)
	}
	// 3. Other moves stay open: wip and diss are not gated.
	for _, st := range []string{"wip", "diss"} {
		if code, out := patch(gated, map[string]any{"status": st}); code != 200 {
			t.Fatalf("move to %s: %d %v", st, code, out)
		}
	}
	// 4. The evidence and the move in one patch: done.
	if code, out := patch(gated, map[string]any{"status": "done", "description": dodDesc(ok...)}); code != 200 || issueOf(t, out)["status"] != "done" {
		t.Fatalf("full evidence: %d %v", code, out)
	}
	// 5. An edit that drops the block is refused; one that keeps it passes.
	if code, out := patch(cut, map[string]any{"description": "no block any more"}); code != http.StatusConflict ||
		!strings.Contains(said(out), "dod_removed") {
		t.Fatalf("drop block: %d %v", code, out)
	}
	if code, out := patch(cut, map[string]any{"description": dodDesc(ok...)}); code != 200 {
		t.Fatalf("keep block: %d %v", code, out)
	}
	// 6. No block (an issue filed before SPL-8208): not gated.
	plain := post(map[string]any{"title": "plain", "epic": epic, "description": "Context / Why: old issue."})
	if code, out := patch(plain, map[string]any{"status": "done"}); code != 200 {
		t.Fatalf("no block: %d %v", code, out)
	}
}
