package hub

import (
	"context"
	"net/http"
	"regexp"
	"strings"
	"sync"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The required issue attributes, phase 1 (SPL-8203..8207, spec 135 section
// 12; owner HUM-10, t1 457d4cd2, msgs 83fedc09 and 835e06b1: "At creation:
// every new issue", first as "<attribute-name>: <attribute-value>" in the
// Description, later in their own fields).
//
// This file is the one check every attribute plugs into. A new issue created
// through a door (the browser POST /v1/issues, the agent issue create) is
// refused, in ONE 400 issue_attrs_required naming every missing field, when
// its description lacks a non-empty line of IssueAttrLines or a check of
// issueAttrChecks names a field. Epics and features (the anchors themselves),
// subtasks (their parent, a level-2 issue, carries the lines) and issues the
// hub files itself (the blocker sweep, the epic cascade bug: they pass no
// door) are not checked. Updates and existing issues are not touched.
//
// To add an attribute (the lanes of SPL-8204..8207): append its line name to
// IssueAttrLines (the WUI template, csi-spl-wui/src/utils/issue-attrs.ts,
// must list the same names; its unit test compares them), and, when a
// present line is not enough (a value from a fixed set, an epic, a linked
// discussion), append a check to issueAttrChecks. Phase 2 moves the values
// into columns.

// IssueAttrLines are the `Name: value` lines every new issue's description
// carries, in the order the WUI template and the agents write them.
var IssueAttrLines = []string{
	"Context / Why",       // SPL-8203
	"Scope & Non-Goals",   // SPL-8204; for a bug: reproduction, expected vs actual
	"Acceptance Criteria", // SPL-8205; what must be true for the issue to be done
	"Traceability anchor", // SPL-8206; its epic, spec and discussion
	"Type & Priority",     // SPL-8207; Feature, Bug or Chore, then its priority
}

// issueAttrCheck looks at a create beyond its lines: the field to name in
// the refusal when q fails it, else "". desc is q's description ("" if none).
type issueAttrCheck func(q issueRequest, desc string) string

// issueAttrChecks are the extra checks, run after the lines, in order.
var issueAttrChecks = []issueAttrCheck{
	issueAnchorEpic,       // SPL-8206
	issueAnchorDiscussion, // SPL-8206
	issueTypePriority,     // SPL-8207
}

// issueAnchorEpic: the anchor is real only with a parent (parent_number):
// the epic the create names as epic or parent. That it is an epic is the
// store's check (ErrBadEpic).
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
// description (as namedDiscussions reads them; whether it resolves is
// discussionsFor's check).
func issueAnchorDiscussion(q issueRequest, desc string) string {
	if q.Discussions == nil {
		if topicLinkRe.MatchString(desc) {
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

// issueTypePrioRe is a whole Type & Priority value: Feature, Bug or Chore in
// any case, then optionally the priority 1..5 (`, prio 2`, `, 2`), then
// optionally a note in parentheses.
var issueTypePrioRe = regexp.MustCompile(`(?i)^(?:feature|bug|chore)(?:(?:[ \t]*,[ \t]*|[ \t]+)(?:prio[ \t]+)?[1-5])?(?:[ \t]*\(.*\))?$`)

// issueTypePriority names the line when its value is no known type or its
// priority is not 1..5. A missing line is named by the line check, and the
// priority field itself is ranged by the store.
func issueTypePriority(_ issueRequest, desc string) string {
	if v, ok := IssueAttrValue(desc, "Type & Priority"); ok && !issueTypePrioRe.MatchString(v) {
		return "Type & Priority (Feature, Bug or Chore, prio 1..5)"
	}
	return ""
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

// IssueAttrDefault is the value a required attribute takes when nobody gave
// one (SPL-8205 owner add-on, HUM-10, t1 3bd6710e msg ba32ca1c: "make sure
// to add some default values for the newly required attributes to enforce
// the certain non null values"): a new issue created without its line gets
// `Name: to be defined` appended (issueAttrsFill), and a read of an issue
// filed without it shows that value in attrs (issueAttrsOf). Spec 135
// section 12.4.
const IssueAttrDefault = "to be defined"

// issueAttrRes caches each name's compiled line pattern: a list read runs it
// per issue and per attribute.
var issueAttrRes sync.Map

// issueAttrEmptyRe matches name's line with no value (the WUI template's
// `Name: `): group 1 the line up to its colon, group 2 a CR.
func issueAttrEmptyRe(name string) *regexp.Regexp {
	return regexp.MustCompile(`(?im)^([ \t]*(?:[-*][ \t]+)?(?:\*\*)?` + regexp.QuoteMeta(name) +
		`(?:\*\*)?[ \t]*:(?:\*\*)?)[ \t]*(\r?)$`)
}

// issueAttrsFill gives each of lines desc has no non-empty value for the
// value IssueAttrDefault: its first empty line (`Name: `) is filled in
// place, else `Name: to be defined` is appended after a blank line; desc
// unchanged when it has all.
func issueAttrsFill(desc string, lines []string) string {
	var add []string
	for _, n := range lines {
		if _, ok := IssueAttrValue(desc, n); ok {
			continue
		}
		if loc := issueAttrEmptyRe(n).FindStringSubmatchIndex(desc); loc != nil {
			desc = desc[:loc[3]] + " " + IssueAttrDefault + desc[loc[4]:]
			continue
		}
		add = append(add, n+": "+IssueAttrDefault)
	}
	if len(add) == 0 {
		return desc
	}
	if strings.TrimSpace(desc) == "" {
		return strings.Join(add, "\n")
	}
	return strings.TrimRight(desc, "\n") + "\n\n" + strings.Join(add, "\n")
}

// issueAttrsOf is an issue's attrs as a read shows them: each of lines with
// its value, IssueAttrDefault when the description has none (an issue filed
// before its attribute, or edited without it); nil for an epic or a feature.
func issueAttrsOf(i store.Issue, lines []string) map[string]string {
	if i.IsEpic() || contains(i.Labels, store.IssueEpicLabel) {
		return nil
	}
	m := make(map[string]string, len(lines))
	for _, n := range lines {
		v, ok := IssueAttrValue(i.Description, n)
		if !ok {
			v = IssueAttrDefault
		}
		m[n] = v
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

// missingIssueAttrs lists each field q lacks, by lines then checks; nil when
// it is complete or is an epic or a feature.
func missingIssueAttrs(q issueRequest, lines []string, checks []issueAttrCheck) []string {
	if issueRequestIsEpic(q) {
		return nil
	}
	desc := ""
	if q.Description != nil {
		desc = *q.Description
	}
	var miss []string
	for _, n := range lines {
		if _, ok := IssueAttrValue(desc, n); !ok {
			miss = append(miss, n)
		}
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

// checkIssueAttrs is the door's check: one 400 issue_attrs_required naming
// every missing field, or nil.
func (s *Server) checkIssueAttrs(ctx context.Context, tenant string, q issueRequest) *issueErr {
	if !issueAttrsOn(s.o.IssueAttrs, issueAttrsDefault) || s.isSubtaskCreate(ctx, tenant, q) {
		return nil
	}
	miss := missingIssueAttrs(q, IssueAttrLines, issueAttrChecks)
	if len(miss) == 0 {
		return nil
	}
	return &issueErr{http.StatusBadRequest, "issue_attrs_required", "a new issue needs every required attribute; missing: " +
		strings.Join(miss, "; ") + ". Write each as a `Name: value` line in the description, e.g. `" +
		IssueAttrLines[0] + ": <why this issue exists>` (csi-spl-doc/doc/help/issues.md section 7)"}
}
