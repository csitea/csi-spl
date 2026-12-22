package hub_test

import (
	"fmt"
	"net/http"
	"slices"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// SPL-8992 (owner HUM-10, t1 b53a052b, msg fa4319c9): "the archived issues
// MUST be shown always at the end of the list ... REGARDLESS Of by which
// attribute is sorted". Every sort, both directions, walked page by page:
// no archived row comes before a live one, and the live rows keep the order
// the list without archived rows has. limit=3 puts a page break inside
// the archived part, so an archived row's cursor is read too.
func TestIssuesArchivedLast(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	admin := seat(t, e, tid, rbac.Admin)
	dev := seat(t, e, tid, rbac.Developer)

	archived := map[string]bool{}
	for k := 1; k <= 12; k++ {
		body := map[string]any{"title": fmt.Sprintf("row %02d", k), "priority": 1 + k%5}
		if k%2 == 0 {
			body["deadline"] = fmt.Sprintf("2026-11-%02dT12:00:00Z", 1+k)
			body["assignee"] = dev
		}
		code, out := call(t, e, tid, http.MethodPost, "/v1/issues", admin, body)
		if code != http.StatusCreated {
			t.Fatalf("create %d: %d %v", k, code, out)
		}
		if k%3 != 0 {
			continue
		}
		key := issueOf(t, out)["key"].(string)
		if c, o := call(t, e, tid, http.MethodPost, "/v1/issues/"+key+"/archive", admin, nil); c != http.StatusOK {
			t.Fatalf("archive %s: %d %v", key, c, o)
		}
		archived[key] = true
	}

	for _, by := range []string{"priority", "level", "deadline", "updated", "created", "number", "title", "status", "assignee", "label", "default"} {
		for _, dir := range []string{"asc", "desc"} {
			q := "sort=" + by + "&dir=" + dir
			all := walk(t, e, tid, dev, q+"&include_archived=1&limit=3", 20)
			if len(all) != 12 {
				t.Fatalf("%s: %d rows, want 12: %v", q, len(all), all)
			}
			first := slices.IndexFunc(all, func(k string) bool { return archived[k] })
			for _, k := range all[first:] {
				if !archived[k] {
					t.Errorf("%s: live %s after an archived row: %v", q, k, all)
					break
				}
			}
			// CONTROL: the live part is the order of the list without archived rows.
			live := walk(t, e, tid, dev, q+"&limit=3", 20)
			if !slices.Equal(all[:first], live) {
				t.Errorf("%s: live part %v, want %v", q, all[:first], live)
			}
		}
	}
}
