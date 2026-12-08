package hub

import (
	"encoding/json"
	"slices"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// TestDocTreeFacetOrderTotal (SPL-7509, R7 W1): the facet order is a total
// order on mixed values: digits-only numbers first by value, equal numbers
// by their text, then text without case, then by bytes. Every triple is
// transitive and only equal strings compare equal; the old order cycled on
// "2" < "10" < "1a" < "2" and held "01" equal to "1".
func TestDocTreeFacetOrderTotal(t *testing.T) {
	vals := []string{"2", "10", "1a", "01", "1", "-1", "+1", "B", "b", "a", "007", "99999999999999999999999"}
	got := slices.Clone(vals)
	slices.SortFunc(got, docTreeFacetOrder)
	want := []string{"01", "1", "2", "007", "10", "99999999999999999999999", "+1", "-1", "1a", "a", "B", "b"}
	if !slices.Equal(got, want) {
		t.Fatalf("facet order = %q, want %q", got, want)
	}
	for _, a := range vals {
		for _, b := range vals {
			if (docTreeFacetOrder(a, b) == 0) != (a == b) || docTreeFacetOrder(a, b) != -docTreeFacetOrder(b, a) {
				t.Fatalf("order(%q, %q) = %d, order(%q, %q) = %d", a, b, docTreeFacetOrder(a, b), b, a, docTreeFacetOrder(b, a))
			}
			for _, c := range vals {
				if docTreeFacetOrder(a, b) < 0 && docTreeFacetOrder(b, c) < 0 && docTreeFacetOrder(a, c) >= 0 {
					t.Fatalf("not transitive: %q < %q < %q but not %q < %q", a, b, c, a, c)
				}
			}
		}
	}
}

// TestDocTreeBlankAttrIsEmpty (SPL-7509, R7 N2): a blank attrs value is
// empty everywhere: no Meta line, no facet value, no picker match.
func TestDocTreeBlankAttrIsEmpty(t *testing.T) {
	it := store.DocItem{Depth: 1, Attrs: json.RawMessage(`{"status":"   ","tag":" q4 "}`)}
	if got := docTreeMeta(&it); got != "tag: q4" {
		t.Fatalf("meta = %q, want %q", got, "tag: q4")
	}
	f := docTreeFacets([]store.DocItem{it}, []string{"status", "tag"})
	if len(f["status"]) != 0 || !slices.Equal(f["tag"], []string{"q4"}) {
		t.Fatalf("facets = %v, want status none, tag [q4]", f)
	}
	if got := docTreePickOf(&it, docTreeAttrs(&it), "a.status"); got != "" {
		t.Fatalf("picker value of a blank status = %q, want empty", got)
	}
}
