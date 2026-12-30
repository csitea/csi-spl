package hub_test

import (
	"context"
	"errors"
	"maps"
	"strings"
	"testing"
	"time"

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

// epicReads counts the lists a store serves; fail makes each one fail.
type epicReads struct {
	n    int
	fail bool
}

func (r *epicReads) read() error {
	r.n++
	if r.fail {
		return errors.New("read failed")
	}
	return nil
}

type epicReadsMemory struct {
	*store.Memory
	r *epicReads
}

func (s epicReadsMemory) ListIssues(ctx context.Context, tenant string) ([]store.Issue, error) {
	if err := s.r.read(); err != nil {
		return nil, err
	}
	return s.Memory.ListIssues(ctx, tenant)
}

type epicReadsPostgres struct {
	*store.Postgres
	r *epicReads
}

func (s epicReadsPostgres) ListIssueSheet(ctx context.Context, tenant string) ([]store.Issue, error) {
	if err := s.r.read(); err != nil {
		return nil, err
	}
	return s.Postgres.ListIssueSheet(ctx, tenant)
}

// Spec 135 section 12.5: `epic` is required only where the issue's own
// workspace has an open one to choose. RED CONTROL: drop hasOpenEpic's answer
// in checkIssueAttrs, "no epic at all" and the closed ones answer 400.
func TestIssueRequiredAttrsOpenEpic(t *testing.T) {
	r := &epicReads{}
	eachIssueDoor(t, func(t *testing.T, e *env, tid string, do issueDoor) {
		*r = epicReads{}
		five := func(over obj) obj {
			b := obj{"title": "x", "attr_context": "a", "attr_scope": "b", "attr_acceptance": "c", "attr_anchor": "d", "attr_type": "Bug"}
			maps.Copy(b, over)
			return b
		}
		want := func(what, tok, miss string, body obj) {
			t.Helper()
			out, got := do("create", "", body)
			detail, _ := out["detail"].(string)
			if got != tok || miss != "" && !strings.Contains(detail, "missing: "+miss+". ") {
				t.Errorf("%s: %q %q, want %q missing %q", what, got, detail, tok, miss)
			}
		}
		epic := func(tenant, kind string) store.Issue {
			t.Helper()
			i, err := e.st.(store.Issues).CreateIssue(context.Background(), store.Issue{TenantID: tenant, Title: "e", Kind: kind,
				TaskID: uuidV4(), Discussions: []string{store.IssueDiscussionDefault(tenant)}, CreatedBy: "HUM-1"}, time.Now().UTC())
			if err != nil {
				t.Fatal(err)
			}
			return i
		}
		move := func(i store.Issue, status string) {
			t.Helper()
			if _, err := e.st.(store.Issues).UpdateIssue(context.Background(), tid, i.Number, store.IssuePatch{Status: &status}, "HUM-1", time.Now().UTC()); err != nil {
				t.Fatal(err)
			}
		}
		const refused = "issue_attrs_required"
		want("no epic at all", "", "", five(nil))
		want("no epic at all, the others stay required", refused, "Context / Why", five(obj{"attr_context": nil}))
		other, _ := e.tenant()
		epic(other, store.IssueKindEpic)
		want("an open epic in another workspace", "", "", five(nil))
		move(epic(tid, store.IssueKindEpic), store.IssueDone)
		want("only a done epic", "", "", five(nil))
		move(epic(tid, store.IssueKindEpic), store.IssueDiss)
		want("only discarded and done epics", "", "", five(nil))
		open := epic(tid, store.IssueKindFeature)
		want("an open feature counts", refused, "epic", five(nil))
		move(open, store.IssueDone)
		open = epic(tid, store.IssueKindEpic)
		want("one open epic", refused, "epic", five(nil))
		was := r.n
		want("its epic named", "", "", five(obj{"epic": open.Key()}))
		if r.n != was {
			t.Errorf("a create that names its epic read the issues %d times, want 0", r.n-was)
		}
		r.fail = true
		want("a failed read", "internal", "", five(nil))
		r.fail = false
	}, func(o *hub.Options) {
		o.IssueAttrs = hub.IssueAttrsRequired
		switch s := o.Store.(type) {
		case *store.Memory:
			o.Store = epicReadsMemory{s, r}
		case *store.Postgres:
			o.Store = epicReadsPostgres{s, r}
		}
	})
}
