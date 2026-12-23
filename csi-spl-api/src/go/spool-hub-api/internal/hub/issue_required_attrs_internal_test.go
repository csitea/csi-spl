package hub

import (
	"context"
	"os"
	"strings"
	"testing"
)

// TestMain lowers the required issue attributes (SPL-8203) to optional for
// this package's suites: they create bare issues to test other things. The
// tests of the rule itself set Options.IssueAttrs = IssueAttrsRequired.
func TestMain(m *testing.M) {
	issueAttrsDefault = IssueAttrsOptional
	os.Exit(m.Run())
}

// ctxDesc is SPL-8203's own description, the reference example of the
// phase 1 format (its other lines belong to SPL-8204..8207).
const ctxDesc = "## Source\n/t/457d4cd2-7ab5-4bc4-915f-d6f13cafef69\n\n" +
	"Context / Why: the owner cannot trace what agents do from the discussions to the issues.\n" +
	"Scope & Non-Goals: in scope: a required Context / Why value.\n" +
	"Acceptance Criteria: a create without the line is named missing.\n" +
	"Traceability anchor: epic SPL-2383, spec csi-spl-doc/specs/135-work-process, discussion /t/457d4cd2-7ab5-4bc4-915f-d6f13cafef69\n" +
	"Type & Priority: feature, prio 2\n"

func sp(v string) *string { return &v }

// The live rule of SPL-8203: the Context / Why line.
func TestMissingIssueAttrsContextWhy(t *testing.T) {
	if len(IssueAttrLines) == 0 || IssueAttrLines[0] != "Context / Why" {
		t.Fatalf("IssueAttrLines must start with Context / Why: %q", IssueAttrLines)
	}
	// Its own list: a line the other attribute lanes append changes nothing here.
	lines := []string{"Context / Why"}
	q := func(desc string) issueRequest { return issueRequest{Title: sp("t"), Description: sp(desc)} }
	ctx := []string{"Context / Why"}
	cases := []struct {
		name string
		q    issueRequest
		want []string
	}{
		{"present (the SPL-8203 reference)", q(ctxDesc), nil},
		{"absent", q(strings.Replace(ctxDesc, "Context / Why:", "Why:", 1)), ctx},
		{"no description at all", issueRequest{Title: sp("t")}, ctx},
		{"an empty value is missing", q("Context / Why:   \nScope & Non-Goals: x"), ctx},
		{"the value on the next line is no value", q("Context / Why:\nbecause"), ctx},
		{"the empty WUI template is refused", q("Context / Why: \n"), ctx},
		{"a list marker and bold count", q("- **Context / Why:** the relay key is old"), nil},
		{"bold name, colon outside", q("* **Context / Why**: the relay key is old"), nil},
		{"the name in another case counts", q("context / why: the relay key is old"), nil},
		{"leading spaces count", q("   Context / Why: x"), nil},
		{"inside a sentence is no line", q("We need Context / Why: later."), ctx},
		{"a prefix word is no line", q("Old Context / Why: a"), ctx},
		{"a suffix word on the name is no line", q("Context / Whyever: a"), ctx},
		{"CRLF line ends", q("Title: t\r\nContext / Why: a\r\n"), nil},
		{"an epic is exempt", issueRequest{Title: sp("t"), Kind: sp("epic")}, nil},
		{"a feature is exempt", issueRequest{Title: sp("t"), Kind: sp("feature")}, nil},
		{"the epic label is exempt", issueRequest{Title: sp("t"), Labels: &[]string{"epic"}}, nil},
		{"kind issue is checked", issueRequest{Title: sp("t"), Kind: sp("issue")}, ctx},
	}
	for _, c := range cases {
		got := missingIssueAttrs(c.q, lines, nil)
		if strings.Join(got, "|") != strings.Join(c.want, "|") {
			t.Errorf("%s: missing %q, want %q", c.name, got, c.want)
		}
	}
}

// SPL-8204: the live list carries Scope & Non-Goals right after Context /
// Why, and a create with only the Context / Why line names it missing.
func TestIssueRequiredAttrsScope(t *testing.T) {
	if len(IssueAttrLines) < 2 || IssueAttrLines[1] != "Scope & Non-Goals" {
		t.Fatalf("IssueAttrLines[1] must be Scope & Non-Goals: %q", IssueAttrLines)
	}
	q := func(desc string) issueRequest { return issueRequest{Title: sp("t"), Description: sp(desc)} }
	scope := []string{"Scope & Non-Goals"}
	cases := []struct {
		name string
		q    issueRequest
		want []string
	}{
		{"the SPL-8203 reference has both", q(ctxDesc), nil},
		{"only Context / Why", q("Context / Why: a"), scope},
		{"an empty scope value", q("Context / Why: a\nScope & Non-Goals: \n"), scope},
		{"a bug's reproduction as the value", q("Context / Why: a\n- **Scope & Non-Goals:** repro: open /t/x; expected: 200, actual: 500"), nil},
		{"the name in another case", q("Context / Why: a\nscope & non-goals: x"), nil},
		{"both missing, in order", q("Title: t"), []string{"Context / Why", "Scope & Non-Goals"}},
	}
	// Its own two lines: a line the later attribute lanes append changes nothing here.
	for _, c := range cases {
		got := missingIssueAttrs(c.q, IssueAttrLines[:2], nil)
		if strings.Join(got, "|") != strings.Join(c.want, "|") {
			t.Errorf("%s: missing %q, want %q", c.name, got, c.want)
		}
	}
}

