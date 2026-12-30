package hub_test

import (
	"context"
	"maps"
	"net/http"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9355 row P2-03c and P2-08b (spec 135 section 14.4, rule 2): a field
// follows its line in description, and nothing writes the line, on memory and,
// with SPOOL_TEST_PG_DSN, on Postgres. RED CONTROLS, each in issueFollowLines: no
// line is taken; an unset field takes its removed line; a placeholder
// replaces a value; a cleared field clears its line. For the two at once: the
// function runs on a read made before UpdateIssue instead of the locked row.

// linesOf is a description with all 11 lines.
func linesOf(v obj) string {
	s := ""
	for _, l := range [][2]string{{"Context / Why", "attr_context"}, {"Scope & Non-Goals", "attr_scope"}, {"Acceptance Criteria", "attr_acceptance"},
		{"Traceability anchor", "attr_anchor"}, {"Type & Priority", "attr_type"}, {"\nDefinition of Done:\n- AC verified", "dod_ac"},
		{"- Review passed", "dod_review"}, {"- GO given", "dod_go"}, {"- Checks green", "dod_checks"},
		{"- Traceability complete", "dod_trace"}, {"- Deployed", "dod_deploy"}} {
		s += l[0] + ": " + v[l[1]].(string) + "\n"
	}
	return s
}

// oldIssue stores an issue as the hub did before P2-03c: lines, unset fields.
func oldIssue(t *testing.T, e *env, tid, desc string) string {
	t.Helper()
	i, err := e.st.(store.Issues).CreateIssue(context.Background(), store.Issue{TenantID: tid, Title: "old", Description: desc,
		TaskID: uuidV4(), Discussions: []string{store.IssueDiscussionDefault(tid)}, CreatedBy: "HUM-1"}, time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}
	return i.Key()
}

// linedIssue creates an issue as a door does: its fields follow its lines.
func linedIssue(t *testing.T, e *env, tid, desc string) string {
	t.Helper()
	st, out := call(t, e, tid, http.MethodPost, "/v1/issues", "HUM-1", obj{"title": "lines", "description": desc})
	if st != http.StatusCreated {
		t.Fatalf("create: %d %v", st, out)
	}
	return issueOf(t, out)["key"].(string)
}

func TestIssueFieldsFollowLines(t *testing.T) {
	const gone = "no lines\n\nDefinition of Done:\n"
	old, pend, unset := fieldSet("l-", "Bug"), fieldSet("", "Task, prio 2"), unsetFields()
	for k := range pend {
		if k != "attr_type" {
			pend[k] = "pending"
		}
		if strings.HasPrefix(k, "attr_") && k != "attr_type" {
			pend[k] = store.IssueFieldUnset
		}
	}
	eachIssueDoor(t, func(t *testing.T, e *env, tid string, do issueDoor) {
		step := func(what, op, ref string, body, want obj, desc string) {
			t.Helper()
			out, tok := do(op, ref, body)
			if tok != "" {
				t.Fatalf("%s: %s", what, tok)
			}
			wantFields(t, what, issueOf(t, out), want)
			n, _ := store.ParseIssueRef(issueOf(t, out)["key"].(string))
			wantFields(t, what+", stored", storedFields(t, e, tid, n), want)
			if got := issueOf(t, out)["description"]; got != desc {
				t.Errorf("%s: description\n got %q\nwant %q", what, got, desc)
			}
		}
		step("create with lines only", "create", "", obj{"title": "x", "description": linesOf(old)}, old, linesOf(old))
		now := fieldSet("n-", "Chore")
		step("every line changed", "update", "SPL-1", obj{"description": linesOf(now)}, now, linesOf(now))
		step("placeholders over values", "update", "SPL-1", obj{"description": linesOf(pend)}, now, linesOf(pend))
		step("lines unchanged", "update", "SPL-1", obj{"title": "y", "description": linesOf(pend) + "more"}, now, linesOf(pend)+"more")
		step("lines removed", "update", "SPL-1", obj{"description": gone}, now, gone)

		step("removed, the fields unset", "update", oldIssue(t, e, tid, linesOf(old)), obj{"description": gone}, unset, gone)
		filled := maps.Clone(pend)
		filled["attr_type"] = store.IssueFieldUnset
		step("placeholders, the fields unset", "update", oldIssue(t, e, tid, linesOf(old)), obj{"description": linesOf(pend)}, filled, linesOf(pend))

		blank := obj{}
		for k := range old {
			blank[k] = ""
		}
		ref := linedIssue(t, e, tid, linesOf(old))
		step("every field cleared", "update", ref, blank, unset, linesOf(old))
		step("cleared, the lines unchanged", "update", ref, obj{"description": linesOf(old) + "more"}, unset, linesOf(old)+"more")
		step("cleared, then lines removed", "update", ref, obj{"description": gone}, unset, gone)
		one := fieldSet("l-", "Bug")
		one["dod_review"] = store.IssueFieldUnset
		ref = linedIssue(t, e, tid, linesOf(old))
		if _, tok := do("update", ref, obj{"dod_review": ""}); tok != "" {
			t.Fatal(tok)
		}
		out, _ := do("get", ref, nil)
		wantFields(t, "dod_review cleared, the rest as it was", issueOf(t, out), one)
		blank["title"], blank["description"] = "z", linesOf(old)
		step("create, fields blank over lines", "create", "", blank, unset, linesOf(old))
	})
}

func TestIssueFieldsFollowTwoAtOnce(t *testing.T) {
	e := followEnv(t)
	tid, _ := e.tenant()
	was := fieldSet("l-", "Bug")
	for range 15 {
		ref := linedIssue(t, e, tid, linesOf(was))
		var wg sync.WaitGroup
		for _, body := range []obj{{"dod_review": ""}, {"attr_context": ""}, {"attr_scope": "by field"}, {"dod_go": ""}} {
			wg.Add(1)
			go func() {
				defer wg.Done()
				if st, out := call(t, e, tid, http.MethodPatch, "/v1/issues/"+ref, "HUM-1", body); st != http.StatusOK {
					t.Errorf("%v: %d %v", body, st, out)
				}
			}()
		}
		wg.Wait()
		want := fieldSet("l-", "Bug")
		want["attr_scope"] = "by field"
		want["dod_review"], want["attr_context"], want["dod_go"] = store.IssueFieldUnset, store.IssueFieldUnset, store.IssueFieldUnset
		_, out := call(t, e, tid, http.MethodGet, "/v1/view/issues/"+ref, "HUM-1", nil)
		wantFields(t, "after four at once", issueOf(t, out), want)
		if t.Failed() {
			return
		}
	}
}
