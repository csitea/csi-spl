package hub_test

import (
	"net/http"
	"reflect"
	"sort"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9355 row P2-02 (spec 135 section 14.6): the store reads and writes the
// 11 issue fields, but no door of the hub takes or answers them yet (P2-03).
// A create, a PATCH, the open issue and the list answer the keys they
// answered before the fields existed. (A request that names a field is still
// refused bad_json by the strict decoder, as before.)
//
// Red control: give issueJSON a field from store.IssueFields (e.g.
// `AttrContext string `json:"attr_context"``) and the key sets differ.

// issueAnswerKeys are the keys each door answered before P2-02 (origin/master
// 71c1b00ff2 with this test: the same sets).
var issueAnswerKeys = map[string][]string{
	"create": {"assignee", "attrs", "canceled_at", "channel", "completed_at", "created_at", "created_by", "deadline",
		"description", "discussions", "epic", "key", "kind", "labels", "level", "number", "parent", "priority", "reviewer",
		"status", "task_id", "title", "updated_at", "updated_by"},
	"patch": {"assignee", "attrs", "canceled_at", "channel", "completed_at", "created_at", "created_by", "deadline",
		"description", "epic", "key", "kind", "labels", "level", "number", "parent", "priority", "reviewer",
		"status", "task_id", "title", "updated_at", "updated_by"},
	"get": {"assignee", "attrs", "canceled_at", "channel", "completed_at", "created_at", "created_by", "deadline",
		"description", "discussions", "epic", "key", "kind", "labels", "level", "number", "parent", "priority", "reviewer",
		"status", "task_id", "title", "unopened", "updated_at", "updated_by"},
}

func answerKeys(m map[string]any) []string {
	out := make([]string, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

func TestIssueFieldsNotAnswered(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	dev := seat(t, e, tid, rbac.Developer)
	code, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "Fields"})
	if code != http.StatusCreated {
		t.Fatalf("create: %d %v", code, out)
	}
	key, _ := issueOf(t, out)["key"].(string)
	answers := map[string]map[string]any{"create": issueOf(t, out)}
	code, out = call(t, e, tid, http.MethodPatch, "/v1/issues/"+key, dev, map[string]any{"title": "Fields 2"})
	if code != http.StatusOK {
		t.Fatalf("patch: %d %v", code, out)
	}
	answers["patch"] = issueOf(t, out)
	code, out = call(t, e, tid, http.MethodGet, "/v1/view/issues/"+key, dev, nil)
	if code != http.StatusOK {
		t.Fatalf("get: %d %v", code, out)
	}
	answers["get"] = issueOf(t, out)
	for door, m := range answers {
		if got := answerKeys(m); !reflect.DeepEqual(got, issueAnswerKeys[door]) {
			t.Errorf("%s answers keys %v, want %v", door, got, issueAnswerKeys[door])
		}
	}
	code, out = call(t, e, tid, http.MethodGet, "/v1/view/issues", dev, nil)
	rows, _ := out["issues"].([]any)
	if code != http.StatusOK || len(rows) != 1 {
		t.Fatalf("list: %d %v", code, out)
	}
	for _, f := range store.IssueFieldNames {
		if _, ok := rows[0].(map[string]any)[f]; ok {
			t.Errorf("list row answers %s", f)
		}
	}
}
