package search

import (
	"encoding/json"
	"strings"
	"testing"
)

// SPL-7592 (owner HUM-10 msg 13965d7e): "/search wf-14 is:archived
// type:message" was refused with "is: must be one of ...". is:archived and
// is:archive now parse exactly as in:archive; RED on the base, where both are
// a 400.
func TestIsArchivedIsInArchive(t *testing.T) {
	canon := func(q string) string {
		t.Helper()
		p, err := Parse(q, now)
		if err != nil {
			t.Fatalf("%q: %v", q, err)
		}
		p.Raw = ""
		for _, w := range p.Positive {
			w.Pos, w.Raw = 0, ""
		}
		j, _ := json.Marshal(p)
		return string(j)
	}
	cases := [][2]string{
		{"wf-14 is:archived type:message", "wf-14 in:archive type:message"},
		{"is:archive x", "in:archive x"},
		{"IS:Archived x", "in:archive x"},
		{"is:archived", "in:archive"},
	}
	for _, c := range cases {
		p, err := Parse(c[0], now)
		if err != nil {
			t.Fatalf("%q refused: %v", c[0], err)
		}
		if !p.Archive {
			t.Fatalf("%q: Archive=false, want the in:archive scope", c[0])
		}
		if got, want := canon(c[0]), canon(c[1]); got != want {
			t.Fatalf("%q parses unlike %q:\n got %s\nwant %s", c[0], c[1], got, want)
		}
	}
	// the same scope rules as in:archive: no negation, top level only
	for q, want := range map[string]string{
		"-is:archived x":    "cannot be negated",
		"x OR is:archived":  "must be a top-level term",
		"(x OR is:archive)": "must be a top-level term",
	} {
		if _, err := Parse(q, now); err == nil || !strings.Contains(err.Error(), want) {
			t.Fatalf("%q: err %v, want %q", q, err, want)
		}
	}
}

// An unknown is: / has: value names the closest valid filter; a far one
// keeps the plain list (the golden is:nope / has:nope).
func TestEnumRefusalNamesClosest(t *testing.T) {
	for q, want := range map[string]string{
		"is:archve x":  "; use in:archive",
		"is:archiving": "; use in:archive",
		"is:tas":       "; did you mean is:task?",
		"has:fle":      "; did you mean has:file?",
	} {
		_, err := Parse(q, now)
		if err == nil || !strings.HasSuffix(err.Error(), want) {
			t.Fatalf("%q: err %v, want suffix %q", q, err, want)
		}
	}
	for _, q := range []string{"is:zzzz", "has:nope"} {
		if _, err := Parse(q, now); err == nil || strings.Contains(err.Error(), ";") {
			t.Fatalf("%q: err %v, want the plain list", q, err)
		}
	}
}
