package hub

import (
	"context"
	"encoding/json"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-8205 owner add-on (HUM-10, t1 3bd6710e msg ba32ca1c): every required
// attribute has a default value, so none is ever null or empty, at the create
// (its field) and at a read (issueAttrsOf, issueJSON.attrs). Spec 135
// section 12.4.

// SPL-9355, spec 135 section 14.4: the edges of rules 1 and 2 that need no
// store; was is the description before, set the fields before. No case may
// change the description.
func TestIssueFollowLines(t *testing.T) {
	review := func(v string) string {
		return "Definition of Done:\r\n- [x] **Review passed**: " + v + "\r\n- Deployed: yes\r\n"
	}
	for _, c := range []struct{ name, was, desc, field, set, send, want string }{
		{"a placeholder fills an unset field", "", review("pending"), "dod_review", "", "", "pending"},
		{"a placeholder replaces a placeholder", review("pending"), review("tbd"), "dod_review", "pending", "", "tbd"},
		{"evidence replaces a placeholder", review("pending"), review("PASS"), "dod_review", "pending", "", "PASS"},
		{"a line that stays leaves the field", review("PASS"), review("PASS") + "x", "dod_review", "by hand", "", "by hand"},
		{"an emptied line leaves the field", review("PASS"), review(""), "dod_review", "PASS", "", "PASS"},
		{"the type follows its first word", "Type & Priority: Bug", "Type & Priority: Chore, prio 2", "attr_type", "Bug", "", "Chore"},
		{"no type leaves the type", "Type & Priority: Bug", "Type & Priority: Bugfix", "attr_type", "Bug", "", "Bug"},
		{"a removed line leaves an unset field", review("PASS"), "", "dod_review", IssueAttrDefault, "", IssueAttrDefault},
		{"a placeholder over an unset field's value", review("PASS"), review("pending"), "dod_review", IssueAttrDefault, "", "pending"},
		{"a cleared field leaves its line", "", review("PASS 1a2b"), "dod_review", "PASS", " ", IssueAttrDefault},
		{"cleared by the default's name", "", "Context / Why: a\r\n- **Context / Why:** b", "attr_context", "", "To be defined", IssueAttrDefault},
	} {
		i, p := store.Issue{Description: c.desc}, store.IssueFieldsPatch{}
		for _, l := range issueFieldLines {
			if l.name == c.field {
				*l.of(&i.IssueFields) = c.set
			}
		}
		if c.send != "" {
			i.IssueFields = store.IssueFields{AttrContext: c.send, DodReview: c.send}
			p.AttrContext, p.DodReview = &c.send, &c.send
		}
		issueFollowLines(p, c.was, &i)
		for _, l := range issueFieldLines {
			if got := *l.of(&i.IssueFields); l.name == c.field && got != c.want {
				t.Errorf("%s: %s = %q, want %q", c.name, c.field, got, c.want)
			}
		}
		if i.Description != c.desc {
			t.Errorf("%s: description\n got %q\nwant %q", c.name, i.Description, c.desc)
		}
	}
}

func TestIssueAttrsOf(t *testing.T) {
	three := IssueAttrLines[:3]
	got := issueAttrsOf(store.Issue{Description: "Scope & Non-Goals: a line\n", IssueFields: store.IssueFields{AttrContext: "a"}}, three)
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

// The create path: an issue filed without its lines stores its description as
// it came and each field as the default (until SPL-9355 P2-03c the hub wrote
// default lines into it).
func TestIssueAttrDefaultsCreate(t *testing.T) {
	r := newTaskRig(t)
	r.s.o.IssueAttrs = IssueAttrsRequired // the switch under which the hub wrote the default lines; TestMain lowers it
	ctx := context.Background()
	for _, desc := range []string{"", "## Source\nx\n\nContext / Why: \nScope & Non-Goals: \n"} {
		title, ds := "bare", []string{r.post(t, "ops", "", "HUM-1", "a discussion")}
		i, ie := r.s.createIssue(ctx, r.tid, "HUM-1", issueRequest{Title: &title, Discussions: &ds, Description: &desc})
		if ie != nil {
			t.Fatal(ie)
		}
		got, err := r.st.(store.Issues).GetIssue(ctx, r.tid, i.Number)
		if err != nil {
			t.Fatal(err)
		}
		if got.Description != desc {
			t.Errorf("description %q, want it as sent: %q", got.Description, desc)
		}
		for _, l := range issueFieldLines {
			if v := *l.of(&got.IssueFields); v != IssueAttrDefault {
				t.Errorf("%s = %q, want %q", l.name, v, IssueAttrDefault)
			}
		}
	}
}

// SPL-8206, SPL-8207: an issue stored before its attribute existed reads back the
// default, never empty, also when only its line has a value (P2-08b), and a
// given value is read as written. RED with the default removed from
// issueFieldsOf.
func TestIssueRequiredAttrsOldIssueReads(t *testing.T) {
	old := "Context / Why: a\nScope & Non-Goals: b\nAcceptance Criteria: c\n"
	none := func(int) (store.Issue, bool) { return store.Issue{}, false }
	for _, name := range []string{"Traceability anchor", "Type & Priority"} {
		if v := toIssueJSON(store.Issue{TenantID: "t1", Number: 7, Description: old}, none).Attrs[name]; v != IssueAttrDefault {
			t.Errorf("%s of an old issue = %q, want %q", name, v, IssueAttrDefault)
		}
	}
	i := store.Issue{TenantID: "t1", Number: 7, Description: old + "Traceability anchor: a line\n"}
	for _, want := range []string{IssueAttrDefault, "given"} {
		if v := toIssueJSON(i, none).Attrs["Traceability anchor"]; v != want {
			t.Errorf("anchor = %q, want %q", v, want)
		}
		i.AttrAnchor = "given"
	}
}

// SPL-9355, spec 135 section 14.4: what a create's field takes from its
// line. The line alone, the field unset, reads as the default: the fallback is
// gone (row P2-08b).
func TestIssueFieldsFromLines(t *testing.T) {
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
		i := store.Issue{Description: c.desc}
		if got := c.of(issueFieldsOf(i)); got != IssueAttrDefault {
			t.Errorf("%q, the field unset, reads %q, want %q", c.desc, got, IssueAttrDefault)
		}
		issueFollowLines(store.IssueFieldsPatch{}, "", &i)
		if got := c.of(issueFieldsOf(i)); got != c.want {
			t.Errorf("%q gives %q, want %q", c.desc, got, c.want)
		}
	}
}
