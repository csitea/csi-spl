package hub_test

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// SPL-9355 row P2-03 (spec 135 sections 14.4 and 14.6): the browser door and
// the agent door take the 11 issue fields and answer them on a single issue,
// never on a list row. RED CONTROLS: swap two json tags of issueFieldsRequest,
// of issueFieldsJSON, or of both (the store read below); drop the fallback of
// issueFieldsOf (an old issue's attr_context reads unset).

type obj = map[string]any

// issueDoor is one door: op is create, update, get or list; tok is its refusal.
type issueDoor func(op, ref string, body obj) (out obj, tok string)

func eachIssueDoor(t *testing.T, run func(t *testing.T, e *env, tid string, do issueDoor), mut ...func(*hub.Options)) {
	browser := func(t *testing.T, e *env, tid string) issueDoor {
		return func(op, ref string, body obj) (obj, string) {
			m, path := http.MethodGet, "/v1/view/issues/"+ref
			switch op {
			case "create":
				m, path = http.MethodPost, "/v1/issues"
			case "update":
				m, path = http.MethodPatch, "/v1/issues/"+ref
			case "list":
				path = "/v1/view/issues"
			}
			_, out := call(t, e, tid, m, path, "HUM-1", body)
			tok, _ := out["error"].(string)
			return out, tok
		}
	}
	agent := func(t *testing.T, e *env, tid string) issueDoor {
		a := e.box(tid, "box-a", "CLE-07")
		e.pin(tid, a)
		s, err := a.c.Dial(context.Background(), wire.RoleBox)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { closeWait(s) })
		return func(op, ref string, body obj) (obj, string) {
			in := action.IssueArgs{Op: op, As: "CLE-07", Ref: ref, Hub: a.c}
			if body != nil {
				raw, _ := json.Marshal(body)
				in.Issue = withDefaultDiscussion(tid, op, raw)
			}
			raw, err := action.Issue(context.Background(), a.cfg, in)
			var he *hubclient.HubError
			if errors.As(err, &he) {
				return obj{"detail": he.Detail}, he.Token
			}
			out := obj{}
			if err != nil || json.Unmarshal(raw, &out) != nil {
				t.Fatalf("%s: %v %s", op, err, raw)
			}
			return out, ""
		}
	}
	for name, open := range map[string]func(*testing.T, *env, string) issueDoor{"browser": browser, "agent": agent} {
		t.Run(name, func(t *testing.T) {
			e := followEnv(t, mut...)
			tid, _ := e.tenant()
			run(t, e, tid, open(t, e, tid))
		})
	}
}

// fieldSet is a different value for each field, typ for attr_type.
func fieldSet(pre, typ string) obj {
	return obj{"attr_context": pre + "context", "attr_scope": pre + "scope", "attr_acceptance": pre + "acceptance",
		"attr_anchor": pre + "anchor", "attr_type": typ, "dod_ac": pre + "ac", "dod_review": pre + "review", "dod_go": pre + "go",
		"dod_checks": pre + "checks", "dod_trace": pre + "trace", "dod_deploy": pre + "deploy"}
}

func wantFields(t *testing.T, what string, got, want obj) {
	t.Helper()
	for k, v := range want {
		if got[k] != v {
			t.Errorf("%s: %s = %v, want %q", what, k, got[k], v)
		}
	}
}

// storedFields reads the row's columns, each named here: two tags swapped in the
// request and in the answer alike would cancel out on the wire.
func storedFields(t *testing.T, e *env, tid string, n int) obj {
	t.Helper()
	i, err := e.st.(store.Issues).GetIssue(context.Background(), tid, n)
	if err != nil {
		t.Fatal(err)
	}
	return obj{"attr_context": i.AttrContext, "attr_scope": i.AttrScope, "attr_acceptance": i.AttrAcceptance,
		"attr_anchor": i.AttrAnchor, "attr_type": i.AttrType, "dod_ac": i.DodAC, "dod_review": i.DodReview, "dod_go": i.DodGo,
		"dod_checks": i.DodChecks, "dod_trace": i.DodTrace, "dod_deploy": i.DodDeploy}
}

func TestIssueFieldsSetAndBlank(t *testing.T) {
	eachIssueDoor(t, func(t *testing.T, e *env, tid string, do issueDoor) {
		for _, step := range []struct {
			op   string
			want obj
		}{{"create", fieldSet("c-", "Bug")}, {"update", fieldSet("u-", "Chore")}} {
			body := obj{"title": "Fields", "priority": 2}
			for k, v := range step.want {
				body[k] = v
			}
			out, tok := do(step.op, "SPL-1", body)
			if tok != "" {
				t.Fatalf("%s: %s", step.op, tok)
			}
			wantFields(t, step.op, issueOf(t, out), step.want)
			wantFields(t, step.op+", stored", storedFields(t, e, tid, 1), step.want)
			out, _ = do("get", "SPL-1", nil)
			got := issueOf(t, out)
			wantFields(t, "get after "+step.op, got, step.want)
			wantFields(t, "attrs after "+step.op, got["attrs"].(obj), obj{"Context / Why": step.want["attr_context"],
				"Scope & Non-Goals": step.want["attr_scope"], "Acceptance Criteria": step.want["attr_acceptance"],
				"Traceability anchor": step.want["attr_anchor"], "Type & Priority": step.want["attr_type"].(string) + ", prio 2"})
		}
		want := fieldSet("u-", store.IssueFieldUnset)
		want["attr_scope"], want["dod_go"] = store.IssueFieldUnset, store.IssueFieldUnset
		out, tok := do("update", "SPL-1", obj{"attr_scope": "", "dod_go": " \n", "attr_type": ""})
		if tok != "" {
			t.Fatalf("blank: %s", tok)
		}
		wantFields(t, "blank", issueOf(t, out), want)
		wantFields(t, "blank attrs", issueOf(t, out)["attrs"].(obj), obj{"Type & Priority": store.IssueFieldUnset})
	})
}

