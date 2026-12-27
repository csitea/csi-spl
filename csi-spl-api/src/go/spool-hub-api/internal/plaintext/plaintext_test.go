// SPDX-License-Identifier: AGPL-3.0-only

package plaintext

import (
	"slices"
	"strings"
	"testing"
)

// The cases of csi-spl-wui/tests/unit/plain-text.test.mjs, then SPL-9574's.
func TestLine(t *testing.T) {
	for _, c := range []struct{ in, want string }{
		{"Welcome to **#lobby**.", "Welcome to #lobby."},
		{"ask @c-001 in #ops", "ask @c-001 in #ops"},
		{"*one* _two_ __three__ ~~four~~ ++five++", "one two three four five"},
		{"`x`", "x"},
		{"run ``a `b` c``", "run a `b` c"},
		{"[docs](https://example.com)", "docs"},
		{"see ![chart](https://example.com/c.png) now", "see chart now"},
		{"<https://example.com>", "https://example.com"},
		{"> quote", "quote"},
		{"### Title ###", "Title"},
		{"- one\n* two\n1. three", "one two three"},
		{"- [x] done", "done"},
		{"```sh\nls\n```", "ls"},
		{"snake_case_name", "snake_case_name"},
		{"2 * 3 * 4", "2 * 3 * 4"},
		{"#lobby", "#lobby"},
		{`\*not bold\*`, "*not bold*"},
		{"  a\n\n  b  ", "a b"},
		{"", ""},
		{"**two\nlines** x", "two lines x"},
		{"**cut before its close", "cut before its close"},
		{"**[the post](https://example.com/cut", "the post"},
		{"2 ** 3", "2 ** 3"},
		{"2 ** 3 ** 4", "2 ** 3 ** 4"},
		{"x **y", "x **y"},
		{"+1 for it", "+1 for it"},
		{`\*\*not bold`, "**not bold"},
	} {
		if got := Line(c.in); got != c.want {
			t.Errorf("Line(%q) = %q, want %q", c.in, got, c.want)
		}
	}
}

func TestRows(t *testing.T) {
	got := Rows("\n# **Head\n\nline** a\n```go\nline b\n```\n  \n**open [x](https://example.com/y")
	if want := []string{"Head", "line a", "line b", "open x"}; !slices.Equal(got, want) {
		t.Errorf("Rows = %q, want %q", got, want)
	}
	if got := Rows(strings.Repeat("\n", 3)); got != nil {
		t.Errorf("Rows(blank) = %q, want none", got)
	}
}
