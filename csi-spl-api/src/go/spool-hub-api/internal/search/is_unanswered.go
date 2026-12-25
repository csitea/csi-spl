package search

import "strings"

// has:poll and is:unanswered (spec 209 section 4.10, row A4, SPL-8762), the
// two terms of the built-in "Unanswered polls" view (owner HUM-10, msg
// 8564b6b6). Both apply to messages only.

// HasPoll: a poll form (how-to-post.md section 7), a line starting with
// ```poll. The same test as the trigger that keeps messages.has_poll (rdb
// 0420), so the stores agree.
func HasPoll(body string) bool {
	return strings.HasPrefix(body, "```poll") || strings.Contains(body, "\n```poll")
}
