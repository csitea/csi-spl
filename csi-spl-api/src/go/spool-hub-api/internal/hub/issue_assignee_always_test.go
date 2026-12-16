package hub_test

import (
	"context"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// SPL-7967 (owner HUM-10, msgs fa1c4990, 5eed8c23): every issue has an
// assignee, always. A create with none is the reporter's (rdb 0395, the
// store's; the memory store is its twin); an update that
// clears a set assignee is refused (hand it on by naming the next one); an
// agent reporter holds its own issue; a named assignee is kept.
func TestIssueAssigneeAlways(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	dev := seat(t, e, tid, rbac.Developer)
	tester := seat(t, e, tid, rbac.Tester)
	if err := e.st.SetRoster(context.Background(), tid, "box-a", []string{"c-123"}, time.Now()); err != nil {
		t.Fatal(err)
	}
	if code, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "Auth", "kind": "epic"}); code != http.StatusCreated {
		t.Fatalf("epic: %d %v", code, out)
	}
	for _, c := range []struct {
		name string
		body map[string]any
		want string
	}{
		{"no assignee field", map[string]any{"title": "a", "epic": "SPL-1"}, tester},
		{"assignee empty", map[string]any{"title": "b", "epic": "SPL-1", "assignee": ""}, tester},
		{"assignee blank", map[string]any{"title": "c", "epic": "SPL-1", "assignee": "  "}, tester},
		{"named assignee kept", map[string]any{"title": "d", "epic": "SPL-1", "assignee": dev}, dev},
		{"agent named", map[string]any{"title": "e", "epic": "SPL-1", "assignee": "c-123"}, "c-123"},
	} {
		code, out := call(t, e, tid, http.MethodPost, "/v1/issues", tester, c.body)
		if code != http.StatusCreated || issueOf(t, out)["assignee"] != c.want || issueOf(t, out)["created_by"] != tester {
			t.Fatalf("%s: %d %v, want assignee %s", c.name, code, out, c.want)
		}
	}
	// SPL-2 is tester's: clearing it is refused and leaves it as it was.
	for _, a := range []string{"", "   "} {
		code, out := call(t, e, tid, http.MethodPatch, "/v1/issues/SPL-2", dev, map[string]any{"assignee": a, "status": "todo"})
		if code != http.StatusBadRequest || out["error"] != "assignee_required" {
			t.Fatalf("clear %q: %d %v", a, code, out)
		}
	}
	code, out := call(t, e, tid, http.MethodGet, "/v1/view/issues/SPL-2", dev, nil)
	if i := issueOf(t, out); code != http.StatusOK || i["assignee"] != tester || i["status"] != "eval" {
		t.Fatalf("after the refusals: %d %v", code, out)
	}
	// Handing it on is the way: the next assignee named.
	code, out = call(t, e, tid, http.MethodPatch, "/v1/issues/SPL-2", tester, map[string]any{"assignee": "c-123"})
	if code != http.StatusOK || issueOf(t, out)["assignee"] != "c-123" {
		t.Fatalf("hand on: %d %v", code, out)
	}
	// A row stored unassigned before this rule (rdb 0395 leaves a 'hub'
	// reporter's issue unassigned, so one stands in for it):
	// a form that sends every field, assignee "" included, still edits it.
	disc, _ := issueOf(t, out)["task_id"].(string) // any topic id: the store checks its shape
	old, err := e.st.(store.Issues).CreateIssue(context.Background(), store.Issue{TenantID: tid, TaskID: uid.New(),
		Title: "legacy", Parent: 1, CreatedBy: "hub", Discussions: []string{disc}}, time.Now())
	if err != nil || old.Assignee != "" {
		t.Fatalf("legacy row: %v %+v", err, old)
	}
	code, out = call(t, e, tid, http.MethodPatch, "/v1/issues/"+old.Key(), dev, map[string]any{"assignee": "", "status": "todo"})
	if i := issueOf(t, out); code != http.StatusOK || i["status"] != "todo" || i["assignee"] != "" {
		t.Fatalf("legacy edit: %d %v", code, out)
	}
	if code, out := call(t, e, tid, http.MethodPatch, "/v1/issues/"+old.Key(), dev, map[string]any{"assignee": ""}); code != http.StatusBadRequest || out["error"] != "bad_issue" {
		t.Fatalf("legacy clear alone is nothing to change: %d %v", code, out)
	}
	// An unknown issue is still 404, not the assignee refusal.
	if code, out := call(t, e, tid, http.MethodPatch, "/v1/issues/SPL-99", dev, map[string]any{"assignee": ""}); code != http.StatusNotFound {
		t.Fatalf("unknown: %d %v", code, out)
	}
}
