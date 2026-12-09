package hub_test

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-7607: POST /v1/perf/ui-counts takes allow-listed keys only and the
// admin read shows the caller's workspace only. Memory store, and Postgres
// when SPOOL_TEST_PG_DSN is set.

// postUICounts POSTs body as text/plain (the beacon's type).
func postUICounts(t *testing.T, e *env, tid, as string, body any) int {
	t.Helper()
	raw, _ := json.Marshal(body)
	if str, ok := body.(string); ok { // a raw body, sent as is
		raw = []byte(str)
	}
	req, _ := http.NewRequest(http.MethodPost, e.url(tid)+"/v1/perf/ui-counts", bytes.NewReader(raw))
	req.Header.Set("Content-Type", "text/plain;charset=UTF-8")
	if as != "" {
		req.Header.Set(memberHeader, as)
	}
	resp, err := e.client.Do(req)
	if err != nil {
		t.Fatalf("post ui counts: %v", err)
	}
	resp.Body.Close()
	return resp.StatusCode
}

// uiCountsStored waits for the writer to store want opens of tid in total.
func uiCountsStored(t *testing.T, e *env, tid string, want int64) []store.UIFeatureCount {
	t.Helper()
	uc := e.st.(store.UIFeatureCounts)
	deadline := time.Now().Add(5 * time.Second)
	for {
		rows, err := uc.ListUIFeatureCounts(context.Background(), tid, time.Time{})
		if err != nil {
			t.Fatal(err)
		}
		var sum int64
		for _, r := range rows {
			sum += r.Opens
		}
		if sum >= want || time.Now().After(deadline) {
			if sum != want {
				t.Fatalf("tenant %s: %d stored opens, want %d (%+v)", tid, sum, want, rows)
			}
			return rows
		}
		time.Sleep(20 * time.Millisecond)
	}
}

func counts(kv ...any) map[string]any {
	c := map[string]any{}
	for i := 0; i+1 < len(kv); i += 2 {
		c[kv[i].(string)] = kv[i+1]
	}
	return map[string]any{"counts": c}
}

func TestUICountsRejectsUnknownKey(t *testing.T) {
	e, tid, dev := perfEnv(t, nil)
	if code := postUICounts(t, e, tid, dev, counts("route:home", 2, "panel:user_menu", 1)); code != http.StatusAccepted {
		t.Fatalf("CONTROL: good batch = %d", code)
	}
	uiCountsStored(t, e, tid, 3)
	for name, body := range map[string]any{
		"unknown key":    counts("dialog:nope", 1),
		"user id as key": counts("panel:user_id", 1),
		"url as key":     counts("route:/t/0b6e", 1),
		"zero":           counts("route:home", 0),
		"over the max":   counts("route:home", store.UIFeatureOpensMax+1),
		"not a number":   counts("route:home", "1"),
		"extra field":    map[string]any{"counts": map[string]int{"route:home": 1}, "user_id": "h-1"},
		"message text":   map[string]any{"counts": map[string]int{"route:home": 1}, "text": "hello"},
		"not an object":  []int{1},
		"trailing value": `{"counts":{"route:home":1}} {"user_id":"h-1"}`,
	} {
		if code := postUICounts(t, e, tid, dev, body); code != http.StatusBadRequest {
			t.Errorf("%s: %d, want 400", name, code)
		}
	}
	if code := postUICounts(t, e, tid, "", counts("route:home", 1)); code != http.StatusForbidden {
		t.Errorf("no session: %d, want 403", code)
	}
	// nothing refused reached the store: one writer drains the queue in
	// order, so once a trailing good batch is stored, the total is exact.
	if code := postUICounts(t, e, tid, dev, counts("route:lobby", 1)); code != http.StatusAccepted {
		t.Fatalf("trailing batch = %d", code)
	}
	if rows := uiCountsStored(t, e, tid, 4); len(rows) != 3 {
		t.Fatalf("stored keys %+v", rows)
	}
}

func TestUICountsHourlyCap(t *testing.T) {
	e, tid, dev := perfEnv(t, nil)
	for i := 0; i < 5; i++ {
		if code := postUICounts(t, e, tid, dev, counts("composer:send", store.UIFeatureOpensMax)); code != http.StatusAccepted {
			t.Fatalf("post %d under the cap = %d", i, code)
		}
	}
	if code := postUICounts(t, e, tid, dev, counts("composer:send", 1)); code != http.StatusNoContent {
		t.Fatalf("over the hourly cap = %d, want 204", code)
	}
	uiCountsStored(t, e, tid, 5*store.UIFeatureOpensMax)
}

