package search

import (
	"reflect"
	"strings"
	"testing"
	"time"
)

// Grammar 1.14 (spec 209 section 4.10, row A4, SPL-8762): has:poll and
// is:unanswered search messages only. RED CONTROL: without their enum rows
// every query here is a 400.
func TestPollTermsGrammar(t *testing.T) {
	poll, plain := "Pick one\n```poll\nq?\n(A) a\n```", "hi"
	cases := []struct {
		q    string
		want [4]bool // open poll, answered poll, open plain, answered plain
	}{
		{"has:poll is:unanswered", [4]bool{true, false, false, false}},
		{"HAS:Poll is:UNANSWERED", [4]bool{true, false, false, false}},
		{"has:poll", [4]bool{true, true, false, false}},
		{"is:unanswered", [4]bool{true, false, true, false}},
		{"has:poll -is:unanswered", [4]bool{false, true, false, false}},
		{"-has:poll is:unanswered", [4]bool{false, false, true, false}},
		{"has:poll OR is:unanswered", [4]bool{true, true, true, false}},
		{"type:message has:poll is:unanswered pick", [4]bool{true, false, false, false}},
	}
	for _, c := range cases {
		q, err := Parse(c.q, now)
		if err != nil {
			t.Errorf("%q refused: %v", c.q, err)
			continue
		}
		if !reflect.DeepEqual(q.Types, []Type{TypeMessage}) {
			t.Errorf("%q types %v, want message only", c.q, q.Types)
		}
		got := [4]bool{}
		for i, m := range []Msg{{Body: poll, Unanswered: true}, {Body: poll}, {Body: plain, Unanswered: true}, {Body: plain}} {
			got[i] = MatchMsg(q.Root, m)
		}
		if got != c.want {
			t.Errorf("%q: %v, want %v", c.q, got, c.want)
		}
	}
	for q, want := range map[string]string{
		"has:poll type:topic":      "does not apply to type:topic",
		"is:unanswered type:issue": "does not apply to type:issue",
		"has:pol":                  "did you mean has:poll?",
		"is:unanswerd":             "did you mean is:unanswered?",
		"is:poll":                  "is: must be one of",
	} {
		if _, err := Parse(q, now); err == nil || !strings.Contains(err.Error(), want) {
			t.Errorf("%q: err %v, want %q", q, err, want)
		}
	}
}

// HasPoll is the has_poll trigger's test (rdb 0420): a line that starts with
// the fence. RED CONTROL: strings.Contains(body, "```poll") takes the fence
// inside a line.
func TestHasPoll(t *testing.T) {
	for body, want := range map[string]bool{
		"```poll\nq?\n```": true, "x\n```poll\nq?\n```": true, "x\r\n```poll": true, "```poll": true,
		"": false, "poll": false, "a ```poll in a line": false, " ```poll": false, "```sh\npoll\n```": false, "x\n``poll": false,
	} {
		if got := HasPoll(body); got != want {
			t.Errorf("HasPoll(%q) = %v, want %v", body, got, want)
		}
	}
}

// SPL-9830: a form's end time. RED CONTROL: PollEnded always false.
func TestPollEnded(t *testing.T) {
	at := time.Date(2026, 12, 26, 10, 30, 0, 0, time.UTC)
	form := func(end string) string { return "x\n```poll\nq?\n(A) a\n" + end + "\n```" }
	for _, c := range []struct {
		body string
		now  time.Time
		want bool
	}{
		{form("Ends: 2026-12-26T10:30Z"), at.Add(-time.Second), false},
		{form("Ends: 2026-12-26T10:30Z"), at, true},
		{form("ends: 2026-12-26 10:30:05Z"), at, false},
		{form("ENDS:2026-12-26 10:30:05Z\r"), at.Add(5 * time.Second), true},
		{form("Ends: 2026-12-26T10:30Z"), at.In(time.FixedZone("", 7200)), true},
		{"```poll\nEnds: 2026-12-26T10:30Z\nq?\n\n(A) a\n```", at, true},
		{form(""), at, false},
		{form("Ends: 2026-12-26T10:30"), at, false},
		{form("The month ends: 2026-12-26T10:30Z"), at, false},
		{form("") + "\nEnds: 2026-12-26T10:30Z", at, false},
		{"Ends: 2026-12-26T10:30Z", at, false},
	} {
		if got := PollEnded(c.body, c.now); got != c.want {
			t.Errorf("PollEnded(%q, %s) = %v, want %v", c.body, c.now, got, c.want)
		}
	}
}
