package hub

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-8205 owner add-on (HUM-10, t1 3bd6710e msg ba32ca1c): every required
// attribute has a default value, so none is ever null or empty, at the create
// (issueAttrsFill) and at a read (issueAttrsOf, issueJSON.attrs). Spec 135
// section 12.4.
//
// RED CONTROL: on af71db72 (before the defaults) none of these compile:
// issueAttrsFill, issueAttrsOf, IssueAttrDefault and issueJSON.Attrs do not
// exist, and a bare create keeps an empty description. Drop the
// issueAttrsFill call in createIssueOn and TestIssueAttrDefaultsCreate fails
// ("no default line").

func TestIssueAttrsFill(t *testing.T) {
	three := IssueAttrLines[:3]
	all := "Context / Why: a\nScope & Non-Goals: b\nAcceptance Criteria: c"
	def := func(n string) string { return n + ": " + IssueAttrDefault }
	cases := []struct{ name, desc, want string }{
		{"complete stays as it is", all, all},
		{"empty gets all three", "", def("Context / Why") + "\n" + def("Scope & Non-Goals") + "\n" + def("Acceptance Criteria")},
		{"blanks only gets all three", " \n\n", def("Context / Why") + "\n" + def("Scope & Non-Goals") + "\n" + def("Acceptance Criteria")},
		{"a missing line is appended after a blank line", "Context / Why: a\nScope & Non-Goals: b\n",
			"Context / Why: a\nScope & Non-Goals: b\n\n" + def("Acceptance Criteria")},
		{"the empty WUI template is filled in place", "Context / Why: \nScope & Non-Goals: \nAcceptance Criteria: \n",
			def("Context / Why") + "\n" + def("Scope & Non-Goals") + "\n" + def("Acceptance Criteria") + "\n"},
		{"a bold empty line is filled in place", "x\n- **Acceptance Criteria**:\nContext / Why: a\nScope & Non-Goals: b",
			"x\n- **Acceptance Criteria**: " + IssueAttrDefault + "\nContext / Why: a\nScope & Non-Goals: b"},
		{"CRLF keeps its CR", "Context / Why: a\r\nScope & Non-Goals: b\r\nAcceptance Criteria:\r\n",
			"Context / Why: a\r\nScope & Non-Goals: b\r\nAcceptance Criteria: " + IssueAttrDefault + "\r\n"},
		{"a value written in the text is no line", "We need Acceptance Criteria: later.\nContext / Why: a\nScope & Non-Goals: b",
			"We need Acceptance Criteria: later.\nContext / Why: a\nScope & Non-Goals: b\n\n" + def("Acceptance Criteria")},
	}
	for _, c := range cases {
		got := issueAttrsFill(c.desc, three)
		if got != c.want {
			t.Errorf("%s:\n got %q\nwant %q", c.name, got, c.want)
		}
		if miss := missingIssueAttrs(issueRequest{Title: sp("t"), Description: &got}, three, nil); miss != nil {
			t.Errorf("%s: still missing %q after the fill", c.name, miss)
		}
		if again := issueAttrsFill(got, three); again != got {
			t.Errorf("%s: a second fill changed it: %q", c.name, again)
		}
	}
}

func TestIssueAttrsOf(t *testing.T) {
	three := IssueAttrLines[:3]
	got := issueAttrsOf(store.Issue{Description: "Context / Why: a\nAcceptance Criteria: \n"}, three)
	want := map[string]string{"Context / Why": "a", "Scope & Non-Goals": IssueAttrDefault, "Acceptance Criteria": IssueAttrDefault}
	if len(got) != len(want) {
		t.Fatalf("attrs %v, want %v", got, want)
	}
	for k, v := range want {
		if got[k] != v {
			t.Errorf("attrs[%q] = %q, want %q", k, got[k], v)
		}
	}
	if m := issueAttrsOf(store.Issue{}, three); m["Acceptance Criteria"] != IssueAttrDefault {
		t.Errorf("an issue with no description: %v", m)
	}
	if m := issueAttrsOf(store.Issue{Labels: []string{store.IssueEpicLabel}}, three); m != nil {
		t.Errorf("an epic carries no attrs: %v", m)
	}
	// The wire: every required attribute is a non-empty string, never null.
	b, err := json.Marshal(toIssueJSON(store.Issue{TenantID: "t1", Number: 7}, func(int) (store.Issue, bool) { return store.Issue{}, false }))
	if err != nil {
		t.Fatal(err)
	}
	var w struct {
		Attrs map[string]*string `json:"attrs"`
	}
	if err := json.Unmarshal(b, &w); err != nil {
		t.Fatal(err)
	}
	for _, n := range IssueAttrLines {
		if v := w.Attrs[n]; v == nil || *v == "" {
			t.Errorf("issue JSON attrs[%q] is null or empty: %s", n, b)
		}
	}
}

