package hub_test

import (
	"context"
	"crypto/ed25519"
	"encoding/json"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// rdb 0117: a box appends its load + memory sample over its hello (the
// writing box and the time are the hub's, never the frame's), reads the
// history back with per-hour avg / peak, and an operator reads the same over
// HTTP; a member without audit.read does not.
func TestBoxStats(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	admin := seat(t, e, tid, rbac.Admin)
	b := e.box(tid, "box-b", "CLE-08")
	e.pin(tid, b)
	ctx := context.Background()

	for _, s := range []string{
		`{"box":"sat","load1":2.5,"load5":2,"load15":1.5,"cpus":8,"mem_total_kb":1000,"mem_avail_kb":600,"swap_used_kb":0,"agents_live":3,"disks":[{"mount":"/","total_kb":100,"avail_kb":40}]}`,
		`{"box":"sat","load1":4.5,"load5":3,"load15":2,"cpus":8,"mem_total_kb":1000,"mem_avail_kb":200,"swap_used_kb":0,"agents_live":5,"writer_box":"forged"}`,
	} {
		raw, err := b.c.Lane(ctx, "box_stats_put", "", json.RawMessage(s))
		if err != nil {
			t.Fatalf("put %s: %v", s, err)
		}
		var got map[string]any
		if json.Unmarshal(raw, &got) != nil || got["ok"] != true || got["writer_box"] != "box-b" {
			t.Fatalf("put answer %s", raw)
		}
	}
	// CONTROL: what the table would refuse, and an unknown field or op.
	for _, bad := range []string{`{"box":"Sat","cpus":8}`, `{"box":"sat","cpus":0}`, `{"box":"sat","cpus":8,"load1":-1}`,
		`{"box":"sat","cpus":8,"extra":1}`, `"not an object"`, `{"box":"sat","cpus":8,"disks":[{"mount":"rel","total_kb":1,"avail_kb":1}]}`} {
		if _, err := b.c.Lane(ctx, "box_stats_put", "", json.RawMessage(bad)); err == nil {
			t.Errorf("put %s accepted", bad)
		}
	}
	if _, err := b.c.Lane(ctx, "box_stats_drop", "", nil); err == nil {
		t.Error("unknown box_stats op accepted")
	}
	if _, err := b.c.Lane(ctx, "box_stats_list", "", json.RawMessage(`{"since":"yesterday"}`)); err == nil {
		t.Error("since=yesterday accepted")
	}

	type answer struct {
		Rows []struct {
			Box       string  `json:"box"`
			WriterBox string  `json:"writer_box"`
			Load1     float64 `json:"load1"`
			Disks     []struct {
				Mount   string `json:"mount"`
				AvailKB int64  `json:"avail_kb"`
			} `json:"disks"`
		} `json:"rows"`
		Hours []struct {
			Box       string  `json:"box"`
			N         int     `json:"n"`
			Load1Avg  float64 `json:"load1_avg"`
			Load1Peak float64 `json:"load1_peak"`
			MemPeak   int64   `json:"mem_used_peak_kb"`
			Disks     []struct {
				Mount      string `json:"mount"`
				AvailMinKB int64  `json:"avail_min_kb"`
			} `json:"disks"`
		} `json:"hours"`
	}
	raw, err := b.c.Lane(ctx, "box_stats_list", "", json.RawMessage(`{"box":"sat","since":"20h"}`))
	if err != nil {
		t.Fatal(err)
	}
	var a answer
	if err := json.Unmarshal(raw, &a); err != nil || len(a.Rows) != 2 || a.Rows[1].WriterBox != "box-b" || len(a.Hours) < 1 {
		t.Fatalf("box list %s: %v", raw, err)
	}
	n, peak := 0, 0.0
	for _, h := range a.Hours {
		n += h.N
		peak = max(peak, h.Load1Peak)
	}
	if a.Rows[0].Disks[0].Mount != "/" || a.Rows[0].Disks[0].AvailKB != 40 || a.Rows[1].Disks == nil {
		t.Fatalf("rows disks (a sample without disks reads []): %s", raw)
	}
	if d := a.Hours[len(a.Hours)-1].Disks; len(a.Hours) == 1 && (len(d) != 1 || d[0].AvailMinKB != 40) {
		t.Fatalf("hour disks %s", raw)
	}
	if n != 2 || peak != 4.5 {
		t.Fatalf("hours %+v", a.Hours)
	}

	code, body := call(t, e, tid, http.MethodGet, "/v1/tenant/box-stats?box=sat&since=7d", admin, nil)
	if rows, _ := body["rows"].([]any); code != 200 || len(rows) != 2 {
		t.Fatalf("http read: %d %v", code, body)
	}
	if code, _ := call(t, e, tid, http.MethodGet, "/v1/tenant/box-stats?box=Sat", admin, nil); code != http.StatusBadRequest {
		t.Errorf("box=Sat: %d", code)
	}
	// CONTROL: a developer holds no audit.read.
	dev := seat(t, e, tid, rbac.Developer)
	if code, body := call(t, e, tid, http.MethodGet, "/v1/tenant/box-stats", dev, nil); code != http.StatusForbidden || body["permission"] != rbac.AuditRead {
		t.Fatalf("CONTROL: developer read: %d %v", code, body)
	}
}

// boxSnapJSON is a sample lane carrying a snapshot whose du was taken at
// topAt: one top directory, /var/log on /.
func boxSnapJSON(box string, topAt time.Time) string {
	return `{"box":"` + box + `","load1":0.5,"load5":0.4,"load15":0.3,"cpus":8,"mem_total_kb":1000,"mem_avail_kb":600,"swap_used_kb":0,"agents_live":1,` +
		`"cpu_pct":12.5,"snapshot":{"cpu_cores_pct":[10,15],"cpu_user_pct":8,"cpu_sys_pct":4,"cpu_iowait_pct":0.5,"tasks_threads":900,` +
		`"top_dirs":[{"path":"/var/log","mount":"/","size_kb":2048}],"top_dirs_at":"` + topAt.UTC().Format(time.RFC3339) + `"}}`
}

// snapshotOf is box's entry of a GET /v1/tenant/box-stats answer, nil = none.
func snapshotOf(body map[string]any, box string) map[string]any {
	snaps, _ := body["snapshots"].(map[string]any)
	m, _ := snaps[box].(map[string]any)
	return m
}

// TestBoxStatsSnapshot (spec 071 8.8.1 "hub snapshot + privacy gate", row
// T13): a box_stats_put with a snapshot stores the scalars and upserts the
// box's snapshot in one write, its at the row's and a future top_dirs_at
// clamped to it; under a workspace other than the operator's a shared
// box's top_dirs are stripped before they are stored (details_redacted),
// under the operator workspace they are kept. GET /v1/tenant/box-stats
// answers snapshots: a box locked to someone else is left out; top_dirs are
// read by the operator workspace's admin, by a tenant.settings holder on a
// dedicated box or on a box locked to them, and by no one else
// (details_redacted, top_dirs_at gone).
// RED CONTROLS: (1) bypass the write-time strip (appendBoxSample) or the
// read-time gate (boxDetailGate.shows always true): the customer-admin
// cases see top_dirs on a shared box and fail; (2) drop the clamp: the
// stored top_dirs_at is after at and the test fails.
func TestBoxStatsSnapshot(t *testing.T) {
	op, cust, other := newTenantID("op"), newTenantID("cu"), newTenantID("ot")
	e := rbacEnv(t, func(o *hub.Options) { o.OperatorTenant = op })
	ctx := context.Background()
	for _, id := range []string{op, cust, other} {
		pub, _, _ := ed25519.GenerateKey(nil)
		if err := e.st.CreateTenant(ctx, store.Tenant{ID: id, RootPubKey: pub}); err != nil {
			t.Fatal(err)
		}
	}
	pinned := func(tid, id string) *box {
		b := e.box(tid, id)
		e.pin(tid, b)
		return b
	}
	ded, sh, opb := pinned(cust, "t13-ded"), pinned(cust, "t13-sh"), pinned(op, "t13-op")
	pinned(other, "t13-sh")
	pinned(cust, "t13-op")
	lck, mine := pinned(cust, "t13-lck"), pinned(cust, "t13-mine")
	pinned(other, "t13-lck")
	pinned(other, "t13-mine")
	admin, owner, po := seat(t, e, cust, rbac.Admin), seat(t, e, cust, rbac.Admin), seat(t, e, cust, rbac.ProductOwner)
	opAdmin, opBiz := seat(t, e, op, rbac.Admin), seat(t, e, op, rbac.BizOwner)
	lockTo(t, e, cust, lck, owner)
	lockTo(t, e, cust, mine, admin)

	future := time.Now().Add(time.Hour)
	for _, b := range []*box{ded, sh, opb} {
		if _, err := b.c.Lane(ctx, "box_stats_put", "", json.RawMessage(boxSnapJSON(b.id, future))); err != nil {
			t.Fatalf("put %s with a snapshot: %v", b.id, err)
		}
	}
	// A shared box locked to its reader: written past the strip (the store
	// side), so only the read gate decides what the lock owner sees.
	snapRow := func(id string) {
		at := time.Now().UTC()
		top := at.Add(-time.Minute)
		err := e.st.(store.BoxSnapshots).AppendBoxStatSnapshot(ctx, cust, store.BoxStat{Box: id, WriterBox: id, At: at, CPUs: 4, MemTotalKB: 1, Disks: []store.BoxDisk{}},
			&store.BoxSnapshot{TopDirs: []store.BoxDir{{Path: "/srv/data", Mount: "/", SizeKB: 9}}, TopDirsAt: &top})
		if err != nil {
			t.Fatal(err)
		}
	}
	snapRow("t13-lck")
	snapRow("t13-mine")
	snapRow("t13-raw") // a shared box's row stored with its paths (before the strip): the read gate holds
	pinned(cust, "t13-raw")
	pinned(other, "t13-raw")

	stored, err := e.st.(store.BoxSnapshots).ListBoxSnapshots(ctx, cust, "")
	if err != nil {
		t.Fatal(err)
	}
	rows, _ := e.st.(store.BoxStats).ListBoxStats(ctx, cust, "t13-ded", time.Now().Add(-time.Hour))
	if d := stored["t13-ded"]; len(rows) != 1 || rows[0].CPUPct == nil || !d.At.Equal(rows[0].At) || len(d.TopDirs) != 1 || d.TopDirsAt == nil || d.TopDirsAt.After(d.At) {
		t.Fatalf("t13-ded: rows %+v snapshot %+v, want one row with cpu_pct and its snapshot under the same at, top_dirs_at clamped to it", rows, d)
	}
	if d := stored["t13-sh"]; len(d.TopDirs) != 0 || !d.DetailsRedacted {
		t.Errorf("t13-sh (shared, customer workspace): stored %+v, want top_dirs stripped and details_redacted", d)
	}
	if opSnaps, _ := e.st.(store.BoxSnapshots).ListBoxSnapshots(ctx, op, "t13-op"); len(opSnaps["t13-op"].TopDirs) != 1 || opSnaps["t13-op"].DetailsRedacted {
		t.Errorf("t13-op (shared, operator workspace): stored %+v, want top_dirs kept", opSnaps)
	}

	get := func(tid, hum string) map[string]any {
		t.Helper()
		code, body := call(t, e, tid, http.MethodGet, "/v1/tenant/box-stats?since=1h", hum, nil)
		if code != http.StatusOK {
			t.Fatalf("GET box-stats as %s: %d %v", hum, code, body)
		}
		return body
	}
	sees := func(body map[string]any, id string) bool {
		s := snapshotOf(body, id)
		dirs, _ := s["top_dirs"].([]any)
		return len(dirs) > 0 && s["top_dirs_at"] != nil && s["details_redacted"] == nil
	}
	redacted := func(body map[string]any, id string) bool {
		s := snapshotOf(body, id)
		return s != nil && s["top_dirs"] == nil && s["top_dirs_at"] == nil && s["details_redacted"] == true
	}
	a := get(cust, admin)
	if !sees(a, "t13-ded") || !redacted(a, "t13-sh") || !redacted(a, "t13-raw") || !sees(a, "t13-mine") || snapshotOf(a, "t13-lck") != nil {
		t.Errorf("customer admin: snapshots %v, want t13-ded and t13-mine (dedicated / locked to them) with top_dirs, t13-sh and t13-raw (shared) redacted, t13-lck (locked to another) left out", a["snapshots"])
	}
	if o := get(cust, owner); !sees(o, "t13-lck") {
		t.Errorf("t13-lck's lock owner: snapshots %v, want t13-lck with top_dirs", o["snapshots"])
	}
	if p := get(cust, po); !redacted(p, "t13-ded") {
		t.Errorf("product_owner (audit.read, no tenant.settings): snapshots %v, want t13-ded redacted", p["snapshots"])
	}
	if o := get(op, opAdmin); !sees(o, "t13-op") {
		t.Errorf("operator admin: snapshots %v, want t13-op with top_dirs", o["snapshots"])
	}
	if o := get(op, opBiz); !redacted(o, "t13-op") {
		t.Errorf("operator workspace biz_owner: snapshots %v, want t13-op redacted", o["snapshots"])
	}
	// CONTROL: an unknown key in the snapshot, and one the table refuses.
	for _, bad := range []string{`{"box":"t13-ded","cpus":8,"snapshot":{"extra":1}}`,
		`{"box":"t13-ded","cpus":8,"snapshot":{"top_dirs":[{"path":"/a/../b","mount":"/","size_kb":1}]}}`} {
		if _, err := ded.c.Lane(ctx, "box_stats_put", "", json.RawMessage(bad)); err == nil {
			t.Errorf("put %s accepted", bad)
		}
	}
}
