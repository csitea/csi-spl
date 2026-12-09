package hub_test

import (
	"net/http"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
)

// SPL-7385 (owner t1 4aebdaf5): Recent is "the last 24 hours' most visited
// topics" of "that particular user". POST /v1/me/visits records an open and
// answers the member's list, most opens first; GET answers the same; another
// member's opens are not theirs; a task_id that is not a uuid is refused.
func TestTopicVisitsDoor(t *testing.T) {
	r := newPrivacyRig(t)
	const (
		tA = "aaaaaaaa-0000-4000-8000-000000000001"
		tB = "bbbbbbbb-0000-4000-8000-000000000002"
	)
	visit := func(as, task string) (int, map[string]any) {
		t.Helper()
		return call(t, r.e, r.tid, http.MethodPost, "/v1/me/visits", as, map[string]any{"task_id": task})
	}
	ids := func(out map[string]any) (got []string, visits []float64) {
		rows, _ := out["topics"].([]any)
		for _, row := range rows {
			m, _ := row.(map[string]any)
			id, _ := m["task_id"].(string)
			n, _ := m["visits"].(float64)
			got, visits = append(got, id), append(visits, n)
		}
		return got, visits
	}
	for _, step := range []struct{ as, task string }{{"HUM-2", tA}, {"HUM-2", tB}, {"HUM-2", tB}, {"HUM-3", tA}} {
		if code, out := visit(step.as, step.task); code != http.StatusOK {
			t.Fatalf("POST %s as %s: %d %v", step.task, step.as, code, out)
		}
	}
	code, out := call(t, r.e, r.tid, http.MethodGet, "/v1/me/visits", "HUM-2", nil)
	got, n := ids(out)
	if code != http.StatusOK || len(got) != 2 || got[0] != tB || n[0] != 2 || got[1] != tA || n[1] != 1 {
		t.Fatalf("GET as HUM-2: %d %v, want %s x2 then %s x1", code, out, tB, tA)
	}
	if _, out = call(t, r.e, r.tid, http.MethodGet, "/v1/me/visits", "HUM-3", nil); len(out["topics"].([]any)) != 1 {
		t.Fatalf("CONTROL: HUM-3 sees %v, want only its own one open", out)
	}
	for _, bad := range []string{"", "lobby", "dispatch-4aebdaf5", tA + "x"} {
		if code, out := visit("HUM-2", bad); code != http.StatusBadRequest {
			t.Errorf("task_id %q: %d %v, want 400", bad, code, out)
		}
	}
}

// a-135 R7 W2: topic_visits keeps one row per open, so POST /v1/me/visits
// has an hourly ceiling per (tenant, member): past it, 429 rate_limited with
// a Retry-After and nothing stored; another member keeps their own window.
func TestTopicVisitsRateLimit(t *testing.T) {
	e := followEnv(t, func(o *hub.Options) { o.TopicVisitsWriteLimit = 3 })
	tid, _ := e.tenant()
	const tA = "aaaaaaaa-0000-4000-8000-000000000001"
	post := func(as string) (int, map[string]any) {
		t.Helper()
		return call(t, e, tid, http.MethodPost, "/v1/me/visits", as, map[string]any{"task_id": tA})
	}
	for i := 0; i < 3; i++ {
		if code, out := post("HUM-2"); code != http.StatusOK {
			t.Fatalf("POST %d as HUM-2: %d %v, want 200 under the limit", i+1, code, out)
		}
	}
	if code, out := post("HUM-2"); code != http.StatusTooManyRequests || out["error"] != "rate_limited" {
		t.Fatalf("POST 4 as HUM-2: %d %v, want 429 rate_limited", code, out)
	}
	_, out := call(t, e, tid, http.MethodGet, "/v1/me/visits", "HUM-2", nil)
	rows, _ := out["topics"].([]any)
	if len(rows) != 1 || rows[0].(map[string]any)["visits"].(float64) != 3 {
		t.Fatalf("GET as HUM-2: %v, want %s x3 (the refused open is not stored)", out, tA)
	}
	if code, out := post("HUM-3"); code != http.StatusOK {
		t.Fatalf("CONTROL: HUM-3 has its own window: %d %v", code, out)
	}
}
