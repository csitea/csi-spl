package hub_test

import (
	"net/http"
	"net/url"
	"strings"
	"testing"
)

// TestWorkspaceDocGridColumnFilter (SPL-7509): the grid's per-column
// filters, f.<col>=<text>, keep the rows whose column contains the text,
// case-insensitive; Meta is the attrs as "key: value" lines, and a space
// around the colon does not count, so status:open finds "status: open".
// Several filters, and q, must all hold. An unknown column, a repeated one
// or a text over 200 characters is a 400.
func TestWorkspaceDocGridColumnFilter(t *testing.T) {
	e, tid, as := docTreeEnv(t)
	doc, ids := docTree(t, e, tid, as)
	items := docTreeAPI + "/" + doc + "/items/"
	mustCall(t, e, tid, http.MethodPatch, items+ids["B.1"], as,
		map[string]any{"field": "attrs", "value": `{"status":"open","category":"Travel  costs"}`, "rev": 1}, 200)
	mustCall(t, e, tid, http.MethodPatch, items+ids["C"], as,
		map[string]any{"field": "attrs", "value": `{"status":"Closed","tag":"q4"}`, "rev": 1}, 200)
	grid := docTreeAPI + "/" + doc + "/grid?"
	for _, c := range []struct{ q, want string }{
		{"f.meta=" + url.QueryEscape("status:open"), "2.1 B.1"},
		{"f.meta=" + url.QueryEscape("STATUS : Open"), "2.1 B.1"},
		{"f.meta=" + url.QueryEscape("category: travel costs"), "2.1 B.1"},
		{"f.meta=status", "2.1 B.1, 3 C"},
		{"f.meta=status&f.title=c", "3 C"},
		{"f.meta=status&q=b.1", "2.1 B.1"},
		{"f.meta=status&sort=title&desc=1", "3 C, 2.1 B.1"},
		{"f.level=3", "2.1.1 B.1.1"},
		{"f.outline=2.1", "2.1 B.1, 2.1.1 B.1.1"},
		{"f.body=" + url.QueryEscape("OF B"), "2 B, 2.1 B.1, 2.1.1 B.1.1"},
		{"f.meta=+", "1 A, 2 B, 2.1 B.1, 2.1.1 B.1.1, 3 C"},
		{"f.meta=nothing", ""},
	} {
		if got := outlines(mustCall(t, e, tid, http.MethodGet, grid+c.q, as, nil, 200)); got != c.want {
			t.Fatalf("grid %s = %q, want %q", c.q, got, c.want)
		}
	}
	for _, q := range []string{"f.nope=x", "f.meta=a&f.meta=b", "f.meta=" + strings.Repeat("x", 201)} {
		mustCall(t, e, tid, http.MethodGet, grid+q, as, nil, 400)
	}
	t.Logf("grid column filters: meta contains (colon-space folded), level, outline, body, AND with q and sort; 400 on a bad column")
}
