// SPDX-License-Identifier: AGPL-3.0-only

package plaintext

import (
	"encoding/json"
	"os"
	"slices"
	"strings"
	"testing"
	"time"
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
		{"x **y", "x y"},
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

// The table csi-spl-wui/tests/unit/plain-text.test.mjs reads too: both sides
// give the same rows, and the one-line form is those rows joined (SPL-9574).
func TestSharedCases(t *testing.T) {
	raw, err := os.ReadFile("testdata/plain-text-cases.json")
	if err != nil {
		t.Fatal(err)
	}
	var cases []struct {
		In   string
		Rows []string
	}
	if err := json.Unmarshal(raw, &cases); err != nil || len(cases) == 0 {
		t.Fatalf("%d cases, err %v", len(cases), err)
	}
	for _, c := range cases {
		if got := Rows(c.In); !slices.Equal(got, c.Rows) {
			t.Errorf("Rows(%q) = %q, want %q", c.In, got, c.Rows)
		}
		want := strings.Join(strings.FieldsFunc(strings.Join(c.Rows, " "), IsSpace), " ")
		if got := Line(c.In); got != want {
			t.Errorf("Line(%q) = %q, want %q", c.In, got, want)
		}
	}
}

// SPL-9574 W1: marks that never close cost one pass. 16 times the text takes
// about 16 times as long, 100 and more when each mark reads to the end again.
// The ratio is judged, never milliseconds, and the best of 5 tries counts.
func TestUnclosedMarksTakeLinearTime(t *testing.T) {
	took := func(s string) time.Duration {
		start := time.Now()
		Rows(s)
		Line(s)
		return time.Since(start)
	}
	for _, mark := range []string{"*a ", "**a ", "_a ", "++a ", "~~a ", "[a](", "[a](/x", "![", "`a ``b ", "<http:a", " "} {
		best := 1e9
		for range 5 {
			small := took(strings.Repeat(mark, 3750/len(mark)) + "x")
			best = min(best, float64(took(strings.Repeat(mark, 60000/len(mark))+"x"))/float64(small))
			if best < 48 {
				break
			}
		}
		if best >= 48 {
			t.Fatalf("60 KB of %q takes %.0f times as long as 3.75 KB, want about 16", mark, best)
		}
	}
}
