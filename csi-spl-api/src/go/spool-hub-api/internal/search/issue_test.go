package search

import (
	"errors"
	"reflect"
	"strings"
	"testing"
)

// Grammar 1.2 (spec 039 issues): type:issue and the issue fields.
// The closed sets come from store's init in the binary; here the fixture sets
// them (store/search_issue_test.go pins store's values onto these vars).
func issueFixture(t *testing.T) {
	s, m := IssueStatuses, IssuePriorityMax
	t.Cleanup(func() { IssueStatuses, IssuePriorityMax = s, m })
	s0, n0, m0 := IssueStatuses, IssueStatusNormalize, IssuePriorityMin
	t.Cleanup(func() { IssueStatuses, IssueStatusNormalize, IssuePriorityMin = s0, n0, m0 })
	// the owner's set (rdb 0055) and prio 1..5 (rdb 0054), as store hands them over
	IssueStatuses = []string{"eval", "todo", "wip", "diss", "qas", "done"}
	IssueStatusNormalize = func(s string) string {
		if n, ok := map[string]string{"backlog": "eval", "in_progress": "wip", "in_review": "qas", "canceled": "diss"}[s]; ok {
			return n
		}
		return s
	}
	IssuePriorityMin, IssuePriorityMax = 1, 5
	// tag: (1.9): store hands NormalizeTopicTag over; this stand-in folds
	// '#' and case and refuses a ',' (store/global_tags_test.go pins it)
	tn := TopicTagNormalize
	t.Cleanup(func() { TopicTagNormalize = tn })
	TopicTagNormalize = func(raw string) (string, error) {
		v := strings.ToLower(strings.TrimLeft(strings.TrimSpace(raw), "#"))
		if v == "" || strings.ContainsAny(v, ", ") {
			return "", errors.New("bad tag")
		}
		return v, nil
	}
}

func TestIssueGrammar(t *testing.T) {
	issueFixture(t)
	iss := Entity{Type: TypeIssue, Name: "SPL-12 Search is slow", Text: []string{"SPL-12", "Search is slow", "the topic section scans"},
		Status: "wip", Priority: 1, Assignee: "HUM-3", Labels: []string{"perf", "Search"}, Me: "HUM-3"}
	other := Entity{Type: TypeIssue, Name: "SPL-13 Café menu", Text: []string{"SPL-13", "Café menu"}, Status: "todo", Priority: 5}
	cases := []struct {
		q     string
		types []Type
		a, b  bool
	}{
		{"type:issue", []Type{TypeIssue}, true, true},
		{"kind:tickets slow", []Type{TypeIssue}, true, false},
		{"type:issue scans", []Type{TypeIssue}, true, false}, // the description is content
		{"type:issue name:scans", []Type{TypeIssue}, false, false},
		{"type:issue name:spl-12", []Type{TypeIssue}, true, false},
		{"type:issue cafe", []Type{TypeIssue}, false, true},
		{"status:wip", []Type{TypeIssue}, true, false},         // implies type:issue
		{"status:in_progress", []Type{TypeIssue}, true, false}, // an older name, normalised to wip
		{"status:WIP", []Type{TypeIssue}, true, false},
		{"status:todo OR status:done", []Type{TypeIssue}, false, true},
		{"-status:todo", []Type{TypeIssue}, true, false},
		{"priority:1", []Type{TypeIssue}, true, false},
		{"priority:5", []Type{TypeIssue}, false, true},
		{"assignee:me", []Type{TypeIssue}, true, false},
		{"assignee:none", []Type{TypeIssue}, false, true},
		{"assignee:hum-3", []Type{TypeIssue}, true, false},
		// 1.9 (spec 187 D19): label: also reaches topics and messages
		{"label:search", []Type{TypeMessage, TypeTopic, TypeIssue}, true, false},
		{"label:bug", []Type{TypeMessage, TypeTopic, TypeIssue}, false, false},
	}
	for _, c := range cases {
		q, err := Parse(c.q, now)
		if err != nil {
			t.Errorf("%q: %v", c.q, err)
			continue
		}
		if !reflect.DeepEqual(q.Types, c.types) {
			t.Errorf("%q: types %v, want %v", c.q, q.Types, c.types)
		}
		if a, b := MatchEntity(q.Root, iss), MatchEntity(q.Root, other); a != c.a || b != c.b {
			t.Errorf("%q: %v %v, want %v %v", c.q, a, b, c.a, c.b)
		}
	}
	// CONTROLS: closed sets, applicability
	for _, bad := range []string{"status:open", "status:backlogs", "priority:0", "priority:6", "priority:x", `assignee:"a b"`, "type:message status:done", "status:done from:CLE-07"} {
		if _, err := Parse(bad, now); err == nil {
			t.Errorf("%q must be a bad query", bad)
		}
	}
	// SPL-7188: a plain word searches issues (a default section);
	// CONTROL: an operator-only query does not ("idle:30d" stays topics)
	if q, _ := Parse("slow", now); !reflect.DeepEqual(q.Types, DefaultTypes) || !typeSet(q.Types)[TypeIssue] {
		t.Errorf("plain query types %v", q.Types)
	}
	if q, _ := Parse("from:CLE-07", now); typeSet(q.Types)[TypeIssue] {
		t.Errorf("operator-only query searched issues: %v", q.Types)
	}
	// CONTROL: unset closed sets refuse every value
	IssueStatuses, IssuePriorityMax = nil, -1
	if _, err := Parse("status:done", now); err == nil {
		t.Error("status: with no workflow wired must refuse")
	}
}

// IssuesOnly decides whether issueEntities reads descriptions (SPL-7188 R7 W1):
// type:issue or an issue-only operator yes, a plain query (issue among the
// default sections) or an operator-only query no.
func TestIssuesOnly(t *testing.T) {
	issueFixture(t)
	for q, want := range map[string]bool{
		"type:issue": true, "type:issue scans": true, "status:wip": true, "status:wip scans": true,
		"scans": false, "idle:30d": false, "type:issue,message scans": false,
	} {
		p, err := Parse(q, now)
		if err != nil {
			t.Fatalf("%q: %v", q, err)
		}
		if got := p.IssuesOnly(); got != want {
			t.Errorf("%q: IssuesOnly %v want %v (types %v)", q, got, want, p.Types)
		}
	}
}
