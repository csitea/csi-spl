package hub

import (
	"sort"
	"strconv"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-7275: an agent assignee is stored bare (c-198) or box-qualified
// (c-198@box-a); the filter matches across the two forms in both directions,
// never the same id on another box.
func TestIssueFilterAssigneeAnyBox(t *testing.T) {
	all := []store.Issue{
		{Number: 1, Assignee: "c-198@box-a"},
		{Number: 2, Assignee: "c-198"},
		{Number: 3, Assignee: "c-198@box-b"},
		{Number: 4, Assignee: "c-199@box-a"},
		{Number: 5, Assignee: ""},
		{Number: 6, Assignee: "HUM-10"},
		{Number: 7, Assignee: "@box-a"},
	}
	get := getterOf(all)
	for q, want := range map[string]string{
		"c-198":              "1,2,3", // bare filter: the id on any box
		"c-198@box-a":        "1,2",   // qualified filter: that box and the bare-stored id
		"c-198@box-b":        "2,3",
		"c-198@box-a,none":   "1,2,5",
		"c-198@box-a,c-199":  "1,2,4",
		"c-19":               "",
		"none":               "5",
		"HUM-10":             "6",
		"c-199@box-b,HUM-10": "6",
	} {
		f, ie := parseIssueFilter(map[string][]string{"assignee": {q}}, "HUM-10")
		if ie != nil {
			t.Fatalf("%s: %v", q, ie)
		}
		var got []string
		for _, i := range all {
			if f.match(i, get) {
				got = append(got, strconv.Itoa(i.Number))
			}
		}
		sort.Strings(got)
		if g := strings.Join(got, ","); g != want {
			t.Errorf("assignee=%s: got %q want %q", q, g, want)
		}
	}
}

// SPL-7275: one filter id against one stored id. The WUI test
// (tests/unit/issues-assignee-box.test.mjs) pins the same table, so the hub
// and the WUI give the same answer, malformed ids included ("" is none).
func TestAssigneeAllowsPairs(t *testing.T) {
	for _, c := range []struct {
		want, got string
		ok        bool
	}{
		{"c-198", "c-198", true},
		{"c-198", "c-198@box-a", true},
		{"c-198@box-a", "c-198", true},
		{"c-198@box-a", "c-198@box-a", true},
		{"c-198@box-a", "c-198@box-b", false},
		{"c-198", "c-198x", false},
		{"c-198", "c-198x@box-a", false},
		{"c-19", "c-198@box-a", false},
		{"c-198@", "c-198@box-a", false},
		{"c-198@box-a", "c-198@", false},
		{"c-198@", "c-198", false},
		{"c-198", "c-198@", false},
		{"c-198@", "c-198@", true},
		{"c-198@@box-a", "c-198@box-b", false},
		{"c-198@box-b", "c-198@@box-a", false},
		{"c-198@box-a@x", "c-198", false},
		{"c-198", "c-198@box-a@x", false},
		{"", "@box-a", false},
		{"@box-a", "", false},
		{"@box-a", "c-198", false},
		{"", "", true},
	} {
		if got := assigneeAllows(map[string]bool{c.want: true}, c.got); got != c.ok {
			t.Errorf("filter %q vs stored %q: got %v want %v", c.want, c.got, got, c.ok)
		}
	}
}