// SPL-8205: the live list carries Acceptance Criteria right after Scope &
// Non-Goals, and a create with only the first two lines names it missing.
func TestIssueRequiredAttrsAcceptance(t *testing.T) {
	if len(IssueAttrLines) < 3 || IssueAttrLines[2] != "Acceptance Criteria" {
		t.Fatalf("IssueAttrLines[2] must be Acceptance Criteria: %q", IssueAttrLines)
	}
	q := func(desc string) issueRequest { return issueRequest{Title: sp("t"), Description: sp(desc)} }
	two := "Context / Why: a\nScope & Non-Goals: b\n"
	ac := []string{"Acceptance Criteria"}
	cases := []struct {
		name string
		q    issueRequest
		want []string
	}{
		{"the SPL-8203 reference has all three", q(ctxDesc), nil},
		{"only the first two lines", q(two), ac},
		{"an empty criteria value", q(two + "Acceptance Criteria: \n"), ac},
		{"the value on the next line is no value", q(two + "Acceptance Criteria:\n- it works"), ac},
		{"a list marker and bold count", q(two + "- **Acceptance Criteria:** the test goes green"), nil},
		{"the name in another case", q(two + "acceptance criteria: x"), nil},
		{"a suffix word on the name is no line", q(two + "Acceptance Criterias: x"), ac},
		{"all three missing, in order", q("Title: t"), []string{"Context / Why", "Scope & Non-Goals", "Acceptance Criteria"}},
	}
	for _, c := range cases {
		got := missingIssueAttrs(c.q, IssueAttrLines[:3], nil)
		if strings.Join(got, "|") != strings.Join(c.want, "|") {
			t.Errorf("%s: missing %q, want %q", c.name, got, c.want)
		}
	}
}

// SPL-8206: the live list carries Traceability anchor after Acceptance
// Criteria, and the live checks name a create with no epic or no discussion.
func TestIssueRequiredAttrsAnchor(t *testing.T) {
	if len(IssueAttrLines) < 4 || IssueAttrLines[3] != "Traceability anchor" {
		t.Fatalf("IssueAttrLines[3] must be Traceability anchor: %q", IssueAttrLines)
	}
	const topic = "457d4cd2-7ab5-4bc4-915f-d6f13cafef69"
	three := "Context / Why: a\nScope & Non-Goals: b\nAcceptance Criteria: c\n"
	line := three + "Traceability anchor: the epic and its discussion\n"
	q := func(desc string, epic, parent *string, ds *[]string) issueRequest {
		return issueRequest{Title: sp("t"), Description: sp(desc), Epic: epic, Parent: parent, Discussions: ds}
	}
	ds := &[]string{topic}
	cases := []struct {
		name string
		q    issueRequest
		want string
	}{
		{"line, epic and discussion", q(line, sp("SPL-1"), nil, ds), ""},
		{"parent names the epic", q(line, nil, sp("SPL-1"), ds), ""},
		{"a /t/ link of the description stands in for the list", q(line+"/t/"+topic+"\n", sp("SPL-1"), nil, nil), ""},
		{"no line", q(three, sp("SPL-1"), nil, ds), "Traceability anchor"},
		{"an empty line", q(three+"Traceability anchor: \n", sp("SPL-1"), nil, ds), "Traceability anchor"},
		{"a suffix word on the name is no line", q(three+"Traceability anchors: x", sp("SPL-1"), nil, ds), "Traceability anchor"},
		{"no epic", q(line, nil, nil, ds), "epic"},
		{"a blank epic", q(line, sp(" "), sp(""), ds), "epic"},
		{"no discussion", q(line, sp("SPL-1"), nil, nil), "discussions"},
		{"an empty list, a link does not stand in", q(line+"/t/"+topic, sp("SPL-1"), nil, &[]string{}), "discussions"},
		{"a blank discussion", q(line, sp("SPL-1"), nil, &[]string{" "}), "discussions"},
		{"a short hex word is no /t/ link", q(line+"/t/457d", sp("SPL-1"), nil, nil), "discussions"},
		{"nothing: each named once, in order", q(three, nil, nil, nil), "Traceability anchor|epic|discussions"},
		{"an epic is exempt", issueRequest{Title: sp("t"), Kind: sp("epic")}, ""},
	}
	// The first two live checks are the anchor's: a later attribute's check changes nothing here.
	for _, c := range cases {
		if got := strings.Join(missingIssueAttrs(c.q, IssueAttrLines[:4], issueAttrChecks[:2]), "|"); got != c.want {
			t.Errorf("%s: missing %q, want %q", c.name, got, c.want)
		}
	}
}