func TestIssueFieldsRefused(t *testing.T) {
	eachIssueDoor(t, func(t *testing.T, e *env, tid string, do issueDoor) {
		full := strings.Repeat("ä", store.IssueDescriptionMax)
		if _, tok := do("create", "", obj{"title": "x", "dod_trace": full, "attr_type": "Feature"}); tok != "" {
			t.Fatalf("%d characters: %s", store.IssueDescriptionMax, tok)
		}
		for _, bad := range []obj{{"attr_type": "bug"}, {"attr_type": "Task"}, {"attr_type": "Bug, prio 2"},
			{"attr_context": full + "x"}, {"dod_deploy": full + "x"}} {
			for _, op := range []string{"create", "update"} {
				bad["title"] = "y"
				if _, tok := do(op, "SPL-1", bad); tok != "bad_issue" {
					t.Errorf("%s %.60v: %q, want bad_issue", op, bad, tok)
				}
			}
		}
		wantFields(t, "after the refusals", storedFields(t, e, tid, 1), obj{"attr_type": "Feature", "dod_trace": full, "attr_context": store.IssueFieldUnset})
	})
}

// A cleared field writes "to be defined" over its line's value; when that takes
// the description past the limit the update is refused and the row stays as it
// was. RED CONTROL: skip the length check of description in store checkIssue; on
// Postgres also drop issues_description_check, which refuses it on its own.
func TestIssueFieldsClearPastMax(t *testing.T) {
	eachIssueDoor(t, func(t *testing.T, e *env, tid string, do issueDoor) {
		head := "Context / Why: why\n\nDefinition of Done:\n- Review passed: ok\n"
		// The clear of "ok" passes the limit by one character.
		grow := len(store.IssueFieldUnset) - len("ok")
		fit := head + strings.Repeat("ä", store.IssueDescriptionMax-grow-len(head))
		desc := fit + "ä"
		if _, tok := do("create", "", obj{"title": "x", "description": desc}); tok != "" {
			t.Fatalf("create: %s", tok)
		}
		kept := func(what, desc string, want obj) {
			t.Helper()
			i, err := e.st.(store.Issues).GetIssue(context.Background(), tid, 1)
			if err != nil {
				t.Fatal(err)
			}
			if i.Description != desc {
				t.Errorf("%s: the stored description changed: %d bytes, want %d", what, len(i.Description), len(desc))
			}
			wantFields(t, what, storedFields(t, e, tid, 1), want)
		}
		was := obj{"attr_context": "why", "dod_review": "ok"}
		if _, tok := do("update", "SPL-1", obj{"dod_review": ""}); tok != "bad_issue" {
			t.Errorf("clear past the limit: %q, want bad_issue", tok)
		}
		kept("after the refusal", desc, was)
		if st, out := call(t, e, tid, http.MethodPatch, "/v1/issues/SPL-1", "HUM-1", obj{"dod_review": ""}); st != http.StatusBadRequest || out["error"] != "bad_issue" {
			t.Errorf("clear past the limit: %d %v, want 400 bad_issue", st, out["error"])
		}
		kept("after the 400", desc, was)
		// One character less and the same clear fits exactly.
		if _, tok := do("update", "SPL-1", obj{"description": fit}); tok != "" {
			t.Fatalf("shorten: %s", tok)
		}
		if _, tok := do("update", "SPL-1", obj{"dod_review": ""}); tok != "" {
			t.Errorf("clear up to the limit: %s", tok)
		}
		kept("cleared at the limit", strings.Replace(fit, "passed: ok", "passed: "+store.IssueFieldUnset, 1),
			obj{"attr_context": "why", "dod_review": store.IssueFieldUnset})
	})
}

func TestIssueFieldsOldIssueAndList(t *testing.T) {
	eachIssueDoor(t, func(t *testing.T, e *env, tid string, do issueDoor) {
		oldIssue(t, e, tid, linesOf(fieldSet("l-", "Bug, prio 1")))
		if _, tok := do("create", "", obj{"title": "epic", "kind": "epic"}); tok != "" {
			t.Fatal(tok)
		}
		want := fieldSet("l-", "Bug")
		out, _ := do("get", "SPL-1", nil)
		wantFields(t, "lines only", issueOf(t, out), want)
		want["dod_review"] = "the field"
		out, _ = do("update", "SPL-1", obj{"dod_review": "the field"})
		wantFields(t, "a field over its line", issueOf(t, out), want)
		out, _ = do("get", "SPL-2", nil)
		if ep := issueOf(t, out); ep["attr_context"] != store.IssueFieldUnset || ep["attrs"] != nil {
			t.Errorf("an epic answers attr_context %v, attrs %v", ep["attr_context"], ep["attrs"])
		}
		out, _ = do("list", "", nil)
		rows, _ := out["issues"].([]any)
		if len(rows) != 2 {
			t.Fatalf("list: %v", out)
		}
		for _, r := range rows {
			for _, f := range append(store.IssueFieldNames[:], "attrs") {
				if v, ok := r.(obj)[f]; ok {
					t.Errorf("list row %v answers %s = %v", r.(obj)["key"], f, v)
				}
			}
		}
	})
}
