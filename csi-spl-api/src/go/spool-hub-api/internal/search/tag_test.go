package search

import (
	"reflect"
	"testing"
	"time"
)

// Grammar 1.11 (spec 196 section 8, SPL-7387): tag: is global. With no type:
// it searches every kind a tag can be on, topics AND issues (an operator-only
// query keeps issues out otherwise, SPL-7188), Qto docs and calendar entries
// (section 9, the calendar an opt-in section otherwise); the value is the
// stored slug.
// CONTROLS: without the hook tag: refuses every value; a value the tag rule
// refuses is a bad query; a topic or issue without the tag does not match.
func TestTagGrammar(t *testing.T) {
	issueFixture(t)
	now := time.Now()
	for q, want := range map[string][]Type{
		"tag:billing":            {TypeTopic, TypeIssue, TypeDoc, TypeCalendar},
		"-tag:wip":               {TypeTopic, TypeIssue, TypeDoc, TypeCalendar},
		"tag:billing type:issue": {TypeIssue},
		"tag:billing deploy":     {TypeTopic, TypeIssue, TypeDoc, TypeCalendar},
		"tag:billing type:doc":   {TypeDoc},
		"tag:billing type:cal":   {TypeCalendar},
		"tag:billing status:wip": {TypeIssue},
	} {
		p, err := Parse(q, now)
		if err != nil || !reflect.DeepEqual(p.Types, want) || !p.HasTag() {
			t.Errorf("%q: types %v, %v; want %v", q, p.Types, err, want)
		}
	}
	p, err := Parse("tag:#Billing", now)
	if err != nil || p.Root.Term.Value != "billing" {
		t.Fatalf("tag:#Billing: %+v %v", p, err)
	}
	topic := Topic{Title: "x", Tags: []string{"billing", "q4"}}
	issue := Entity{Type: TypeIssue, Name: "SPL-1 x", Tags: []string{"billing"}}
	for q, want := range map[string][2]bool{
		"tag:billing":             {true, true},
		"tag:q4":                  {true, false},
		"tag:billing tag:q4":      {true, false},
		"tag:ops OR tag:q4":       {true, false},
		"-tag:q4":                 {false, true},
		"tag:none":                {false, false},
		"tag:billing type:issue":  {true, true},
		"tag:billing title:other": {false, false},
	} {
		p, err := Parse(q, now)
		if err != nil {
			t.Fatalf("%q: %v", q, err)
		}
		if got := [2]bool{MatchTopic(p.Root, topic), MatchEntity(p.Root, issue)}; got != want {
			t.Errorf("%q: topic, issue = %v, want %v", q, got, want)
		}
	}
	if _, err := Parse("tag:a,b", now); err == nil {
		t.Error("tag:a,b must be a bad query")
	}
	TopicTagNormalize = nil
	if _, err := Parse("tag:billing", now); err == nil {
		t.Error("without the store's hook tag: must refuse")
	}
	if p, _ := Parse("deploy", now); p.HasTag() {
		t.Error("a query with no tag: has a tag")
	}
}
