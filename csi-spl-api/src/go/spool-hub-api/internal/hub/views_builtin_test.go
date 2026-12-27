package hub_test

import (
	"fmt"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/search"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 209 row A5 (SPL-8763), section 9.1: the built-in first view of a
// person's Favorites, on the Memory store and, with SPOOL_TEST_PG_DSN set
// (the hub-pg job), on Postgres.
//
// RED CONTROLS (each run by hand, outputs in the commit body):
//   - the built-in view counted against store.ViewsCap: TestViewsBuiltinCap;
//   - refuseBuiltin dropped from PATCH or DELETE: TestViewsBuiltinRefusals;
//   - the built-in id let through PUT /v1/views/order: TestViewsBuiltinRefusals;
//   - hasBuiltin true for a box: TestViewsBuiltinNotForABox.

const builtinID = "00000000-0000-4000-8000-000000000001"

// raw answers who's GET /v1/views items, the built-in one included.
func (r *viewsRig) raw(t *testing.T, who string) []any {
	t.Helper()
	code, out := r.call(t, who, "GET", "/v1/views", nil)
	vs, ok := out["views"].([]any)
	if code != http.StatusOK || !ok {
		t.Fatalf("list as %.12s: %d %v", who, code, out)
	}
	return vs
}

// checkBuiltinFirst: vs starts with the built-in view, whole, and holds no
// other item marked builtin.
func checkBuiltinFirst(t *testing.T, vs []any) {
	t.Helper()
	if len(vs) == 0 {
		t.Fatal("an empty list, want the built-in view first")
	}
	got := vs[0].(map[string]any)
	want := map[string]any{"view_id": builtinID, "name": "Unanswered polls", "q": "has:poll is:unanswered", "sort": "newest",
		"types": nil, "position": float64(0), "builtin": true, "updated_at": "1970-01-01T00:00:00Z"}
	if fmt.Sprint(got) != fmt.Sprint(want) {
		t.Fatalf("first view: got %v, want %v", got, want)
	}
	for _, v := range vs[1:] {
		if b, ok := v.(map[string]any)["builtin"]; ok {
			t.Fatalf("a stored view carries builtin=%v: %v", b, v)
		}
	}
}

// With no stored view the list is the built-in view alone, and its line is
// one the hub's grammar runs with no warning (an unknown operator would be
// searched as text).
func TestViewsBuiltinFirst(t *testing.T) {
	r := newViewsRig(t)
	vs := r.raw(t, "HUM-2")
	checkBuiltinFirst(t, vs)
	if len(vs) != 1 {
		t.Fatalf("0 stored views: %d items, want 1", len(vs))
	}
	pq, err := search.Parse(vs[0].(map[string]any)["q"].(string), time.Now())
	if err != nil || len(pq.Warnings) != 0 {
		t.Fatalf("the built-in line: %v, warnings %v", err, pq.Warnings)
	}
	a, b := r.save(t, "HUM-2", "A", "a"), r.save(t, "HUM-2", "B", "b")
	code, out := r.call(t, "HUM-2", "PUT", "/v1/views/order", map[string]any{"view_ids": []string{b, a}})
	if code != http.StatusOK {
		t.Fatalf("reorder: %d %v", code, out)
	}
	for what, got := range map[string][]any{"the order's answer": out["views"].([]any), "the list": r.raw(t, "HUM-2")} {
		checkBuiltinFirst(t, got)
		if len(got) != 3 || got[1].(map[string]any)["view_id"] != b || got[2].(map[string]any)["view_id"] != a {
			t.Fatalf("%s after the reorder: %v", what, got)
		}
	}
}

// It is outside the cap: 100 stored views are saved through the API and read
// as 101 items; the next save is views_cap.
func TestViewsBuiltinCap(t *testing.T) {
	r := newViewsRig(t)
	r.fill(t, "HUM-2", store.ViewsCap-1)
	r.save(t, "HUM-2", "the 100th", "x")
	vs := r.raw(t, "HUM-2")
	checkBuiltinFirst(t, vs)
	if len(vs) != store.ViewsCap+1 {
		t.Fatalf("100 stored views: %d items, want %d", len(vs), store.ViewsCap+1)
	}
	if code, out := r.call(t, "HUM-2", "POST", "/v1/views", map[string]any{"name": "one more", "q": "x"}); code != 409 || out["error"] != "views_cap" {
		t.Fatalf("101st stored view: %d %v", code, out)
	}
}

// PATCH and DELETE are 409 built_in_view, an order that names it is 400
// bad_order, and nothing changes.
func TestViewsBuiltinRefusals(t *testing.T) {
	r := newViewsRig(t)
	order := func(ids ...string) map[string]any { return map[string]any{"view_ids": ids} }
	check := func(name, method, path string, body any, code int, token string) {
		t.Helper()
		if got, out := r.call(t, "HUM-2", method, path, body); got != code || out["error"] != token {
			t.Errorf("%s: %d %v, want %d %s", name, got, out, code, token)
		}
	}
	check("order of it alone, 0 stored", "PUT", "/v1/views/order", order(builtinID), 400, "bad_order")
	a, b := r.save(t, "HUM-2", "A", "a"), r.save(t, "HUM-2", "B", "b")
	check("rename", "PATCH", "/v1/views/"+builtinID, map[string]any{"name": "Mine"}, 409, "built_in_view")
	check("edit", "PATCH", "/v1/views/"+builtinID, map[string]any{"q": "x"}, 409, "built_in_view")
	check("delete", "DELETE", "/v1/views/"+builtinID, nil, 409, "built_in_view")
	check("order with it first", "PUT", "/v1/views/order", order(builtinID, b, a), 400, "bad_order")
	check("order with it in a stored view's place", "PUT", "/v1/views/order", order(builtinID, a), 400, "bad_order")
	checkBuiltinFirst(t, r.raw(t, "HUM-2"))
	eqLines(t, "the stored views kept", r.list(t, "HUM-2"), "A@0", "B@1")
}

// A box starts with an empty list and never gets the built-in view.
func TestViewsBuiltinNotForABox(t *testing.T) {
	r := newViewsRig(t)
	b := r.e.box(r.tid, "box-builtin", "c-102")
	r.e.pin(r.tid, b)
	agent := "Bearer " + r.e.uploadToken(r.tid, b)
	if vs := r.raw(t, agent); len(vs) != 0 {
		t.Fatalf("a box's first list: %v, want empty", vs)
	}
	r.save(t, agent, "Box view", "x")
	if vs := r.raw(t, agent); len(vs) != 1 || vs[0].(map[string]any)["name"] != "Box view" {
		t.Fatalf("a box's list: %v, want its one view", vs)
	}
}
