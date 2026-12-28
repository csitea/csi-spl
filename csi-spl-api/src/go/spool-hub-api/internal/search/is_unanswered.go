package search

import (
	"regexp"
	"strings"
	"time"
)

// has:poll and is:unanswered (spec 209 section 4.10, row A4, SPL-8762), the
// two terms of the built-in "Unanswered polls" view (owner HUM-10, msg
// 8564b6b6). Both apply to messages only.

// HasPoll: a poll form (how-to-post.md section 7), a line starting with
// ```poll. The same test as the trigger that keeps messages.has_poll (rdb
// 0420), so the stores agree.
func HasPoll(body string) bool {
	return strings.HasPrefix(body, "```poll") || strings.Contains(body, "\n```poll")
}

// PollEndsRE finds the end time of a poll form (SPL-9830, how-to-post.md
// section 7), its line `Ends: 2026-12-26T10:30Z`: group 1 is the time without
// the Z. It reads the same in Go and in PostgreSQL, so the stores agree.
const PollEndsRE = "(?i)(?:^|\n)```poll[ \t\r]*\n(?:[^`\n][^\n]*\n|\n)*?[ \t]*ends:[ \t]*" +
	`([0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}(?::[0-9]{2})?)Z`

var pollEndsRE = regexp.MustCompile(PollEndsRE)

// PollEnded: body's poll form has an end time and it has come. The times are
// compared as text, as the SQL does, so no odd date in a body fails a search.
func PollEnded(body string, now time.Time) bool {
	m := pollEndsRE.FindStringSubmatch(body)
	return m != nil && strings.Replace(m[1], " ", "T", 1) <= now.UTC().Format("2006-01-02T15:04:05")
}
