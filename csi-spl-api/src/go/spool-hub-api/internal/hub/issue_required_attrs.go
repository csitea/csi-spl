package hub

import (
	"context"
	"fmt"
	"net/http"
	"regexp"
	"slices"
	"strings"
	"sync"
	"unicode/utf8"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The required issue attributes (SPL-8203..8207, SPL-9355; spec 135 sections
// 12 and 14; owner HUM-10, t1 457d4cd2, msgs 83fedc09 and 835e06b1: "At
// creation: every new issue"), each in its own attr_* field or, as before, a
// `Name: value` line of the description, which the field follows.
//
// This file is the one check every attribute plugs into. A new issue created
// through a door (the browser POST /v1/issues, the agent issue create) is
// refused, in ONE 400 issue_attrs_required naming every missing field, when
// a field of IssueAttrLines is unset once it followed its line, or a check of
// issueAttrChecks names one. Epics and features (the anchors themselves),
// subtasks (their parent, a level-2 issue, carries the lines) and issues the
// hub files itself (the blocker sweep, the epic cascade bug: they pass no
// door) are not checked. Updates and existing issues are not touched.
//
// A check goes in issueAttrChecks when a value alone is not enough (an epic,
// a linked discussion). issueFieldLines below pairs each attribute and each
// Definition of Done item with its field.

// IssueAttrLines are the names of the attributes every new issue carries, in
// the order the WUI form and the refusal show them.
var IssueAttrLines = []string{
	"Context / Why",       // SPL-8203
	"Scope & Non-Goals",   // SPL-8204; for a bug: reproduction, expected vs actual
	"Acceptance Criteria", // SPL-8205; what must be true for the issue to be done
	"Traceability anchor", // SPL-8206; its epic, spec and discussion
	"Type & Priority",     // SPL-8207; Feature, Bug or Chore, then its priority
}

// issueAttrCheck looks at a create beyond its attributes: the field to name in
// the refusal when q fails it, else "". desc is q's description ("" if none).
type issueAttrCheck func(q issueRequest, desc string) string

// issueAttrChecks are the extra checks, run after the attributes, in order.
var issueAttrChecks = []issueAttrCheck{
	issueAnchorEpic,       // SPL-8206
	issueAnchorDiscussion, // SPL-8206
}

// issueAnchorEpic: the anchor is real only with a parent (parent_number):
// the epic the create names as epic or parent. That it is an epic is the
// store's check (ErrBadEpic). A workspace with no open epic has none to
// choose: checkIssueAttrs then drops the name.
func issueAnchorEpic(q issueRequest, _ string) string {
	for _, p := range []*string{q.Epic, q.Parent} {
		if p != nil && strings.TrimSpace(*p) != "" {
			return ""
		}
	}
	return "epic"
}

// issueAnchorDiscussion: and with at least one linked discussion: the
// discussions list, else, when the create sends none, a /t/<id> link of the
// description or of attr_anchor (namedDiscussions reads them too; whether it
// resolves is discussionsFor's check).
func issueAnchorDiscussion(q issueRequest, desc string) string {
	if q.Discussions == nil {
		if topicLinkRe.MatchString(desc) || q.AttrAnchor != nil && topicLinkRe.MatchString(*q.AttrAnchor) {
			return ""
		}
		return "discussions"
	}
	for _, d := range *q.Discussions {
		if strings.TrimSpace(d) != "" {
			return ""
		}
	}
	return "discussions"
}

// The switch of Options.IssueAttrs.
const (
	IssueAttrsRequired = "required"
	IssueAttrsOptional = "optional"
)

// issueAttrsDefault is what Options.IssueAttrs "" means: required. Only the
// package's TestMain lowers it, for the suites that test other things.
var issueAttrsDefault = IssueAttrsRequired

// issueAttrLineRe matches one `Name: value` line at the start of a line:
// optional list marker and bold around the name, the name in any case, the
// value non-empty on the same line.
func issueAttrLineRe(name string) *regexp.Regexp {
	if re, ok := issueAttrRes.Load(name); ok {
		return re.(*regexp.Regexp)
	}
	re := regexp.MustCompile(`(?im)^[ \t]*(?:[-*][ \t]+)?(?:\*\*)?` + regexp.QuoteMeta(name) +
		`(?:\*\*)?[ \t]*:(?:\*\*)?[ \t]*(\S[^\n]*)$`)
	issueAttrRes.Store(name, re)
	return re
}

// IssueAttrDefault is the value of a required attribute nobody gave (SPL-8205
// owner add-on, HUM-10, t1 3bd6710e msg ba32ca1c: "make sure to add some
// default values for the newly required attributes to enforce the certain non
// null values"): its field stores it and a read shows it. Spec 135 12.4.
const IssueAttrDefault = "to be defined"

// issueAttrRes caches each name's compiled line pattern: a list read runs it
// per issue and per attribute.
var issueAttrRes sync.Map

// issueFieldsJSON is store.IssueFields on the wire, left out of a list row;
// issueFieldsRequest is store.IssueFieldsPatch. Both convert to the store's
// type only while they name the same fields in the same order.
type issueFieldsJSON struct {
	AttrContext    string `json:"attr_context,omitempty"`
	AttrScope      string `json:"attr_scope,omitempty"`
	AttrAcceptance string `json:"attr_acceptance,omitempty"`
	AttrAnchor     string `json:"attr_anchor,omitempty"`
	AttrType       string `json:"attr_type,omitempty"`
	DodAC          string `json:"dod_ac,omitempty"`
	DodReview      string `json:"dod_review,omitempty"`
	DodGo          string `json:"dod_go,omitempty"`
	DodChecks      string `json:"dod_checks,omitempty"`
	DodTrace       string `json:"dod_trace,omitempty"`
	DodDeploy      string `json:"dod_deploy,omitempty"`
}

type issueFieldsRequest struct {
	AttrContext    *string `json:"attr_context"`
	AttrScope      *string `json:"attr_scope"`
	AttrAcceptance *string `json:"attr_acceptance"`
	AttrAnchor     *string `json:"attr_anchor"`
	AttrType       *string `json:"attr_type"`
	DodAC          *string `json:"dod_ac"`
	DodReview      *string `json:"dod_review"`
	DodGo          *string `json:"dod_go"`
	DodChecks      *string `json:"dod_checks"`
	DodTrace       *string `json:"dod_trace"`
	DodDeploy      *string `json:"dod_deploy"`
}

// issueFieldLines pairs each field with the name of its line in description
// (spec 135 section 14.1): an attribute line, or an item of the Definition of
// Done block.
var issueFieldLines = []struct {
	name, line string
	of         func(*store.IssueFields) *string
}{
	{"attr_context", "Context / Why", func(f *store.IssueFields) *string { return &f.AttrContext }},
	{"attr_scope", "Scope & Non-Goals", func(f *store.IssueFields) *string { return &f.AttrScope }},
	{"attr_acceptance", "Acceptance Criteria", func(f *store.IssueFields) *string { return &f.AttrAcceptance }},
	{"attr_anchor", "Traceability anchor", func(f *store.IssueFields) *string { return &f.AttrAnchor }},
	{"attr_type", "Type & Priority", func(f *store.IssueFields) *string { return &f.AttrType }},
	{"dod_ac", "AC verified", func(f *store.IssueFields) *string { return &f.DodAC }},
	{"dod_review", "Review passed", func(f *store.IssueFields) *string { return &f.DodReview }},
	{"dod_go", "GO given", func(f *store.IssueFields) *string { return &f.DodGo }},
	{"dod_checks", "Checks green", func(f *store.IssueFields) *string { return &f.DodChecks }},
	{"dod_trace", "Traceability complete", func(f *store.IssueFields) *string { return &f.DodTrace }},
	{"dod_deploy", "Deployed", func(f *store.IssueFields) *string { return &f.DodDeploy }},
}

// issueTypeRe is an attr_type at the start of a Type & Priority line: its
// first word, in that spelling (`Bugfix` and `Feature/Bug` are none).
var issueTypeRe = regexp.MustCompile(`^(Feature|Bug|Chore)(?:[\s,;:.(]|$)`)

// fieldsPatch is q's fields for the store, each value checked (spec 135
// section 14.4 rule 1); the store writes a blank one as IssueAttrDefault.
func (q issueFieldsRequest) fieldsPatch() (store.IssueFieldsPatch, *issueErr) {
	p := store.IssueFieldsPatch(q)
	var i store.Issue
	store.ApplyIssuePatch(&i, store.IssuePatch{Fields: p})
	for _, l := range issueFieldLines {
		if utf8.RuneCountInString(*l.of(&i.IssueFields)) > store.IssueDescriptionMax {
			return p, badIssue(fmt.Sprintf("%s must be at most %d characters", l.name, store.IssueDescriptionMax))
		}
	}
	switch i.AttrType {
	case IssueAttrDefault, "Feature", "Bug", "Chore":
		return p, nil
	}
	if strings.TrimSpace(i.AttrType) == "" {
		return p, nil
	}
	return p, badIssue("attr_type must be Feature, Bug, Chore or " + IssueAttrDefault)
}

// issueLineValues are the values of desc's lines, in the order of
// issueFieldLines; "" where a line is absent, empty or, for attr_type, starts
// with none of the three types.
func issueLineValues(desc string) (vs [len(store.IssueFieldNames)]string) {
	dod, _ := dodBlock(desc)
	for n, l := range issueFieldLines {
		if !strings.HasPrefix(l.name, "attr_") {
			vs[n] = dod[strings.ToLower(l.line)]
			continue
		}
		vs[n], _ = IssueAttrValue(desc, l.line)
		if l.name == "attr_type" {
			m := issueTypeRe.FindStringSubmatch(vs[n])
			if vs[n] = ""; m != nil {
				vs[n] = m[1]
			}
		}
	}
	return vs
}

// issueFieldsOf is i's fields as a read shows them: one that is unset reads
// as its line in the description (spec 135 section 14.4, until P2-08b), else
// IssueAttrDefault.
func issueFieldsOf(i store.Issue) store.IssueFields {
	lines := issueLineValues(i.Description)
	for n, l := range issueFieldLines {
		if f := l.of(&i.IssueFields); issueFieldUnset(*f) {
			if *f = lines[n]; *f == "" {
				*f = IssueAttrDefault
			}
		}
	}
	return i.IssueFields
}

func issueFieldUnset(v string) bool {
	v = strings.TrimSpace(v)
	return v == "" || strings.EqualFold(v, IssueAttrDefault)
}

// issueFollowLines keeps i's fields and the lines of its description in step
// (spec 135 section 14.4, rules 2 and 3), after a create or an update was
// applied to i; was is the description before it, "" on a create.
//   - A field of the request that is unset clears its line (until P2-08b).
//   - A field not in the request takes its line's new value, but a placeholder
//     never replaces a value. An unset one counts as the value its old line
//     had, as the read shows it and P2-08 will store it (until P2-08b).
func issueFollowLines(sent store.IssueFieldsPatch, was string, i *store.Issue) {
	old, now := issueLineValues(was), issueLineValues(i.Description)
	for n, l := range issueFieldLines {
		f := l.of(&i.IssueFields)
		none := func(v string) bool {
			return issueFieldUnset(v) || strings.HasPrefix(l.name, "dod_") && dodNoEvidenceValue(v)
		}
		if sent.Values()[n] != nil {
			if issueFieldUnset(*f) {
				*f, i.Description = IssueAttrDefault, issueLineClear(i.Description, l.name, l.line)
			}
			continue
		}
		if now[n] == old[n] {
			continue
		}
		if issueFieldUnset(*f) {
			*f = old[n]
		}
		if now[n] != "" && (none(*f) || !none(now[n])) {
			*f = now[n]
		}
	}
}

// issueLineClear writes IssueAttrDefault as the value of every line of a
// field that has one: each attribute line, or the item in each Definition of
// Done block. The rest of desc stays as it is.
func issueLineClear(desc, name, line string) string {
	if strings.HasPrefix(name, "attr_") {
		return issueAttrLineRe(line).ReplaceAllStringFunc(desc, func(m string) string {
			v := issueAttrLineRe(line).FindStringSubmatch(m)[1]
			return strings.TrimSuffix(m, v) + IssueAttrDefault + v[len(strings.TrimRight(v, " \t\r")):]
		})
	}
	rows := strings.Split(desc, "\n")
	for _, items := range dodBlockItems(rows) {
		for _, n := range items {
			m := dodItemRx.FindStringSubmatchIndex(rows[n])
			if m[4] < m[5] && strings.EqualFold(strings.TrimSpace(rows[n][m[2]:m[3]]), line) {
				rows[n] = rows[n][:m[4]] + IssueAttrDefault + rows[n][m[5]:]
			}
		}
	}
	return strings.Join(rows, "\n")
}

// issueAttrsOf is an issue's attrs as a read shows them: each of lines with
// its field's value (issueFieldsOf), the type followed by the issue's
// priority; nil for an epic or a feature.
func issueAttrsOf(i store.Issue, lines []string) map[string]string {
	if i.IsEpic() || contains(i.Labels, store.IssueEpicLabel) {
		return nil
	}
	fs := issueFieldsOf(i)
	m := make(map[string]string, len(lines))
	for _, l := range issueFieldLines {
		if !contains(lines, l.line) {
			continue
		}
		m[l.line] = *l.of(&fs)
		if l.name == "attr_type" && fs.AttrType != IssueAttrDefault {
			m[l.line] += fmt.Sprintf(", prio %d", i.Priority)
		}
	}
	return m
}

// IssueAttrValue is the value of desc's `name:` line, trimmed; ok false when
// there is no such line or its value is empty. For a check that reads one.
func IssueAttrValue(desc, name string) (string, bool) {
	m := issueAttrLineRe(name).FindStringSubmatch(desc)
	if m == nil {
		return "", false
	}
	v := strings.TrimSpace(m[1])
	return v, v != ""
}

// issueAttrsOn reads the switch: opt, else def when opt is ""; any value
// but "optional" requires (fail closed).
func issueAttrsOn(opt, def string) bool {
	if opt == "" {
		opt = def
	}
	return opt != IssueAttrsOptional
}

// missingIssueAttrs lists each attribute of names whose field is unset in the
// issue q makes (a field of q, else its line: issueFollowLines), then what
// checks name; nil when q is complete or is an epic or a feature.
func missingIssueAttrs(q issueRequest, names []string, checks []issueAttrCheck) []string {
	if issueRequestIsEpic(q) {
		return nil
	}
	desc := ""
	if q.Description != nil {
		desc = *q.Description
	}
	sent, i := store.IssueFieldsPatch(q.issueFieldsRequest), store.Issue{}
	store.ApplyIssuePatch(&i, store.IssuePatch{Description: &desc, Fields: sent})
	issueFollowLines(sent, "", &i)
	var miss []string
	for _, l := range issueFieldLines {
		if !contains(names, l.line) || !issueFieldUnset(*l.of(&i.IssueFields)) {
			continue
		}
		if l.name == "attr_type" {
			l.line += " (Feature, Bug or Chore)"
		}
		miss = append(miss, l.line)
	}
	for _, c := range checks {
		if f := c(q, desc); f != "" {
			miss = append(miss, f)
		}
	}
	return miss
}

func issueRequestIsEpic(q issueRequest) bool {
	if q.Kind != nil && (*q.Kind == store.IssueKindEpic || *q.Kind == store.IssueKindFeature) {
		return true
	}
	return q.Labels != nil && contains(*q.Labels, store.IssueEpicLabel)
}

// isSubtaskCreate: q names a parent (not an epic) that is a level-2 issue.
func (s *Server) isSubtaskCreate(ctx context.Context, tenant string, q issueRequest) bool {
	if q.Epic != nil && strings.TrimSpace(*q.Epic) != "" || q.Parent == nil {
		return false
	}
	n, ok := store.ParseIssueRef(*q.Parent)
	if !ok {
		return false
	}
	p, ok := s.storeGetter(ctx, tenant)(n)
	return ok && !p.IsEpic()
}

// hasOpenEpic: tenant has a live epic or feature that is not closed (done,
// diss). Only a create that names no epic or parent asks.
func (s *Server) hasOpenEpic(ctx context.Context, tenant string) (bool, *issueErr) {
	is, ie := s.issueStore()
	if ie != nil {
		return false, ie
	}
	all, err := issueLister(is, issueFilter{sheet: true})(ctx, tenant)
	if ie := storeIssueErr(err); ie != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("issue create: open epics")
		return false, ie
	}
	return slices.ContainsFunc(all, func(i store.Issue) bool { return i.IsEpic() && !store.IssueClosed(i.Status) }), nil
}

// checkIssueAttrs is the door's check: one 400 issue_attrs_required naming
// every missing field, or nil.
func (s *Server) checkIssueAttrs(ctx context.Context, tenant string, q issueRequest) *issueErr {
	if !issueAttrsOn(s.o.IssueAttrs, issueAttrsDefault) || s.isSubtaskCreate(ctx, tenant, q) {
		return nil
	}
	miss := missingIssueAttrs(q, IssueAttrLines, issueAttrChecks)
	if n := slices.Index(miss, "epic"); n >= 0 {
		open, ie := s.hasOpenEpic(ctx, tenant)
		if ie != nil {
			return ie
		}
		if !open {
			miss = slices.Delete(miss, n, n+1)
		}
	}
	if len(miss) == 0 {
		return nil
	}
	return &issueErr{http.StatusBadRequest, "issue_attrs_required", "a new issue needs every required attribute; missing: " +
		strings.Join(miss, "; ") + ". Send each in its own field (attr_context, attr_scope, attr_acceptance, attr_anchor, attr_type; " +
		"spool issue create: --context, --scope, --acceptance, --anchor, --type) or as a `Name: value` line in the description, e.g. `" +
		IssueAttrLines[0] + ": <why this issue exists>` (csi-spl-doc/doc/help/issues.md section 7)"}
}
