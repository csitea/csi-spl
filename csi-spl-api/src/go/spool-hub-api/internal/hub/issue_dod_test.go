package hub_test

import (
	"fmt"
	"maps"
	"net/http"
	"strings"
	"sync"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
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
	// 5. An edit that drops the block passes: the fields keep its values (P2-03d).
	if code, out := patch(cut, map[string]any{"description": "no block any more"}); code != 200 || issueOf(t, out)["dod_ac"] != ok[0] {
		t.Fatalf("drop block: %d %v", code, out)
	}
	if code, out := patch(cut, map[string]any{"status": "done"}); code != http.StatusConflict || !strings.Contains(said(out), `"Checks green"`) {
		t.Fatalf("block dropped, still gated: %d %v", code, out)
	}
	// 6. No block (an issue filed before SPL-8208): not gated.
	plain := post(map[string]any{"title": "plain", "epic": epic, "description": "Context / Why: old issue."})
	if code, out := patch(plain, map[string]any{"status": "done"}); code != 200 {
		t.Fatalf("no block: %d %v", code, out)
	}
}

// SPL-9355 row P2-03d (spec 135 section 14.4): the gate reads the dod_* fields
// the request leaves, on both doors, on memory and, with SPOOL_TEST_PG_DSN, on
// Postgres. RED CONTROL: the gate that read the description's block.
func TestIssueDoDGateFields(t *testing.T) {
	const incomplete, removed, unset = "dod_incomplete", "dod_removed", store.IssueFieldUnset
	ev := []string{"ac", "PASS", "GO", "CI", "sha", "lag 0"}
	pend := dodDesc("pending", "tbd", "n/a", "none", unset, "")
	blank := dodDesc(unset, unset, unset, unset, unset, "")
	// all is the six fields with evidence, changed by over.
	all := func(over obj) obj {
		f := obj{"dod_ac": "ac", "dod_review": "PASS", "dod_go": "GO", "dod_checks": "CI", "dod_trace": "sha", "dod_deploy": "lag 0"}
		maps.Copy(f, over)
		return f
	}
	none := obj{"dod_ac": "", "dod_review": "", "dod_go": "", "dod_checks": "", "dod_trace": "", "dod_deploy": unset}
	done := func(over obj) obj { b := obj{"status": "done"}; maps.Copy(b, over); return b }
	cases := []struct {
		name          string
		create, patch obj
		tok, missing  string // the refusal and, browser door, its list
		want          obj    // after the patch, refused or not
	}{
		{"one field set, the rest unset", obj{"dod_review": "PASS"}, done(nil), incomplete,
			"missing: AC verified, GO given, Checks green, Traceability complete, Deployed", obj{"status": "eval", "dod_review": "PASS"}},
		{"every field set, no block", all(nil), done(nil), "", "", obj{"status": "done"}},
		{"nothing set, no block", obj{"description": "old"}, done(nil), "", "", obj{"status": "done"}},
		{"a field cleared with the move", all(nil), done(obj{"dod_review": ""}), incomplete, "missing: Review passed (", obj{"status": "eval", "dod_review": "PASS"}},
		{"a field cleared, block kept", obj{"description": dodDesc(ev...)}, done(obj{"dod_review": ""}), incomplete, "missing: Review passed (", obj{"dod_review": "PASS"}},
		{"placeholders are no evidence", all(obj{"dod_ac": "pending", "dod_review": "TBD", "dod_go": "n/a", "dod_deploy": "To be defined later"}), done(nil), incomplete,
			"missing: AC verified, Review passed, GO given, Deployed (", nil},
		{"n/a with its why", all(obj{"dod_deploy": "n/a (docs only)"}), done(nil), "", "", obj{"status": "done"}},
		{"full block and the move in one", obj{"description": pend}, done(obj{"description": dodDesc(ev...)}), "", "", all(done(nil))},
		{"the last field and the move in one", all(obj{"dod_go": ""}), done(obj{"dod_go": "GO"}), "", "", obj{"status": "done"}},
		{"a pending block over evidence", all(nil), done(obj{"description": pend}), "", "", all(done(nil))},
		{"block dropped, values kept", obj{"description": dodDesc(ev...)}, obj{"description": "x"}, "", "", all(obj{"description": "x"})},
		{"block dropped with the move, evidence kept", obj{"description": dodDesc(ev...)}, done(obj{"description": "x"}), "", "", all(done(nil))},
		{"block with no values dropped with the move", obj{"description": blank}, done(obj{"description": "x"}), incomplete, "missing: AC verified, ", obj{"description": blank}},
		{"every field cleared, no block", all(nil), none, removed, "", all(nil)},
		{"every field cleared, the block dropped", obj{"description": dodDesc(ev...)}, func() obj { b := obj{"description": "x"}; maps.Copy(b, none); return b }(), removed, "", all(nil)},
		{"every field cleared, the block kept", obj{"description": dodDesc(ev...)}, none, "", "", obj{"dod_ac": unset}},
		{"every field cleared with the move, the block kept", obj{"description": dodDesc(ev...)}, done(none), incomplete, "missing: AC verified, ", obj{"status": "eval", "dod_ac": "ac"}},
		{"the only evidence made pending", obj{"dod_ac": "ac"}, obj{"dod_ac": "pending"}, "", "", obj{"dod_ac": "pending"}},
		{"another move", obj{"dod_review": "PASS"}, obj{"status": "wip"}, "", "", obj{"status": "wip"}},
		{"an epic", obj{"kind": "epic", "dod_review": "PASS"}, done(nil), "", "", obj{"status": "done"}},
	}
	eachIssueDoor(t, func(t *testing.T, e *env, tid string, do issueDoor) {
		check := func(name, ref string, patch obj, tok, missing string, want obj) {
			t.Helper()
			out, got := do("update", ref, patch)
			if got != tok || out != nil && !strings.Contains(fmt.Sprint(out), missing) {
				t.Errorf("%s: %q %v, want %q %q", name, got, out, tok, missing)
			}
			if out == nil || got != "" {
				out, _ = do("get", ref, nil)
			}
			if out["issue"] != nil { // a closed epic is archived: no single read
				wantFields(t, name, issueOf(t, out), want)
			}
		}
		for _, c := range cases {
			body := obj{"title": c.name}
			maps.Copy(body, c.create)
			out, tok := do("create", "", body)
			if tok != "" {
				t.Fatalf("%s: create: %s", c.name, tok)
			}
			check(c.name, issueOf(t, out)["key"].(string), c.patch, c.tok, c.missing, c.want)
		}
		// The fields unset (row P2-08b): the block gates, its lines are no evidence.
		check("lines only", oldIssue(t, e, tid, dodDesc(ev...)), done(nil), incomplete,
			"missing: AC verified, Review passed, GO given, Checks green, Traceability complete, Deployed (", unsetFields())
		check("lines only, then the fields", oldIssue(t, e, tid, dodDesc(ev...)), done(all(nil)), "", "", all(done(nil)))
	})
}

// The gate judges the row UpdateIssue has locked: when the clear came first,
// the move to done at the same time is refused. RED CONTROL: judge a GetIssue
// made before UpdateIssue.
func TestIssueDoDGateTwoAtOnce(t *testing.T) {
	e := followEnv(t)
	tid, _ := e.tenant()
	for range 40 {
		ref := linedIssue(t, e, tid, dodDesc("ac", "PASS", "GO", "CI", "sha", "lag 0"))
		var wg sync.WaitGroup
		var moved int
		var cleared obj
		wg.Add(2)
		go func() {
			defer wg.Done()
			moved, _ = call(t, e, tid, http.MethodPatch, "/v1/issues/"+ref, "HUM-1", obj{"status": "done"})
		}()
		go func() {
			defer wg.Done()
			_, cleared = call(t, e, tid, http.MethodPatch, "/v1/issues/"+ref, "HUM-1", obj{"dod_review": ""})
		}()
		wg.Wait()
		if first := issueOf(t, cleared)["status"] != "done"; first != (moved == http.StatusConflict) {
			t.Fatalf("dod_review cleared before the move: %v, the move: %d", first, moved)
		}
	}
}
