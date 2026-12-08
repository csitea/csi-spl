package hub_test

import (
	"encoding/json"
	"net/http"
	"net/url"
	"strings"
	"testing"
)

// gridFilterDoc is docTree with attrs on A, B.1 and C: the grid filter
// tests' document. A and B.1 are open in two spellings, C is closed.
func gridFilterDoc(t *testing.T) (*env, string, string, string) {
	t.Helper()
	e, tid, as := docTreeEnv(t)
	doc, ids := docTree(t, e, tid, as)
	items := docTreeAPI + "/" + doc + "/items/"
	for name, attrs := range map[string]string{
		"A":   `{"status":"OPEN","tag":"q4"}`,
		"B.1": `{"status":"open","category":"Travel  costs"}`,
		"C":   `{"status":"Closed","tag":"q4"}`,
	} {
		mustCall(t, e, tid, http.MethodPatch, items+ids[name], as, map[string]any{"field": "attrs", "value": attrs, "rev": 1}, 200)
	}
	return e, tid, as, docTreeAPI + "/" + doc + "/grid?"
}

// TestWorkspaceDocGridColumnFilter (SPL-7509): the grid's per-column
// filters, f.<col>=<text>, keep the rows whose column contains the text,
// case-insensitive; Meta is the attrs as "key: value" lines, and a space
// around the colon does not count, so status:open finds "status: open".
// Several filters, and q, must all hold. An unknown column, a repeated one
// or a text over 200 characters is a 400.
func TestWorkspaceDocGridColumnFilter(t *testing.T) {
	e, tid, as, grid := gridFilterDoc(t)
	for _, c := range []struct{ q, want string }{
		{"f.meta=" + url.QueryEscape("status:open"), "1 A, 2.1 B.1"},
		{"f.meta=" + url.QueryEscape("STATUS : Open"), "1 A, 2.1 B.1"},
		{"f.meta=" + url.QueryEscape("category: travel costs"), "2.1 B.1"},
		{"f.meta=status", "1 A, 2.1 B.1, 3 C"},
		{"f.meta=status&f.title=c", "3 C"},
		{"f.meta=status&q=b.1", "2.1 B.1"},
		{"f.meta=status&sort=title&desc=1", "3 C, 2.1 B.1, 1 A"},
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

// TestWorkspaceDocGridPickers (SPL-7509, the owner's poll answer C): the
// value pickers level=<n> and a.<key>=<value> keep the rows whose value
// EQUALS the pick (any case, not a contains), ANDed with the other filters;
// facets=<key>,... lists the distinct values of the WHOLE document, sorted,
// one per spelling-insensitive value, whatever the filters keep.
func TestWorkspaceDocGridPickers(t *testing.T) {
	e, tid, as, grid := gridFilterDoc(t)
	for _, c := range []struct{ q, want string }{
		{"a.status=open", "1 A, 2.1 B.1"},
		{"a.status=op", ""},
		{"level=1", "1 A, 2 B, 3 C"},
		{"level=2&a.status=open", "2.1 B.1"},
		{"a.tag=Q4&f.title=c", "3 C"},
		{"a.category=" + url.QueryEscape("travel  costs"), "2.1 B.1"},
		{"level=&a.status=", "1 A, 2 B, 2.1 B.1, 2.1.1 B.1.1, 3 C"},
	} {
		if got := outlines(mustCall(t, e, tid, http.MethodGet, grid+c.q, as, nil, 200)); got != c.want {
			t.Fatalf("grid %s = %q, want %q", c.q, got, c.want)
		}
	}
	g := mustCall(t, e, tid, http.MethodGet, grid+"facets=level,status,tag,category,none&a.status=closed", as, nil, 200)
	got, _ := json.Marshal(g["facets"])
	want := `{"category":["Travel  costs"],"level":["1","2","3"],"none":[],"status":["Closed","OPEN"],"tag":["q4"]}`
	if string(got) != want || outlines(g) != "3 C" {
		t.Fatalf("facets = %s (rows %q), want %s over the whole doc (rows \"3 C\")", got, outlines(g), want)
	}
	if _, ok := mustCall(t, e, tid, http.MethodGet, grid, as, nil, 200)["facets"]; ok {
		t.Fatalf("a grid read without facets= carries facets")
	}
	for _, q := range []string{"level=0", "level=x", "level=01", "level=%2B1", "level=-1", "level=1.0", "level=1e1", "a.bad%20key=x", "a.status=a&a.status=b",
		"facets=" + strings.Repeat("k,", 10) + "k", "facets=" + url.QueryEscape("a b")} {
		mustCall(t, e, tid, http.MethodGet, grid+q, as, nil, 400)
	}
	t.Logf("grid pickers: level and a.<key> equal (any case), AND with f.<col>; facets over the whole doc: %s", got)
}
