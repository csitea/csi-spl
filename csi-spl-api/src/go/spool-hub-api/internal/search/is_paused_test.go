package search

import (
	"reflect"
	"strings"
	"testing"
)

// SPL-7627 (owner HUM-10, msg 2b82d02a): "/s is:paused" finds the on-hold
// issues and the paused topics. RED on the base, where is:paused is a 400.
func TestIsPausedTopicsAndIssues(t *testing.T) {
	issueFixture(t)
	IssueStatusNormalize = func(s string) string {
		if s == "paused" {
			return "onhold"
		}
		return s
	}
	paused := Topic{TaskID: task1, Title: "release plan", Paused: true}
	live := Topic{TaskID: "22222222-2222-4333-8444-555555555555", Title: "release notes"}
	held := Entity{Type: TypeIssue, Name: "SPL-1 release plan", Text: []string{"SPL-1", "release plan"}, Status: "onhold"}
	open := Entity{Type: TypeIssue, Name: "SPL-2 release notes", Text: []string{"SPL-2", "release notes"}, Status: "wip"}
	cases := []struct {
		q     string
		types []Type
		th    [2]bool // paused, live topic
		is    [2]bool // onhold, wip issue
	}{
		// an operator-only query keeps the issue section (it is no default there)
		{"is:paused", []Type{TypeTopic, TypeIssue}, [2]bool{true, false}, [2]bool{true, false}},
		{"IS:Paused", []Type{TypeTopic, TypeIssue}, [2]bool{true, false}, [2]bool{true, false}},
		{"is:paused release", []Type{TypeTopic, TypeIssue}, [2]bool{true, false}, [2]bool{true, false}},
		{"is:paused notes", []Type{TypeTopic, TypeIssue}, [2]bool{false, false}, [2]bool{false, false}},
		{"is:paused type:issue", []Type{TypeIssue}, [2]bool{true, false}, [2]bool{true, false}},
		{"type:topic is:paused", []Type{TypeTopic}, [2]bool{true, false}, [2]bool{true, false}},
		{"-is:paused release", []Type{TypeTopic, TypeIssue}, [2]bool{false, true}, [2]bool{false, true}},
	}
	for _, c := range cases {
		q, err := Parse(c.q, now)
		if err != nil {
			t.Fatalf("%q refused: %v", c.q, err)
		}
		if !reflect.DeepEqual(q.Types, c.types) {
			t.Errorf("%q types %v, want %v", c.q, q.Types, c.types)
		}
		if got := [2]bool{MatchTopic(q.Root, paused), MatchTopic(q.Root, live)}; got != c.th {
			t.Errorf("%q topics %v, want %v", c.q, got, c.th)
		}
		if got := [2]bool{MatchEntity(q.Root, held), MatchEntity(q.Root, open)}; got != c.is {
			t.Errorf("%q issues %v, want %v", c.q, got, c.is)
		}
	}
	// is:paused is no message kind: with type:message it does not apply
	if _, err := Parse("is:paused type:message", now); err == nil || !strings.Contains(err.Error(), "does not apply to type:message") {
		t.Fatalf("is:paused type:message: err %v", err)
	}
	// the is: refusal lists it, and a near miss is pointed at it
	if _, err := Parse("is:nope", now); err == nil || !strings.Contains(err.Error(), "paused") {
		t.Fatalf("is:nope: err %v, want paused in the list", err)
	}
	if _, err := Parse("is:pause", now); err == nil || !strings.HasSuffix(err.Error(), "; did you mean is:paused?") {
		t.Fatalf("is:pause: err %v, want the is:paused hint", err)
	}
}
