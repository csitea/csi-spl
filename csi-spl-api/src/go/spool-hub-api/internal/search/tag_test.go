package search

import (
	"errors"
	"reflect"
	"strings"
	"testing"
	"time"
)

// Grammar 1.11 (spec 196 section 8, SPL-7387): tag: is global. With no type:
// it searches every kind a tag can be on, messages (1.13), topics AND issues (an operator-only
// query keeps issues out otherwise, SPL-7188), Qto docs and calendar entries
// (section 9, the calendar an opt-in section otherwise); the value is the
// stored slug.
// CONTROLS: without the hook tag: refuses every value; a value the tag rule
// refuses is a bad query; a topic or issue without the tag does not match.
func TestTagGrammar(t *testing.T) {
	issueFixture(t)
	now := time.Now()
	for q, want := range map[string][]Type{
		"tag:billing":            {TypeMessage, TypeTopic, TypeIssue, TypeDoc, TypeCalendar},
		"-tag:wip":               {TypeMessage, TypeTopic, TypeIssue, TypeDoc, TypeCalendar},
		"tag:billing type:issue": {TypeIssue},
		"tag:billing type:msg":   {TypeMessage},
		"tag:billing deploy":     {TypeMessage, TypeTopic, TypeIssue, TypeDoc, TypeCalendar},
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
	msg := Msg{Body: "x", Tags: topic.Tags} // 1.13: a message as a topic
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
		if strings.Contains(q, ":other") { // title: is not a message's
			continue
		}
		if got := MatchMsg(p.Root, msg); got != want[0] {
			t.Errorf("%q: message = %v, want %v", q, got, want[0])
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

// Grammar 1.13 (spec 212 5.1, SPL-9441): issue:<KEY>. The value is one whole
// issue key in any case; everything else is a bad query, never text.
// RED CONTROL: issueTagRe without its $ takes SPL-7a and SPL-7/x; without
// [1-9] it takes SPL-07.
func TestIssueOperatorValues(t *testing.T) {
	now := time.Now()
	for q, want := range map[string]string{
		"issue:SPL-7": "SPL-7", "issue:spl-7": "SPL-7", "ISSUE:Spl-70": "SPL-70", "issue=SPL-7": "SPL-7",
		`issue:"SPL-7"`: "SPL-7", `issue:" SPL-7 "`: "SPL-7", "issue:\"SPL-7\n\"": "SPL-7", "issue:SPL-7\n": "SPL-7",
		"issue:SPL-123456789": "SPL-123456789",
	} {
		p, err := Parse(q, now)
		if err != nil || p.Root == nil || p.Root.Kind != Leaf || p.Root.Term.Op != OpIssue || p.Root.Term.Value != want {
			t.Errorf("%q: %+v %v, want %s", q, p, err, want)
		}
	}
	for _, q := range []string{
		"issue:", `issue:""`, `issue:" "`, "issue:SPL", "issue:SPL-", "issue:-7", "issue:7", "issue:SPL-0", "issue:SPL-07",
		"issue:SPL-7a", "issue:SPL-7-1", "issue:SPL-7/x", "issue:SPL-7,SPL-8", "issue:SPL-7.js", "issue:#SPL-7", "issue:x/SPL-7",
		"issue:1SPL-7", "issue:SPL-1234567890", "issue:ABCDEFGHIJK-1", `issue:"SPL-7 SPL-8"`, `issue:"SPL-7\nx"`, `issue:"'SPL-7'"`,
	} {
		var pe *Error
		if p, err := Parse(q, now); !errors.As(err, &pe) || !strings.HasPrefix(pe.Detail, "issue: ") {
			t.Errorf("%q: %+v %v, want a bad issue:", q, p, err)
		}
	}
	for _, q := range []string{"xissue:SPL-7", "issues:SPL-7", "is-issue:SPL-7"} { // no such operator: text
		if p, err := Parse(q, now); err != nil || p.Root.Term.Op != OpText {
			t.Errorf("%q: %+v %v, want text", q, p, err)
		}
	}
}

// issue: searches messages, topics and issues, and matches by the whole key.
// RED CONTROL: defaultTypes without its OpIssue leaves the issue out;
// OwnIssueTags that keeps every tag matches issue:CSI-7.
func TestIssueOperatorMatches(t *testing.T) {
	issueFixture(t)
	now := time.Now()
	all := []Type{TypeMessage, TypeTopic, TypeIssue}
	for q, want := range map[string][]Type{
		"issue:SPL-7": all, "-issue:SPL-7": all, "issue:SPL-7 deploy": all, "issue:SPL-7 tag:q4": all,
		"issue:SPL-7 from:HUM-1": {TypeMessage, TypeTopic}, "issue:SPL-7 type:issue": {TypeIssue}, "issue:SPL-7 status:wip": {TypeIssue},
	} {
		if p, err := Parse(q, now); err != nil || !reflect.DeepEqual(p.Types, want) {
			t.Errorf("%q: %+v %v, want %v", q, p, err, want)
		}
	}
	if _, err := Parse("issue:SPL-7 type:doc", now); err == nil {
		t.Error("issue: does not apply to docs")
	}
	own := OwnIssueTags([]string{"billing", "csi-7", "spl", "spl-7", "splx-7"}, "SPL")
	if !reflect.DeepEqual(own, []string{"spl-7"}) {
		t.Fatalf("own issue tags %v, want [spl-7]", own)
	}
	m, th, e := Msg{IssueTags: own}, Topic{IssueTags: own}, Entity{Type: TypeIssue, Key: "SPL-7"}
	for q, want := range map[string]bool{
		"issue:spl-7": true, "issue:SPL-70": false, "issue:SPL-1": false, "issue:CSI-7": false, "-issue:SPL-7": false, "issue:SPL-1 OR issue:SPL-7": true,
	} {
		p, err := Parse(q, now)
		if err != nil {
			t.Fatal(err)
		}
		if got := [3]bool{MatchMsg(p.Root, m), MatchTopic(p.Root, th), MatchEntity(p.Root, e)}; got != [3]bool{want, want, want} {
			t.Errorf("%q: message, topic, issue = %v, want %v", q, got, want)
		}
	}
}