// SPL-8207: the live list carries Type & Priority last, and the live check
// names a value that is no Feature, Bug or Chore, or a priority out of 1..5.
func TestIssueRequiredAttrsTypePriority(t *testing.T) {
	const name = "Type & Priority"
	if len(IssueAttrLines) < 5 || IssueAttrLines[4] != name {
		t.Fatalf("IssueAttrLines[4] must be %s: %q", name, IssueAttrLines)
	}
	const bad = name + " (Feature, Bug or Chore, prio 1..5)"
	for v, want := range map[string]string{
		"Feature, prio 2": "", "Bug, prio 1": "", "chore, prio 5": "", "BUG": "", "Bug, 2": "", "Bug prio 2": "", "Bug, prio 2\r": "",
		"Feature, prio 5 (the default; a priority set on the discussion wins)": "",
		"": name, " ": name,
		"Other": bad, "Other, prio 2": bad, "Bugfix, prio 2": bad, "Bug-fix": bad, "A Bug": bad, "prio 2": bad, "Feature|Bug": bad,
		"Bug, prio 0": bad, "Bug, prio 6": bad, "Bug, prio 12": bad, "Bug, prio": bad, "Bug, prio 2 or so": bad, "Bug2": bad,
		IssueAttrDefault: bad, // the hub's own default, never an answer a create may give
	} {
		q := issueRequest{Title: sp("t"), Description: sp(name + ": " + v + "\nnext line\n")}
		if got := strings.Join(missingIssueAttrs(q, IssueAttrLines[4:5], []issueAttrCheck{issueTypePriority}), "|"); got != want {
			t.Errorf("%q: missing %q, want %q", v, got, want)
		}
	}
	// The whole live rule: the reference passes, and a wrong type is refused at the check the doors will call.
	s := &Server{o: Options{IssueAttrs: IssueAttrsRequired}}
	q := issueRequest{Title: sp("t"), Description: sp(ctxDesc), Epic: sp("SPL-2383")}
	if ie := s.checkIssueAttrs(context.Background(), "t1", q); ie != nil {
		t.Errorf("the reference is refused: %v", ie)
	}
	q.Description = sp(strings.Replace(ctxDesc, "feature, prio 2", "Other, prio 2", 1))
	if ie := s.checkIssueAttrs(context.Background(), "t1", q); ie == nil || !strings.Contains(ie.detail, "missing: "+bad+".") {
		t.Errorf("type Other: %v", ie)
	}
}

// The shared check the other attribute lanes plug into: every line and every
// check that fails is named, in order, in one list.
func TestMissingIssueAttrsSeam(t *testing.T) {
	lines := []string{"Context / Why", "Acceptance Criteria"}
	noEpic := func(q issueRequest, _ string) string {
		if q.Epic == nil {
			return "epic"
		}
		return ""
	}
	typed := func(_ issueRequest, desc string) string {
		if v, ok := IssueAttrValue(desc, "Type & Priority"); ok && strings.HasPrefix(strings.ToLower(v), "bug") {
			return ""
		}
		return "Type & Priority"
	}
	checks := []issueAttrCheck{noEpic, typed}
	all := []string{"Context / Why", "Acceptance Criteria", "epic", "Type & Priority"}
	if got := missingIssueAttrs(issueRequest{Title: sp("t")}, lines, checks); strings.Join(got, "|") != strings.Join(all, "|") {
		t.Fatalf("nothing: %q, want %q", got, all)
	}
	done := issueRequest{Title: sp("t"), Epic: sp("SPL-1"),
		Description: sp("Context / Why: a\nAcceptance Criteria: b\nType & Priority: Bug, 2")}
	if got := missingIssueAttrs(done, lines, checks); got != nil {
		t.Fatalf("complete: %q", got)
	}
	if v, ok := IssueAttrValue("x\nType & Priority:  Bug, 2 \n", "Type & Priority"); !ok || v != "Bug, 2" {
		t.Fatalf("IssueAttrValue: %q %v", v, ok)
	}
}

func TestIssueAttrsSwitch(t *testing.T) {
	for _, c := range []struct {
		opt, def string
		want     bool
	}{
		{IssueAttrsRequired, IssueAttrsOptional, true},
		{IssueAttrsOptional, IssueAttrsRequired, false},
		{"", IssueAttrsRequired, true}, // production: Options.IssueAttrs unset
		{"", IssueAttrsOptional, false},
		{"bogus", IssueAttrsOptional, true}, // fail closed
	} {
		if got := issueAttrsOn(c.opt, c.def); got != c.want {
			t.Errorf("IssueAttrs %q, default %q: on %v, want %v", c.opt, c.def, got, c.want)
		}
	}
	s := &Server{o: Options{IssueAttrs: IssueAttrsRequired}}
	if ie := s.checkIssueAttrs(context.Background(), "t1", issueRequest{Title: sp("t")}); ie == nil || ie.status != 400 || ie.token != "issue_attrs_required" {
		t.Fatalf("refusal: %v", ie)
	}
	if ie := (&Server{o: Options{IssueAttrs: IssueAttrsOptional}}).checkIssueAttrs(context.Background(), "t1", issueRequest{Title: sp("t")}); ie != nil {
		t.Fatalf("optional refused: %v", ie)
	}
}
