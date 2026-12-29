package hub_test

import (
	"maps"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9355 row P2-07 (spec 135 section 14.6): both create doors refuse a new
// issue without its five attributes and name each missing one. RED CONTROL:
// take the checkIssueAttrs call out of a door, its cases answer 201.
func TestIssueRequiredAttrsDoors(t *testing.T) {
	const typ = "Type & Priority (Feature, Bug or Chore)"
	const all = "Context / Why; Scope & Non-Goals; Acceptance Criteria; Traceability anchor; " + typ
	eachIssueDoor(t, func(t *testing.T, e *env, tid string, do issueDoor) {
		key := func(what string, body obj) string {
			t.Helper()
			out, tok := do("create", "", body)
			if tok != "" {
				t.Fatalf("%s: %s %v", what, tok, out["detail"])
			}
			return issueOf(t, out)["key"].(string)
		}
		epic := key("an epic needs none", obj{"title": "e", "kind": "epic"})
		key("nor a feature", obj{"title": "f", "kind": "feature"})
		five := func(over obj) obj {
			b := obj{"title": "x", "epic": epic, "attr_context": "a", "attr_scope": "b", "attr_acceptance": "c", "attr_anchor": "d", "attr_type": "Bug"}
			maps.Copy(b, over)
			return b
		}
		lines := func(typ string) obj {
			return obj{"title": "x", "epic": epic, "description": "Context / Why: a\nScope & Non-Goals: b\nAcceptance Criteria: c\nTraceability anchor: d\nType & Priority: " + typ + "\n"}
		}
		blankOverLine := lines("Bug, prio 2")
		blankOverLine["attr_scope"] = ""
		link := "/t/" + store.IssueDiscussionDefault(tid)
		for _, c := range []struct {
			name, miss string
			body       obj
		}{
			{"nothing", all, obj{"title": "x", "epic": epic}},
			{"no context", "Context / Why", five(obj{"attr_context": nil})},
			{"a blank scope", "Scope & Non-Goals", five(obj{"attr_scope": " \n"})},
			{"the default as acceptance", "Acceptance Criteria", five(obj{"attr_acceptance": " To be defined "})},
			{"no anchor", "Traceability anchor", five(obj{"attr_anchor": nil})},
			{"no type", typ, five(obj{"attr_type": nil})},
			{"a type line in another spelling", typ, lines("bug, prio 2")},
			{"a blank field over its line", "Scope & Non-Goals", blankOverLine},
			{"no epic", "epic", five(obj{"epic": nil})},
			{"no discussion", "discussions", five(obj{"discussions": nil})},
			{"no Definition of Done, fields only", "", five(nil)},
			{"lines only", "", lines("Bug, prio 2")},
			{"the discussion as a link in attr_anchor", "", five(obj{"discussions": nil, "attr_anchor": "from " + link})},
		} {
			out, tok := do("create", "", c.body)
			detail, _ := out["detail"].(string)
			if c.miss == "" && tok != "" || c.miss != "" && (tok != "issue_attrs_required" || !strings.Contains(detail, "missing: "+c.miss+". ")) {
				t.Errorf("%s: %q %q, want missing %q", c.name, tok, detail, c.miss)
			}
		}
		if _, tok := do("create", "", five(obj{"attr_type": "Task"})); tok != "bad_issue" {
			t.Errorf("a type that is none of the three: %q, want bad_issue", tok)
		}
		key("a subtask needs none", obj{"title": "s", "parent": key("complete", five(nil))})
		if _, tok := do("update", oldIssue(t, e, tid, "no lines"), obj{"title": "y"}); tok != "" {
			t.Errorf("an update of an old issue: %s", tok)
		}
	}, func(o *hub.Options) { o.IssueAttrs = hub.IssueAttrsRequired })
}
