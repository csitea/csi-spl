package hub_test

import (
	"context"
	"crypto/ed25519"
	"encoding/json"
	"net/http"
	"sync/atomic"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// slotEnv is operatorEnv with the hub's clock at *clock (unix seconds).
func slotEnv(t *testing.T, clock *atomic.Int64) (e *env, op, other, admin string) {
	t.Helper()
	op, other = newTenantID("op"), newTenantID("ot")
	e = rbacEnv(t, func(o *hub.Options) {
		o.OperatorTenant = op
		o.Now = func() time.Time { return time.Unix(clock.Load(), 0).UTC() }
	})
	for _, id := range []string{op, other} {
		pub, _, _ := ed25519.GenerateKey(nil)
		if err := e.st.CreateTenant(context.Background(), store.Tenant{ID: id, RootPubKey: pub}); err != nil {
			t.Fatal(err)
		}
	}
	return e, op, other, seat(t, e, op, rbac.Admin)
}

// utcAt is 2026-12-08 at hh:mm UTC, as unix seconds.
func utcAt(hhmm string) int64 {
	tm, _ := time.Parse(time.RFC3339, "2026-12-08T"+hhmm+":00Z")
	return tm.Unix()
}

// rdb 0362 (spec 074 section 14; owner HUM-10, t1 39155c5f msg 400721ab):
// the operator admin sets a day 08:00-20:00 and a night 20:00-08:00 slot.
// The admin door keeps the single band at the top and names the slot in
// force; a box reads the band of the slot in force on the HUB's clock: at
// 09:00 UTC the day slot (no values: the single band), at 21:00 the night
// band and its per-box band. A bad slot list is a 400 that leaves the row;
// null resets the slots and the box reads the single band again at 21:00.
func TestFleetLoadSlotsDayNight(t *testing.T) {
	var clock atomic.Int64
	clock.Store(utcAt("09:00"))
	e, op, other, admin := slotEnv(t, &clock)
	slots := []map[string]any{
		{"name": "day", "from": "08:00", "to": "20:00"},
		{"name": "night", "from": "20:00", "to": "08:00", "low": 80, "high": 95, "runner_cpu_pct": 90, "runner_cpus": 4,
			"boxes": map[string]any{"box-s": map[string]any{"low": 85, "aim": 90, "high": 98}}},
	}
	code, body := call(t, e, op, http.MethodPatch, fleetLoadPath, admin, map[string]any{"low": 60, "high": 70, "slots": slots})
	if code != http.StatusOK || body["low"] != 60.0 || body["slot"] != "day" || len(body["slots"].([]any)) != 2 {
		t.Fatalf("admin PATCH slots = %d %v", code, body)
	}
	b := e.box(other, "box-b", "CLE-08")
	b.c.Now = func() time.Time { return time.Unix(clock.Load(), 0).UTC() } // the hello's clock is the hub's
	e.pin(other, b)
	type inForce struct {
		Low, High, RunnerCPUPct, RunnerCPUs int
		Slot                                string
		Boxes                               map[string]map[string]int
	}
	read := func() inForce {
		t.Helper()
		raw, err := b.c.Lane(context.Background(), "fleet_load_get", "", nil)
		var got struct {
			Low          int                       `json:"low"`
			High         int                       `json:"high"`
			RunnerCPUPct int                       `json:"runner_cpu_pct"`
			RunnerCPUs   int                       `json:"runner_cpus"`
			Slot         string                    `json:"slot"`
			Boxes        map[string]map[string]int `json:"boxes"`
		}
		if err != nil || json.Unmarshal(raw, &got) != nil {
			t.Fatalf("box read %s %v", raw, err)
		}
		return inForce{got.Low, got.High, got.RunnerCPUPct, got.RunnerCPUs, got.Slot, got.Boxes}
	}
	if g := read(); g.Slot != "day" || g.Low != 60 || g.High != 70 || g.RunnerCPUPct != 80 || g.Boxes["box-s"] != nil {
		t.Fatalf("09:00 box read = %+v, want the day slot = the single band 60..70", g)
	}
	clock.Store(utcAt("21:00"))
	if g := read(); g.Slot != "night" || g.Low != 80 || g.High != 95 || g.RunnerCPUPct != 90 || g.RunnerCPUs != 4 || g.Boxes["box-s"]["aim"] != 90 {
		t.Fatalf("21:00 box read = %+v, want the night band 80..95, cpu 90, cpus 4, box-s aim 90", g)
	}
	code, body = call(t, e, op, http.MethodGet, fleetLoadPath, admin, nil)
	if code != http.StatusOK || body["low"] != 60.0 || body["slot"] != "night" {
		t.Fatalf("21:00 admin GET = %d %v, want the single band at the top and slot night", code, body)
	}
	for _, bad := range []any{
		[]map[string]any{{"name": "day", "from": "08:00", "to": "19:00"}, {"name": "night", "from": "20:00", "to": "08:00"}},
		[]map[string]any{{"name": "day", "from": "08:00", "to": "20:00", "lo": 10}, {"name": "night", "from": "20:00", "to": "08:00"}},
		[]map[string]any{{"name": "day", "from": "08:00", "to": "20:00", "low": 90, "high": 80}, {"name": "night", "from": "20:00", "to": "08:00"}},
		[]map[string]any{{"name": "day", "from": 8, "to": "20:00"}, {"name": "night", "from": "20:00", "to": "08:00"}},
		map[string]any{"day": "08:00"},
	} {
		if code, _ := call(t, e, op, http.MethodPatch, fleetLoadPath, admin, map[string]any{"slots": bad}); code != http.StatusBadRequest {
			t.Errorf("PATCH slots %v = %d, want 400", bad, code)
		}
	}
	if g := read(); g.Slot != "night" || g.High != 95 {
		t.Fatalf("a refused PATCH changed the slots: %+v", g)
	}
	if code, body = call(t, e, op, http.MethodPatch, fleetLoadPath, admin, map[string]any{"slots": nil}); code != http.StatusOK || body["slot"] != "" {
		t.Fatalf("reset slots = %d %v", code, body)
	}
	if g := read(); g.Slot != "" || g.Low != 60 || g.High != 70 {
		t.Fatalf("21:00 after the reset = %+v, want the single band 60..70", g)
	}
}
