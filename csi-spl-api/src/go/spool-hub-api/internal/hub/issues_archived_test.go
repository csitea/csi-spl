package hub_test

import (
	"context"
	"net/http"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// SPL-7077: per-epic Status filter adds 10-archived and non-archived; All
// includes archived rows when include_archived=1 is asked. Default list calls
// stay unchanged (no archived rows); deleted rows are never returned.
func TestIssuesArchivedFilter(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	admin := seat(t, e, tid, rbac.Admin)
	dev := seat(t, e, tid, rbac.Developer)

	code, out := call(t, e, tid, http.MethodPost, "/v1/issues", admin, map[string]any{"title": "Payments", "kind": "epic"})
	if code != http.StatusCreated {
		t.Fatalf("epic: %d %v", code, out)
	}
	mk := func(title, status, assignee string) string {
		t.Helper()
		body := map[string]any{"epic": "SPL-1", "title": title, "status": status}
		if assignee != "" {
			body["assignee"] = assignee
		}
		c, o := call(t, e, tid, http.MethodPost, "/v1/issues", admin, body)
		if c != http.StatusCreated {
			t.Fatalf("create %s: %d %v", title, c, o)
		}
		return issueOf(t, o)["key"].(string)
	}
	liveTodo := mk("Live todo", "todo", dev)
	liveDone := mk("Live done", "done", "")
	archIssue := mk("Archived row", "wip", dev)
	delIssue := mk("Deleted row", "todo", "")

	if c, o := call(t, e, tid, http.MethodPost, "/v1/issues/"+archIssue+"/archive", admin, nil); c != http.StatusOK {
		t.Fatalf("archive: %d %v", c, o)
	}
	if c, o := call(t, e, tid, http.MethodDelete, "/v1/issues/"+delIssue, admin, nil); c != http.StatusOK {
		t.Fatalf("delete: %d %v", c, o)
	}

	// 1. Default list (no include_archived) keeps today's answer: no archived rows, no deleted rows.
	code, out = call(t, e, tid, http.MethodGet, "/v1/view/issues?epic=SPL-1&sort=number&dir=asc", dev, nil)
	if code != http.StatusOK || !sameKeys(issueKeys(out), liveTodo, liveDone) {
		t.Fatalf("default list: %d keys=%v", code, issueKeys(out))
	}
	if _, has := out["counts"].(map[string]any)["archived"]; has {
		t.Fatalf("default list counts should not have archived key: %v", out["counts"])
	}

	// 2. include_archived=1 returns live + archived (never deleted), with archived_at on archived row only,
	// unopened=false on archived row, counts.archived=1, and epics[] staying live-only.
	code, out = call(t, e, tid, http.MethodGet, "/v1/view/issues?epic=SPL-1&include_archived=1&sort=number&dir=asc", dev, nil)
	if code != http.StatusOK || !sameKeys(issueKeys(out), liveTodo, liveDone, archIssue) {
		t.Fatalf("include_archived=1 list: %d keys=%v want [%s %s %s]", code, issueKeys(out), liveTodo, liveDone, archIssue)
	}
	rows := out["issues"].([]any)
	liveRow := rows[0].(map[string]any)
	if _, has := liveRow["archived_at"]; has {
		t.Fatalf("live row should omit archived_at: %v", liveRow)
	}
	archRow := rows[2].(map[string]any)
	if at, _ := archRow["archived_at"].(string); at == "" {
		t.Fatalf("archived row missing archived_at: %v", archRow)
	}
	if u, _ := archRow["unopened"].(bool); u {
		t.Fatalf("archived row must not be unopened: %v", archRow)
	}
	counts := out["counts"].(map[string]any)
	if counts["archived"] != float64(1) || counts["wip"] != float64(0) {
		t.Fatalf("counts with include_archived=1: %v", counts)
	}
	epics := out["epics"].([]any)
	if len(epics) != 1 || epics[0].(map[string]any)["total"] != float64(2) {
		t.Fatalf("epics[] must stay live-only (total=2): %v", epics)
	}

	// 3. status=archived and status=10-archived return ONLY archived rows (even without include_archived=1).
	for _, st := range []string{"archived", "10-archived"} {
		code, out = call(t, e, tid, http.MethodGet, "/v1/view/issues?epic=SPL-1&status="+st, dev, nil)
		if code != http.StatusOK || !sameKeys(issueKeys(out), archIssue) {
			t.Fatalf("status=%s: %d keys=%v out=%v", st, code, issueKeys(out), out)
		}
	}

	// 4. status=non-archived with include_archived=1 returns ONLY live rows.
	code, out = call(t, e, tid, http.MethodGet, "/v1/view/issues?epic=SPL-1&include_archived=1&status=non-archived&sort=number&dir=asc", dev, nil)
	if code != http.StatusOK || !sameKeys(issueKeys(out), liveTodo, liveDone) {
		t.Fatalf("status=non-archived: %d keys=%v out=%v", code, issueKeys(out), out)
	}

	// 5. status=wip with include_archived=1 excludes archived rows even if their stored status was wip.
	code, out = call(t, e, tid, http.MethodGet, "/v1/view/issues?epic=SPL-1&include_archived=1&status=wip", dev, nil)
	if code != http.StatusOK || len(issueKeys(out)) != 0 {
		t.Fatalf("status=wip with include_archived=1 should exclude archived wip row: %d keys=%v", code, issueKeys(out))
	}

	// 6. sort=status places archived after done (10-archived > 09-done).
	code, out = call(t, e, tid, http.MethodGet, "/v1/view/issues?epic=SPL-1&include_archived=1&sort=status&dir=asc", dev, nil)
	if code != http.StatusOK || !sameKeys(issueKeys(out), liveTodo, liveDone, archIssue) {
		t.Fatalf("sort=status asc: %d keys=%v", code, issueKeys(out))
	}

	// 7. GET /v1/view/issues/{ref}: default stays 404 on archived; ?include_archived=1 returns 200 with archived_at.
	if c, _ := call(t, e, tid, http.MethodGet, "/v1/view/issues/"+archIssue, dev, nil); c != http.StatusNotFound {
		t.Fatalf("default get archived: %d want 404", c)
	}
	code, out = call(t, e, tid, http.MethodGet, "/v1/view/issues/"+archIssue+"?include_archived=1", dev, nil)
	if code != http.StatusOK {
		t.Fatalf("get archived with include_archived=1: %d %v", code, out)
	}
	got := issueOf(t, out)
	if at, _ := got["archived_at"].(string); at == "" || got["epic"] != "SPL-1" {
		t.Fatalf("get archived body: %v", got)
	}
	if u, _ := got["unopened"].(bool); u {
		t.Fatalf("get archived must not be unopened: %v", got)
	}
	if c, _ := call(t, e, tid, http.MethodGet, "/v1/view/issues/"+delIssue+"?include_archived=1", dev, nil); c != http.StatusNotFound {
		t.Fatalf("get deleted with include_archived=1: %d want 404", c)
	}

	// 8. History of archived row works with ?include_archived=1.
	code, out = call(t, e, tid, http.MethodGet, "/v1/view/issues/"+archIssue+"/history?include_archived=1", dev, nil)
	if code != http.StatusOK || len(out["events"].([]any)) == 0 {
		t.Fatalf("history archived: %d %v", code, out)
	}

	// 9. Unarchive clears archived_at and restores row into default list.
	if c, o := call(t, e, tid, http.MethodPost, "/v1/issues/"+archIssue+"/unarchive", admin, nil); c != http.StatusOK {
		t.Fatalf("unarchive: %d %v", c, o)
	} else if _, has := issueOf(t, o)["archived_at"]; has {
		t.Fatalf("unarchive answer should omit archived_at: %v", o)
	}
	code, out = call(t, e, tid, http.MethodGet, "/v1/view/issues?epic=SPL-1&sort=number&dir=asc", dev, nil)
	if code != http.StatusOK || !sameKeys(issueKeys(out), liveTodo, liveDone, archIssue) {
		t.Fatalf("after unarchive default list: %d keys=%v", code, issueKeys(out))
	}
	_ = context.Background()
}
