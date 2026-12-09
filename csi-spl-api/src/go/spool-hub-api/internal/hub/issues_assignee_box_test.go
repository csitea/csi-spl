package hub

import (
	"sort"
	"strconv"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-7275: an agent assignee is stored bare (c-198) or box-qualified
// (c-198@sat); the filter matches across the two forms in both directions,
// never the same id on another box.
func TestIssueFilterAssigneeAnyBox(t *testing.T) {
	all := []store.Issue{
		{Number: 1, Assignee: "c-198@sat"},
		{Number: 2, Assignee: "c-198"},
		{Number: 3, Assignee: "c-198@tnk"},
		{Number: 4, Assignee: "c-199@sat"},
		{Number: 5, Assignee: ""},
		{Number: 6, Assignee: "HUM-10"},
	}
	get := getterOf(all)
	for q, want := range map[string]string{
		"c-198":            "1,2,3", // bare filter: the id on any box
		"c-198@sat":        "1,2",   // qualified filter: that box and the bare-stored id
		"c-198@tnk":        "2,3",
		"c-198@sat,none":   "1,2,5",
		"c-19":             "",
		"none":             "5",
		"HUM-10":           "6",
		"c-199@tnk,HUM-10": "6",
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
