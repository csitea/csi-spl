package hub_test

import (
	"net/http"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// SPL-7681 (rdb 0401, owner 2026-12-17: "THE ISSUES GETS A STATUS PAUSED"):
// paused is a stored status of its own, no longer onhold's alias (SPL-6895).
// Create and update store paused; a list filter on paused and on onhold
// answer different rows. CONTROL: a filter on wip leaves the held issues out.
func TestIssueStatusPaused(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	dev := seat(t, e, tid, rbac.Developer)

	code, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "held at birth", "status": "paused"})
	if code != http.StatusCreated || issueOf(t, out)["status"] != "paused" {
		t.Fatalf("create paused: %d %v", code, out)
	}
	held := issueOf(t, out)["key"].(string)
	code, out = call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "paused later", "status": "wip"})
	if code != http.StatusCreated {
		t.Fatalf("create wip: %d %v", code, out)
	}
	later := issueOf(t, out)["key"].(string)
	code, out = call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "still running", "status": "wip"})
	if code != http.StatusCreated {
		t.Fatalf("create wip 2: %d %v", code, out)
	}
	running := issueOf(t, out)["key"].(string)
	if code, out = call(t, e, tid, http.MethodPatch, "/v1/issues/"+later, dev, map[string]any{"status": "paused"}); code != http.StatusOK ||
		issueOf(t, out)["status"] != "paused" {
		t.Fatalf("update to paused: %d %v", code, out)
	}

	list := func(st string) []string {
		t.Helper()
		code, out := call(t, e, tid, http.MethodGet, "/v1/view/issues?kind=issue&sort=created&status="+st, dev, nil)
		if code != http.StatusOK {
			t.Fatalf("?status=%s: %d %v", st, code, out)
		}
		return issueKeys(out)
	}
	onhold, paused := list("onhold"), list("paused")
	if len(onhold) != 0 || !sameKeys(paused, later, held) {
		t.Fatalf("status=paused %v, status=onhold %v: want paused = (%s, %s), onhold none", paused, onhold, held, later)
	}
	if got := list("paused,wip"); len(got) != 3 {
		t.Fatalf("status=paused,wip %v, want all three", got)
	}
	if got := list("wip"); !sameKeys(got, running) {
		t.Fatalf("CONTROL status=wip %v, want only %s", got, running)
	}
}
