package hub_test

import (
	"net/http"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// SPL-7177 (spec 039 section Reviewer, rdb 0347): an issue carries its reviewer, the R7
// seat, on create, PATCH, every read and the ?reviewer= filter; "" clears it.
// A person who is no member or a malformed id is refused bad_reviewer; an agent no roster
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
	for _, bad := range []any{"HUM-999999", dev + "@box-z", "GST-1", "CLE-07", "a-336@", "bob"} {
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

// SPL-9229 (owner HUM-10, csitea 8ad139df, msg 25d38f55: "HUMANS MUST be able
// to be the reviewers of issues"): a member of the workspace is a reviewer on
// create and PATCH, lists under ?reviewer=, and gets what an assignee gets: the
// unopened mark until they open it, and ?mine=1. A member of another workspace
// is refused bad_reviewer, on both paths, and the issue keeps its reviewer.
func TestIssueReviewerMember(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	other, _ := e.tenant()
	dev, rev := seat(t, e, tid, rbac.Developer), seat(t, e, tid, rbac.Tester)
	stranger := seat(t, e, other, rbac.Developer)

	if code, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "Auth", "kind": "epic"}); code != http.StatusCreated {
		t.Fatalf("epic: %d %v", code, out)
	}
	code, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "Create", "epic": "SPL-1", "reviewer": rev})
	if code != http.StatusCreated || issueOf(t, out)["reviewer"] != rev {
		t.Fatalf("create with a member reviewer: %d %v", code, out)
	}
	if code, out = call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "Patch", "epic": "SPL-1", "reviewer": "c-512"}); code != http.StatusCreated {
		t.Fatalf("create: %d %v", code, out)
	}
	for _, req := range []struct{ method, path string }{{http.MethodPost, "/v1/issues"}, {http.MethodPatch, "/v1/issues/SPL-3"}} {
		code, out := call(t, e, tid, req.method, req.path, dev, map[string]any{"title": "x", "epic": "SPL-1", "reviewer": stranger})
		if code != http.StatusBadRequest || out["error"] != "bad_reviewer" {
			t.Fatalf("%s with another workspace's member: %d %v", req.method, code, out)
		}
	}
	if code, out = call(t, e, tid, http.MethodGet, "/v1/view/issues/SPL-3", dev, nil); code != http.StatusOK || issueOf(t, out)["reviewer"] != "c-512" {
		t.Fatalf("after the refusal: %d %v", code, out)
	}
	if code, out = call(t, e, tid, http.MethodPatch, "/v1/issues/SPL-3", dev, map[string]any{"reviewer": rev}); code != http.StatusOK || issueOf(t, out)["reviewer"] != rev {
		t.Fatalf("patch to a member: %d %v", code, out)
	}

	list := func(as, q string) map[string]any {
		t.Helper()
		code, out := call(t, e, tid, http.MethodGet, "/v1/view/issues?sort=number&dir=asc&"+q, as, nil)
		if code != http.StatusOK {
			t.Fatalf("list %s: %d %v", q, code, out)
		}
		return out
	}
	for _, c := range []struct {
		as, q string
		want  []string
	}{
		{dev, "reviewer=" + rev, []string{"SPL-2", "SPL-3"}},
		{rev, "mine=1", []string{"SPL-2", "SPL-3"}},
		{rev, "assignee=me", nil},
		{dev, "mine=1", []string{"SPL-1", "SPL-2", "SPL-3"}}, // the reporter is the assignee (SPL-7967)
	} {
		if got := issueKeys(list(c.as, c.q)); !sameKeys(got, c.want...) {
			t.Fatalf("%s ?%s: %v, want %v", c.as, c.q, got, c.want)
		}
	}
	if g := unopenedOf(list(rev, "")); g["SPL-1"] != false || g["SPL-2"] != true || g["SPL-3"] != true {
		t.Fatalf("the reviewer's marks: %v", g)
	}
	if g := unopenedOf(list(dev, "")); g["SPL-2"] != false {
		t.Fatalf("the creator's marks: %v", g)
	}
	if code, out := call(t, e, tid, http.MethodPost, "/v1/issues/SPL-2/opened", rev, nil); code != http.StatusOK {
		t.Fatalf("opened: %d %v", code, out)
	}
	if g := unopenedOf(list(rev, "")); g["SPL-2"] != false || g["SPL-3"] != true {
		t.Fatalf("the reviewer's marks after opening SPL-2: %v", g)
	}
}
