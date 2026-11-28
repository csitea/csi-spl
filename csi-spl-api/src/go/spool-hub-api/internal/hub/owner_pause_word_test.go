package hub

import "testing"

// Spec 179 3.2 layer B1 and 4.1 item 2 (row B2, SPL-6770; owner Q4 A): the
// directive table. Every "Matches" and "Does not match" example of the spec
// is a case, plus the own-text rule (a quoted or code directive is talk).
// RED CONTROL: drop the trailing `$` of pauseWordRe -> "Pause agents
// tomorrow" and "pause agents if CI is red" match and the table fails.
func TestPauseDirective(t *testing.T) {
	for _, c := range []struct {
		body   string
		op     int
		reason string
	}{
		// spec 3.2 Matches
		{"Pause all agents on this discussion. No need to stand by", pauseWordPause, "No need to stand by"},
		{"Pause agents", pauseWordPause, ""},
		{"/pause", pauseWordPause, ""},
		// spec 3.2 Does not match
		{"Pause agents? what do you think", pauseWordNone, ""},
		{"Pause agents tomorrow", pauseWordNone, ""},
		{"pause agents if CI is red", pauseWordNone, ""},
		// spec 4.1 item 2: resume, and its question that does not match
		{"Resume agents", pauseWordResume, ""},
		{"/resume-agents", pauseWordResume, ""},
		{"Unpause all agents on this topic.", pauseWordResume, ""},
		{"Resume agents?", pauseWordNone, ""},
		// the rest of the pattern, and the reason from the lines after
		{"/pause-agents!", pauseWordPause, ""},
		{"PAUSE ALL AGENTS ON THIS TOPIC.", pauseWordPause, ""},
		{"Pause agents.\nCI is red on master\nback after the fix", pauseWordPause, "CI is red on master\nback after the fix"},
		{"\n\n  pause agents on this discussion!  waiting for the owner", pauseWordPause, "waiting for the owner"},
		// own text only: a quote, a code span or a fence is not the poster's word
		{"> Pause all agents on this discussion.\nwhy did they stop?", pauseWordNone, ""},
		{"`Pause agents`", pauseWordNone, ""},
		{"```\nPause agents\n```", pauseWordNone, ""},
		// not the first line, or not the whole line
		{"hello\nPause agents", pauseWordNone, ""},
		{"please Pause agents", pauseWordNone, ""},
		{"", pauseWordNone, ""},
	} {
		op, reason := pauseDirective(c.body)
		if op != c.op || reason != c.reason {
			t.Errorf("%q: op %d reason %q, want %d %q", c.body, op, reason, c.op, c.reason)
		}
	}
}