func TestUICountsAdminRead(t *testing.T) {
	e, tid, dev := perfEnv(t, nil)
	other, _ := e.tenant()
	admin := seat(t, e, tid, rbac.Admin)
	adminB := seat(t, e, other, rbac.Admin)
	if code := postUICounts(t, e, tid, dev, counts("route:calendar", 4, "dialog:channel_create", 1)); code != http.StatusAccepted {
		t.Fatalf("post = %d", code)
	}
	uiCountsStored(t, e, tid, 5)

	if code, body := call(t, e, tid, http.MethodGet, "/v1/admin/perf/ui-counts", dev, nil); code != http.StatusForbidden || body["permission"] != rbac.TenantSettings {
		t.Fatalf("CONTROL: developer = %d %v", code, body)
	}
	code, body := call(t, e, tid, http.MethodGet, "/v1/admin/perf/ui-counts?tenant_id="+other, admin, nil)
	rows, _ := body["rows"].([]any)
	if code != http.StatusOK || body["days"] != 14.0 || len(rows) != 2 {
		t.Fatalf("read = %d %v", code, body)
	}
	first := rows[0].(map[string]any)
	if first["key"] != "route:calendar" || first["opens"] != 4.0 || first["days"] != 1.0 {
		t.Fatalf("most opened first: %v", rows)
	}
	// the other workspace's admin sees none of it.
	if code, body := call(t, e, other, http.MethodGet, "/v1/admin/perf/ui-counts?days=90", adminB, nil); code != http.StatusOK || len(body["rows"].([]any)) != 0 {
		t.Fatalf("other workspace = %d %v", code, body)
	}
	for _, q := range []string{"0", "91", "x"} {
		if code, _ := call(t, e, tid, http.MethodGet, "/v1/admin/perf/ui-counts?days="+q, admin, nil); code != http.StatusBadRequest {
			t.Errorf("days=%s: %d, want 400", q, code)
		}
	}
}

// A burst past uiCountsPerMin (20) POSTs a minute per (tenant, member) gets
// 429 rate_limited with Retry-After, before the body is read; another member
// of the same workspace is not slowed. The opens of the accepted POSTs, all
// one key, stay one stored row for the day (the store UPSERTs).
func TestUICountsRateLimit(t *testing.T) {
	e, tid, dev := perfEnv(t, nil)
	other := seat(t, e, tid, rbac.Developer)
	for i := 0; i < 20; i++ {
		if code := postUICounts(t, e, tid, dev, counts("route:home", 1)); code != http.StatusAccepted {
			t.Fatalf("CONTROL: post %d under the rate = %d", i, code)
		}
	}
	for name, body := range map[string]any{"good body": counts("route:home", 1), "refused body": counts("dialog:nope", 1)} {
		raw, _ := json.Marshal(body)
		req, _ := http.NewRequest(http.MethodPost, e.url(tid)+"/v1/perf/ui-counts", bytes.NewReader(raw))
		req.Header.Set("Content-Type", "text/plain;charset=UTF-8")
		req.Header.Set(memberHeader, dev)
		resp, err := e.client.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		var out map[string]any
		json.NewDecoder(resp.Body).Decode(&out) //nolint:errcheck
		resp.Body.Close()
		if resp.StatusCode != http.StatusTooManyRequests || out["error"] != "rate_limited" || resp.Header.Get("Retry-After") == "" {
			t.Errorf("%s past the rate: %d %v Retry-After=%q, want 429 rate_limited", name, resp.StatusCode, out, resp.Header.Get("Retry-After"))
		}
	}
	if code := postUICounts(t, e, tid, other, counts("route:home", 1)); code != http.StatusAccepted {
		t.Fatalf("another member = %d, want 202", code)
	}
	if rows := uiCountsStored(t, e, tid, 21); len(rows) != 1 || rows[0].Days != 1 {
		t.Fatalf("21 posts of one key on one day: rows %+v, want one key on one day", rows)
	}
}

// A demo visitor's POST is refused (403): strangers' clicks are not the
// demo workspace's use.
func TestUICountsDemoVisitorRefused(t *testing.T) {
	e, demo := demoEnv(t)
	visitor := seat(t, e, demo, rbac.DemoUser)
	if code := postUICounts(t, e, demo, visitor, counts("route:home", 1)); code != http.StatusForbidden {
		t.Fatalf("demo visitor = %d, want 403", code)
	}
	dev := seat(t, e, demo, rbac.Developer)
	if code := postUICounts(t, e, demo, dev, counts("route:home", 1)); code != http.StatusAccepted {
		t.Fatalf("CONTROL: a developer of the demo workspace = %d, want 202", code)
	}
	uiCountsStored(t, e, demo, 1)
}
