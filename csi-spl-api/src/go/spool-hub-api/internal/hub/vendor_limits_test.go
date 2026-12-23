package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// vendorSampleJSON is a box_stats_put lane whose snapshot carries vendors.
func vendorSampleJSON(box, vendors string) string {
	return `{"box":"` + box + `","load1":0.5,"load5":0.4,"load15":0.3,"cpus":8,"mem_total_kb":1000,"mem_avail_kb":600,"swap_used_kb":0,"agents_live":1,` +
		`"snapshot":{"cpu_user_pct":8,"cpu_sys_pct":4,"cpu_iowait_pct":0.5,"tasks_threads":900` + vendors + `}}`
}

// TestVendorLimits (SPL-9190, spec 192 row L9): the box's 5-minute
// box_stats_put carries its logins per kind and OS user in the snapshot;
// GET /v1/vendor-limits answers them per box x kind x OS user, soonest
// expiry or reset first, limited at 100 %, a read time clamped to the hub's
// row, a (box, kind) the box reports nothing of from the AI vendors page's
// status answer, a box locked to someone else left out. Only biz owners and
// admins (vendor_logins.manage) read it; GET /v1/tenant/box-stats never
// shows the vendors. A sample without vendors (a Refresh, an older box)
// keeps the last ones. Never a token, a key or an email in a row.
// RED CONTROLS: (1) drop the strip in boxSnapshots: the box-stats read
// shows vendors and the test fails; (2) gate the route on audit.read: the
// product owner reads 200 and the test fails; (3) drop the carry-over in
// appendBoxSample: the second read has no box rows and the test fails.
func TestVendorLimits(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	admin, biz := seat(t, e, tid, rbac.Admin), seat(t, e, tid, rbac.BizOwner)
	po, dev := seat(t, e, tid, rbac.ProductOwner), seat(t, e, tid, rbac.Developer)
	b := e.box(tid, "vl-box")
	e.pin(tid, b)
	lck := e.box(tid, "vl-lck")
	e.pin(tid, lck)
	lockTo(t, e, tid, lck, biz)
	ctx := context.Background()
	now := time.Now().UTC()
	at := func(d time.Duration) string { return now.Add(d).Format(time.RFC3339) }

	vendors := `,"vendors":[` +
		`{"kind":"claude","os_user":"agent-a","expires_at":"` + at(3*time.Hour) + `","weekly_pct":40,"weekly_reset":"` + at(48*time.Hour) + `","read_at":"` + at(time.Hour) + `"},` +
		`{"kind":"grok","os_user":"agent-a","weekly_pct":100,"weekly_reset":"` + at(time.Hour) + `","read_at":"` + at(-time.Minute) + `"},` +
		`{"kind":"claude","os_user":"agent-b","expires_at":"` + at(30*time.Minute) + `"}]`
	if _, err := b.c.Lane(ctx, "box_stats_put", "", json.RawMessage(vendorSampleJSON(b.id, vendors))); err != nil {
		t.Fatalf("put with vendors: %v", err)
	}
	if _, err := lck.c.Lane(ctx, "box_stats_put", "", json.RawMessage(vendorSampleJSON(lck.id, `,"vendors":[{"kind":"claude","os_user":"agent-a"}]`))); err != nil {
		t.Fatalf("put on the locked box: %v", err)
	}
	// the AI vendors page's status answer for a kind the box reports nothing of
	sheet, _ := json.Marshal(map[string]any{"vendor_logins": map[string]any{
		"agy": map[string]any{"signed_in": "yes", "expires_at": at(10 * time.Hour)}}})
	if err := e.st.(store.BoxFacts).PutBoxFacts(ctx, tid, store.BoxFactSheet{Box: b.id, ReportedAt: now, Sheet: sheet}); err != nil {
		t.Fatal(err)
	}

	type row map[string]any
	read := func(as string) []row {
		t.Helper()
		code, body := call(t, e, tid, http.MethodGet, "/v1/vendor-limits", as, nil)
		if code != http.StatusOK {
			t.Fatalf("GET vendor-limits as %s: %d %v", as, code, body)
		}
		raw, _ := json.Marshal(body)
		for _, bad := range []string{"token", "@", "secret", "email", "\"key\""} {
			if strings.Contains(strings.ToLower(string(raw)), bad) {
				t.Errorf("the answer holds %q: %s", bad, raw)
			}
		}
		var out struct {
			Now  string `json:"now"`
			Rows []row  `json:"rows"`
		}
		if err := json.Unmarshal(raw, &out); err != nil || out.Now == "" {
			t.Fatalf("answer %s: %v", raw, err)
		}
		return out.Rows
	}
	allowed := map[string]bool{"box": true, "kind": true, "os_user": true, "expires_at": true, "weekly_pct": true, "weekly_reset": true,
		"limited": true, "read_at": true, "reported_at": true, "source": true}
	rows := read(admin)
	var order []string
	for _, r := range rows {
		for k := range r {
			if !allowed[k] {
				t.Errorf("row field %q is not one of the label-only fields: %v", k, r)
			}
		}
		order = append(order, r["box"].(string)+"/"+r["kind"].(string)+"/"+r["os_user"].(string)+"/"+r["source"].(string))
	}
	want := []string{"vl-box/claude/agent-b/box", "vl-box/grok/agent-a/box", "vl-box/claude/agent-a/box", "vl-box/agy//status"}
	if strings.Join(order, " ") != strings.Join(want, " ") {
		t.Fatalf("rows %v, want %v (soonest expiry or reset first, the locked box left out)", order, want)
	}
	if rows[1]["limited"] != true || rows[2]["limited"] != false || rows[2]["weekly_pct"] != float64(40) {
		t.Errorf("limited: grok at 100%% %v, claude at 40%% %v", rows[1], rows[2])
	}
	if rows[2]["read_at"] != rows[2]["reported_at"] {
		t.Errorf("a read time ahead of the hub's row is clamped to it: %v", rows[2])
	}
	if rows[3]["read_at"] != nil || rows[3]["expires_at"] != at(10*time.Hour) {
		t.Errorf("status row: %v, want its expiry and no read time", rows[3])
	}
	if got := read(biz); len(got) != 5 {
		t.Errorf("the lock owner (biz_owner) reads %d rows, want 5 (the locked box too)", len(got))
	}

	// GET /v1/tenant/box-stats never carries the vendors.
	code, body := call(t, e, tid, http.MethodGet, "/v1/tenant/box-stats?since=1h", admin, nil)
	if s := snapshotOf(body, b.id); code != http.StatusOK || s == nil || s["vendors"] != nil {
		t.Errorf("box-stats snapshot %v (%d), want it without vendors", s, code)
	}

	// A sample without vendors keeps the last ones.
	if _, err := b.c.Lane(ctx, "box_stats_put", "", json.RawMessage(vendorSampleJSON(b.id, ""))); err != nil {
		t.Fatal(err)
	}
	if got := read(admin); len(got) != 4 || got[0]["source"] != "box" {
		t.Errorf("after a sample without vendors: %v, want the 3 box rows kept", got)
	}

	// CONTROL: the role gate, as the AI vendors section.
	for _, as := range []string{po, dev} {
		if code, body := call(t, e, tid, http.MethodGet, "/v1/vendor-limits", as, nil); code != http.StatusForbidden || body["permission"] != rbac.VendorLoginsManage {
			t.Errorf("CONTROL: %s read: %d %v, want 403 vendor_logins.manage", as, code, body)
		}
	}
	// CONTROL: what the store refuses.
	for _, bad := range []string{`,"vendors":[{"kind":"claude","weekly_pct":101}]`, `,"vendors":[{"kind":"claude","os_user":"Bad User"}]`,
		`,"vendors":[{"kind":"claude"},{"kind":"claude"}]`, `,"vendors":[{"kind":"claude","token":"x"}]`} {
		if _, err := b.c.Lane(ctx, "box_stats_put", "", json.RawMessage(vendorSampleJSON(b.id, bad))); err == nil {
			t.Errorf("put %s accepted", bad)
		}
	}
}
