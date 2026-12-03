package hub_test

import (
	"net/http"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// SPL-7177 (spec 039 section Reviewer, rdb 0347): an issue carries its reviewer, the R7
// seat, on create, PATCH, every read and the ?reviewer= filter; "" clears it.
// A member or a malformed id is refused bad_reviewer; an agent no roster
// announces is stored as given (a queued seat is set before it announces;
// never a fallback to the caller, the bad_assignee lesson of SPL-7070).
func TestIssueReviewerField(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	dev := seat(t, e, tid, rbac.Developer)

	code, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "Auth", "kind": "epic"})
	if code != http.StatusCreated {
		t.Fatalf("epic: %d %v", code, out)
	}
	code, out = call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "Reviewed", "epic": "SPL-1",
		"reviewer": " a-336@box-z "})
	if i := issueOf(t, out); code != http.StatusCreated || i["reviewer"] != "a-336@box-z" || i["created_by"] != dev {
		t.Fatalf("create with an unannounced reviewer: %d %v", code, out)
	}
	code, out = call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "Unreviewed", "epic": "SPL-1"})
	if i := issueOf(t, out); code != http.StatusCreated || i["reviewer"] != "" {
		t.Fatalf("create without: %d %v", code, out)
	}
	for _, bad := range []any{"HUM-1", dev, "CLE-07", "a-336@", "bob"} {
		for _, req := range []struct{ method, path string }{{http.MethodPost, "/v1/issues"}, {http.MethodPatch, "/v1/issues/SPL-2"}} {
			body := map[string]any{"title": "x", "epic": "SPL-1", "reviewer": bad}
			if code, out := call(t, e, tid, req.method, req.path, dev, body); code != http.StatusBadRequest || out["error"] != "bad_reviewer" {
				t.Fatalf("%s %v: %d %v", req.method, bad, code, out)
			}
		}
	}
	code, out = call(t, e, tid, http.MethodPatch, "/v1/issues/SPL-3", dev, map[string]any{"reviewer": "c-512"})
	if code != http.StatusOK || issueOf(t, out)["reviewer"] != "c-512" {
		t.Fatalf("patch: %d %v", code, out)
	}
	code, out = call(t, e, tid, http.MethodGet, "/v1/view/issues/SPL-2", dev, nil)
	if code != http.StatusOK || issueOf(t, out)["reviewer"] != "a-336@box-z" {
		t.Fatalf("get: %d %v", code, out)
	}
	for q, want := range map[string][]string{
		"reviewer=a-336@box-z":       {"SPL-2"},
		"reviewer=c-512,a-336@box-z": {"SPL-2", "SPL-3"},
		"reviewer=none&kind=issue":   {},
		"reviewer=a-999":             {},
	} {
		code, out := call(t, e, tid, http.MethodGet, "/v1/view/issues?sort=number&dir=asc&"+q, dev, nil)
		if got := issueKeys(out); code != http.StatusOK || !sameKeys(got, want...) {
			t.Fatalf("?%s: %d %v, want %v", q, code, got, want)
		}
	}
	code, out = call(t, e, tid, http.MethodPatch, "/v1/issues/SPL-3", dev, map[string]any{"reviewer": ""})
	if code != http.StatusOK || issueOf(t, out)["reviewer"] != "" {
		t.Fatalf("clear: %d %v", code, out)
	}
	code, out = call(t, e, tid, http.MethodGet, "/v1/view/issues?reviewer=none&kind=issue&sort=number&dir=asc", dev, nil)
	if got := issueKeys(out); code != http.StatusOK || !sameKeys(got, "SPL-3") {
		t.Fatalf("?reviewer=none after the clear: %d %v", code, got)
	}
}