// The create path: a new issue filed without its lines (a hub filer, the
// agent CLI, an empty WUI template) is stored with each default line; an
// epic is not; with the switch optional nothing is added.
func TestIssueAttrDefaultsCreate(t *testing.T) {
	r := newTaskRig(t)
	ctx := context.Background()
	create := func(title, desc string, labels []string) store.Issue {
		t.Helper()
		topic := r.post(t, "ops", "", "HUM-1", "discussion of "+title)
		ds := []string{topic}
		q := issueRequest{Title: &title, Discussions: &ds, Labels: &labels}
		if desc != "" {
			q.Description = &desc
		}
		i, ie := r.s.createIssue(ctx, r.tid, "HUM-1", q)
		if ie != nil {
			t.Fatalf("create %s: %+v", title, ie)
		}
		return i
	}
	r.s.o.IssueAttrs = IssueAttrsRequired
	bare := create("bare", "", nil)
	tpl := create("template", "## Source\nx\n\nContext / Why: the key is old\nScope & Non-Goals: \nAcceptance Criteria: \n", nil)
	epic := create("an epic", "", []string{store.IssueEpicLabel})
	r.s.o.IssueAttrs = IssueAttrsOptional
	off := create("off", "", nil)

	is := r.st.(store.Issues)
	get := func(i store.Issue) store.Issue {
		t.Helper()
		got, err := is.GetIssue(ctx, r.tid, i.Number)
		if err != nil {
			t.Fatalf("get %d: %v", i.Number, err)
		}
		return got
	}
	for _, i := range []store.Issue{bare, tpl} {
		d := get(i).Description
		for _, n := range IssueAttrLines {
			if _, ok := IssueAttrValue(d, n); !ok {
				t.Errorf("%q: no default line for %s in %q", i.Title, n, d)
			}
		}
	}
	if d := get(tpl).Description; !strings.Contains(d, "Context / Why: the key is old\nScope & Non-Goals: "+IssueAttrDefault+"\n") {
		t.Errorf("template: the given value is kept and the empty one filled in place: %q", d)
	}
	if d := get(epic).Description; d != "" {
		t.Errorf("epic got lines: %q", d)
	}
	if d := get(off).Description; d != "" {
		t.Errorf("optional switch added lines: %q", d)
	}
	// An issue whose description lost its lines later reads with the default.
	if a := issueAttrsOf(get(off), IssueAttrLines); a["Acceptance Criteria"] != IssueAttrDefault {
		t.Errorf("read default: %v", a)
	}
}

// SPL-8206, SPL-8207: an issue stored before its attribute existed reads back the
// default, never empty, and a given value is read as written. RED with the
// default removed from issueAttrsOf.
func TestIssueRequiredAttrsOldIssueReads(t *testing.T) {
	old := "Context / Why: a\nScope & Non-Goals: b\nAcceptance Criteria: c\n"
	none := func(int) (store.Issue, bool) { return store.Issue{}, false }
	for _, name := range []string{"Traceability anchor", "Type & Priority"} {
		if v := toIssueJSON(store.Issue{TenantID: "t1", Number: 7, Description: old}, none).Attrs[name]; v != IssueAttrDefault {
			t.Errorf("%s of an old issue = %q, want %q", name, v, IssueAttrDefault)
		}
	}
	if v := toIssueJSON(store.Issue{TenantID: "t1", Number: 7, Description: old + "Traceability anchor: given\n"}, none).Attrs["Traceability anchor"]; v != "given" {
		t.Errorf("anchor given = %q", v)
	}
}

// SPL-9355, spec 135 section 14.4: what an unset field reads from its line.
func TestIssueFieldsFallback(t *testing.T) {
	const dod = "Definition of Done:\r\n- [x] **GO given**: "
	for _, c := range []struct {
		desc string
		of   func(store.IssueFields) string
		want string
	}{
		{"Type & Priority: Feature", func(f store.IssueFields) string { return f.AttrType }, "Feature"},
		{"Type & Priority: Bug, prio 2\r\nx", func(f store.IssueFields) string { return f.AttrType }, "Bug"},
		{"**Type & Priority**: Chore (a note)", func(f store.IssueFields) string { return f.AttrType }, "Chore"},
		{"Type & Priority: feature, prio 2", func(f store.IssueFields) string { return f.AttrType }, IssueAttrDefault},
		{"Type & Priority: Bugfix", func(f store.IssueFields) string { return f.AttrType }, IssueAttrDefault},
		{"Type & Priority: Feature/Bug", func(f store.IssueFields) string { return f.AttrType }, IssueAttrDefault},
		{"Type & Priority: a Bug", func(f store.IssueFields) string { return f.AttrType }, IssueAttrDefault},
		{"Context / Why:\nContext / Why: b\nContext / Why: c", func(f store.IssueFields) string { return f.AttrContext }, "b"},
		{"GO given: no block", func(f store.IssueFields) string { return f.DodGo }, IssueAttrDefault},
		{dod + "a\r\n- GO given: b\r\n", func(f store.IssueFields) string { return f.DodGo }, "b"},
		{dod + "pending\r\n", func(f store.IssueFields) string { return f.DodGo }, "pending"},
		{dod + "\r\n", func(f store.IssueFields) string { return f.DodGo }, IssueAttrDefault},
	} {
		if got := c.of(issueFieldsOf(store.Issue{Description: c.desc})); got != c.want {
			t.Errorf("%q reads %q, want %q", c.desc, got, c.want)
		}
	}
}
