package hub_test

import (
	"context"
	"crypto/ed25519"
	"encoding/json"
	"errors"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

const fleetLoadPath = "/v1/operator/fleet-load"

// rdb 0118 (owner HUM-10 t1 c13e8023 msg 5fa43972: "configurable from the
// spool-hub instance only"): only the ADMIN of the operator workspace reads
// or changes the fleet load target. Every other role there, the admin of
// another workspace and the anonymous caller get 403, and nothing they sent
// is applied. CONTROL: the operator admin's PATCH lands.
func TestFleetLoadAdminOnly(t *testing.T) {
	e, op, other, who, whoOther := operatorEnv(t, func(op, _ string) string { return op })
	patch := map[string]any{"low": 10, "high": 20}
	type caller struct{ name, tenant, hum string }
	var denied []caller
	for _, r := range rbac.RoleIDs {
		if r != rbac.Admin {
			denied = append(denied, caller{"operator " + r, op, who[r]})
		}
		denied = append(denied, caller{"other-workspace " + r, other, whoOther[r]})
	}
	denied = append(denied, caller{"anonymous", op, ""})
	for _, c := range denied {
		for _, m := range []string{http.MethodGet, http.MethodPatch} {
			code, body := call(t, e, c.tenant, m, fleetLoadPath, c.hum, patch)
			if code != http.StatusForbidden || body["permission"] != "operator.workspaces" {
				t.Errorf("%s: %s = %d %v, want 403 operator.workspaces", c.name, m, code, body)
			}
		}
	}
	admin := who[rbac.Admin]
	code, body := call(t, e, op, http.MethodGet, fleetLoadPath, admin, nil)
	if code != http.StatusOK || body["low"] != 50.0 || body["high"] != 75.0 || body["source"] != "hub" {
		t.Fatalf("CONTROL: a denied PATCH applied, or the default is not 50/75: %d %v", code, body)
	}
	code, body = call(t, e, op, http.MethodPatch, fleetLoadPath, admin,
		map[string]any{"low": 40, "high": 70, "box_order": []string{"box-a", "box-b"}})
	if code != http.StatusOK || body["low"] != 40.0 || body["high"] != 70.0 {
		t.Fatalf("admin PATCH = %d %v", code, body)
	}
	if o, _ := body["box_order"].([]any); len(o) != 2 || o[0] != "box-a" {
		t.Fatalf("box_order = %v", body["box_order"])
	}
	// A bad value is a 400 and leaves the row; null resets one to the default.
	for _, bad := range []map[string]any{{"low": 70}, {"high": 101}, {"box_order": []string{"Box"}}, {"low": "x"}} {
		if code, _ := call(t, e, op, http.MethodPatch, fleetLoadPath, admin, bad); code != http.StatusBadRequest {
			t.Errorf("PATCH %v = %d, want 400", bad, code)
		}
	}
	code, body = call(t, e, op, http.MethodPatch, fleetLoadPath, admin, map[string]any{"low": nil, "box_order": nil})
	if code != http.StatusOK || body["low"] != 50.0 || body["high"] != 70.0 || len(body["box_order"].([]any)) != 0 {
		t.Fatalf("reset = %d %v", code, body)
	}
}

// A box of the instance reads the target in force over its hello (the
// spawn gate's read), whatever its own workspace; a hub that names no
// operator workspace answers the defaults with source "default".
func TestFleetLoadBox(t *testing.T) {
	e, op, other, who, _ := operatorEnv(t, func(op, _ string) string { return op })
	call(t, e, op, http.MethodPatch, fleetLoadPath, who[rbac.Admin], map[string]any{"high": 60, "box_order": []string{"box-a"}})
	b := e.box(other, "box-b", "CLE-08")
	e.pin(other, b)
	ctx := context.Background()
	raw, err := b.c.Lane(ctx, "fleet_load_get", "", nil)
	if err != nil {
		t.Fatal(err)
	}
	var got struct {
		Low      int      `json:"low"`
		High     int      `json:"high"`
		BoxOrder []string `json:"box_order"`
		Source   string   `json:"source"`
	}
	if json.Unmarshal(raw, &got) != nil || got.Low != 50 || got.High != 60 || len(got.BoxOrder) != 1 || got.Source != "hub" {
		t.Fatalf("box read %s", raw)
	}
	if _, err := b.c.Lane(ctx, "fleet_load_set", "", nil); err == nil {
		t.Error("a box wrote through an unknown fleet_load op")
	}

	e2, _, other2, _, _ := operatorEnv(t, func(string, string) string { return "" })
	b2 := e2.box(other2, "box-c", "CLE-09")
	e2.pin(other2, b2)
	raw, err = b2.c.Lane(ctx, "fleet_load_get", "", nil)
	if err != nil || json.Unmarshal(raw, &got) != nil || got.Low != 50 || got.High != 75 || got.Source != "default" {
		t.Fatalf("no operator workspace: %s %v", raw, err)
	}
}

// rdb 0134 (owner HUM-10 t1 29b19f85: "target hw load per box"): the
// operator admin sets a band per box; it is admin-only like the rest, a bad
// entry is a 400 that leaves the row, null resets the map, and a box reads
// the per-box bands next to the fleet band.
func TestFleetLoadBoxBands(t *testing.T) {
	e, op, other, who, whoOther := operatorEnv(t, func(op, _ string) string { return op })
	bands := map[string]any{"box-s": map[string]any{"low": 60, "high": 90}}
	if code, _ := call(t, e, other, http.MethodPatch, fleetLoadPath, whoOther[rbac.Admin], map[string]any{"boxes": bands}); code != http.StatusForbidden {
		t.Fatalf("another workspace's admin set a box band: %d", code)
	}
	admin := who[rbac.Admin]
	code, body := call(t, e, op, http.MethodPatch, fleetLoadPath, admin, map[string]any{"boxes": bands})
	bs, _ := body["boxes"].(map[string]any)["box-s"].(map[string]any)
	if code != http.StatusOK || bs["low"] != 60.0 || bs["high"] != 90.0 || body["low"] != 50.0 {
		t.Fatalf("admin PATCH boxes = %d %v", code, body)
	}
	for _, bad := range []map[string]any{
		{"boxes": map[string]any{"Box-s": map[string]any{"low": 1, "high": 2}}},
		{"boxes": map[string]any{"box-s": map[string]any{"low": 80, "high": 70}}},
		{"boxes": map[string]any{"box-s": map[string]any{"low": 10}}},
		{"boxes": map[string]any{"box-s": map[string]any{"low": 10, "high": 20, "hi": 30}}},
		{"boxes": []string{"box-s"}},
	} {
		if code, _ := call(t, e, op, http.MethodPatch, fleetLoadPath, admin, bad); code != http.StatusBadRequest {
			t.Errorf("PATCH %v = %d, want 400", bad, code)
		}
	}
	b := e.box(other, "box-b", "CLE-08")
	e.pin(other, b)
	raw, err := b.c.Lane(context.Background(), "fleet_load_get", "", nil)
	var got struct {
		Low   int                       `json:"low"`
		Boxes map[string]map[string]int `json:"boxes"`
	}
	if err != nil || json.Unmarshal(raw, &got) != nil || got.Low != 50 || got.Boxes["box-s"]["high"] != 90 {
		t.Fatalf("box read %s %v", raw, err)
	}
	code, body = call(t, e, op, http.MethodPatch, fleetLoadPath, admin, map[string]any{"boxes": nil})
	if code != http.StatusOK || len(body["boxes"].(map[string]any)) != 0 {
		t.Fatalf("reset = %d %v", code, body)
	}
}

// rdb 0149 (owner HUM-10 t1 41fa1f2d: "a setting to disable certain type of
// ai agents"): the operator admin switches agent kinds off; another
// workspace's admin cannot; every kind off, an unknown kind or a duplicate is
// a 400 that leaves the row. A box reads the kinds off, and reports a timed
// pause (fleet_load_pause) that every box then reads; a pause in the past or
// past 8 days, or of an unknown kind, is refused. The admin lifts it with
// null. CONTROL: a kind left on is not in either list.
func TestFleetLoadAgentKinds(t *testing.T) {
	e, op, other, who, whoOther := operatorEnv(t, func(op, _ string) string { return op })
	off := map[string]any{"agent_kinds_off": []string{"grok"}}
	if code, _ := call(t, e, other, http.MethodPatch, fleetLoadPath, whoOther[rbac.Admin], off); code != http.StatusForbidden {
		t.Fatalf("another workspace's admin switched a kind off: %d", code)
	}
	admin := who[rbac.Admin]
	code, body := call(t, e, op, http.MethodPatch, fleetLoadPath, admin, off)
	if ko, _ := body["agent_kinds_off"].([]any); code != http.StatusOK || len(ko) != 1 || ko[0] != "grok" || body["low"] != 50.0 {
		t.Fatalf("admin PATCH agent_kinds_off = %d %v", code, body)
	}
	for _, bad := range []map[string]any{
		{"agent_kinds_off": []string{"claude", "grok", "agy", "qwen", "mistral", "codex"}},
		{"agent_kinds_off": []string{"gpt"}},
		{"agent_kinds_off": []string{"agy", "agy"}},
		{"agent_kinds_off": "grok"},
		{"agent_kinds_paused": map[string]any{"grok": map[string]any{"until": "2099-01-01T00:00:00Z"}}},
		{"agent_kinds_paused": map[string]any{"gpt": nil}},
	} {
		if code, _ := call(t, e, op, http.MethodPatch, fleetLoadPath, admin, bad); code != http.StatusBadRequest {
			t.Errorf("PATCH %v = %d, want 400", bad, code)
		}
	}
	// CONTROL (spec 110): the old four off leaves mistral on, so it is taken.
	four := map[string]any{"agent_kinds_off": []string{"claude", "grok", "agy", "qwen"}}
	if code, body := call(t, e, op, http.MethodPatch, fleetLoadPath, admin, four); code != http.StatusOK {
		t.Fatalf("four off with mistral on = %d %v", code, body)
	}
	if code, body := call(t, e, op, http.MethodPatch, fleetLoadPath, admin, off); code != http.StatusOK {
		t.Fatalf("reset to grok off = %d %v", code, body)
	}
	b := e.box(op, "box-b", "CLE-08")
	e.pin(op, b)
	ctx := context.Background()
	type inForce struct {
		KindsOff []string                  `json:"agent_kinds_off"`
		Paused   map[string]map[string]any `json:"agent_kinds_paused"`
	}
	var got inForce
	raw, err := b.c.Lane(ctx, "fleet_load_get", "", nil)
	if err != nil || json.Unmarshal(raw, &got) != nil || len(got.KindsOff) != 1 || got.KindsOff[0] != "grok" || len(got.Paused) != 0 {
		t.Fatalf("box read %s %v", raw, err)
	}
	until := time.Now().Add(6 * time.Hour).UTC().Truncate(time.Second)
	for _, bad := range []map[string]any{
		{"kind": "agy", "until": time.Now().Add(-time.Minute).UTC().Format(time.RFC3339)},
		{"kind": "agy", "until": time.Now().Add(9 * 24 * time.Hour).UTC().Format(time.RFC3339)},
		{"kind": "gpt", "until": until.Format(time.RFC3339)},
		{"kind": "agy", "until": until.Format(time.RFC3339), "extra": 1},
		{"kind": "agy", "until": until.Format(time.RFC3339), "restarted": 1},
	} {
		row, _ := json.Marshal(bad)
		if _, err := b.c.Lane(ctx, "fleet_load_pause", "", row); err == nil {
			t.Errorf("pause %v was taken", bad)
		}
	}
	row, _ := json.Marshal(map[string]any{"kind": "agy", "until": until.Format(time.RFC3339), "reason": "weekly limit"})
	if raw, err = b.c.Lane(ctx, "fleet_load_pause", "", row); err != nil || json.Unmarshal(raw, &got) != nil {
		t.Fatalf("pause: %s %v", raw, err)
	}
	// The operator workspace's box pause keeps the rdb 0149 view (plan 2.4 N3).
	if p := got.Paused["agy"]; p == nil || p["box"] != "box-b" || p["reason"] != "weekly limit" || p["until"] != until.Format(time.RFC3339) {
		t.Fatalf("pause answer %s", raw)
	}
	if _, ok := got.Paused["claude"]; ok {
		t.Fatalf("CONTROL: claude paused too: %s", raw)
	}
	code, body = call(t, e, op, http.MethodGet, fleetLoadPath, admin, nil)
	if pz, _ := body["agent_kinds_paused"].(map[string]any); code != http.StatusOK || pz["agy"] == nil {
		t.Fatalf("admin read of the pause = %d %v", code, body)
	}
	code, body = call(t, e, op, http.MethodPatch, fleetLoadPath, admin,
		map[string]any{"agent_kinds_paused": map[string]any{"agy": nil}, "agent_kinds_off": nil})
	if pz, _ := body["agent_kinds_paused"].(map[string]any); code != http.StatusOK || len(pz) != 0 || len(body["agent_kinds_off"].([]any)) != 0 {
		t.Fatalf("lift + reset = %d %v", code, body)
	}
	// The admin's lift of the kind lifts it on every box (rdb 0341).
	if bp, _ := body["agent_kind_box_pauses"].(map[string]any); len(bp) != 0 {
		t.Fatalf("the admin's lift left a box pause: %v", body)
	}
}

// boxPauses is a box's read of its workspace's pauses per kind and box.
type boxPauses struct {
	Paused    map[string]map[string]any            `json:"agent_kinds_paused"`
	BoxPauses map[string]map[string]map[string]any `json:"agent_kind_box_pauses"`
}

func laneBoxPauses(t *testing.T, b *box, op string, lane any) boxPauses {
	t.Helper()
	var row json.RawMessage
	if lane != nil {
		row, _ = json.Marshal(lane)
	}
	raw, err := b.c.Lane(context.Background(), op, "", row)
	var got boxPauses
	if err != nil || json.Unmarshal(raw, &got) != nil || got.BoxPauses == nil {
		t.Fatalf("%s %v: %s %v", op, lane, raw, err)
	}
	return got
}

// Spec 192 row L5 (section 6.2 items 3-5, red controls R8 and R10): a pause
// is keyed by (workspace, kind, box). W's switch on box A lifts (W, kind, A)
// only: (W, kind, B) stays (R8), and another workspace's pause on its box A
// stays (R10); neither workspace reads the other's. A lift that reports
// its seat restarts is kept for the AI vendors page, not as a pause.
// CONTROL: before the lift, both of W's boxes read their pause.
func TestFleetLoadBoxPausesPerWorkspaceKindBox(t *testing.T) {
	e, op, other, _, _ := operatorEnv(t, func(op, _ string) string { return op })
	wA, wB := e.box(op, "box-a", "CLE-11"), e.box(op, "box-b", "CLE-12")
	xA := e.box(other, "box-a", "CLE-13")
	e.pin(op, wA)
	e.pin(op, wB)
	e.pin(other, xA)
	until := time.Now().Add(6 * time.Hour).UTC().Truncate(time.Second).Format(time.RFC3339)
	for _, c := range []*box{wA, wB, xA} {
		laneBoxPauses(t, c, "fleet_load_pause", map[string]any{"kind": "claude", "until": until, "reason": "usage limit"})
	}
	got := laneBoxPauses(t, wB, "fleet_load_get", nil)
	if got.BoxPauses["claude"]["box-a"] == nil || got.BoxPauses["claude"]["box-b"] == nil {
		t.Fatalf("CONTROL: W's boxes do not read both pauses: %+v", got.BoxPauses)
	}
	got = laneBoxPauses(t, wA, "fleet_load_unpause", map[string]any{"kind": "claude", "restarted": 3, "skipped": []string{"c-104"}})
	if got.BoxPauses["claude"]["box-a"] != nil {
		t.Fatalf("W's switch on box-a left its own pause: %+v", got.BoxPauses)
	}
	if got.BoxPauses["claude"]["box-b"] == nil || got.Paused["claude"] == nil || got.Paused["claude"]["box"] != "box-b" {
		t.Fatalf("R8: W's switch on box-a lifted box-b's pause: %+v %+v", got.BoxPauses, got.Paused)
	}
	x := laneBoxPauses(t, xA, "fleet_load_get", nil)
	if x.BoxPauses["claude"]["box-a"] == nil || x.BoxPauses["claude"]["box-b"] != nil {
		t.Fatalf("R10: W's switch reached the other workspace's box-a, or it reads W's: %+v", x.BoxPauses)
	}
	fl := e.st.(store.FleetLoadTarget)
	st, err := fl.FleetLoadOf(context.Background(), op)
	if err != nil {
		t.Fatal(err)
	}
	lift := st.BoxPauses["claude"]["box-a"]
	if lift.Restarted == nil || *lift.Restarted != 3 || len(lift.Skipped) != 1 || lift.Skipped[0] != "c-104" || lift.Until.After(time.Now()) {
		t.Fatalf("the lift's restart record = %+v", lift)
	}
	for _, bad := range []map[string]any{
		{"kind": "claude", "until": until},
		{"kind": "claude", "restarted": 1000},
		{"kind": "gpt"},
	} {
		row, _ := json.Marshal(bad)
		if _, err := wA.c.Lane(context.Background(), "fleet_load_unpause", "", row); err == nil {
			t.Errorf("unpause %v was taken", bad)
		}
	}
	got = laneBoxPauses(t, wB, "fleet_load_unpause", map[string]any{"kind": "claude"})
	if len(got.BoxPauses) != 0 || len(got.Paused) != 0 {
		t.Fatalf("W's last box lift left a pause: %+v %+v", got.BoxPauses, got.Paused)
	}
	if x = laneBoxPauses(t, xA, "fleet_load_get", nil); x.BoxPauses["claude"]["box-a"] == nil {
		t.Fatalf("R10: the other workspace's pause went with W's: %+v", x.BoxPauses)
	}
}

// The operator service account (a Bearer id token, operatorAuth) reads and
// sets the instance's kinds off on the operator workspace's row with no
// member session: the path of csi-spl-orc do_spl_hub_agent_kinds. A token
// that is not the operator's, or a bad ordered_by, is refused and leaves the
// row; every kind off is still a 400. CONTROL: the operator admin's own GET
// sees what the service account set.
func TestFleetLoadOperatorSA(t *testing.T) {
	op := newTenantID("op")
	e := rbacEnv(t, func(o *hub.Options) {
		o.OperatorTenant = op
		o.OperatorEmails = []string{operatorSA}
		o.OperatorAudience = "https://api.dev.example"
		o.OperatorVerify = func(_ context.Context, token, _ string) (string, error) {
			switch token {
			case "good":
				return operatorSA, nil
			case "other-sa":
				return "intruder@example-dev.iam.gserviceaccount.com", nil
			}
			return "", errors.New("token rejected")
		}
	})
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := e.st.CreateTenant(context.Background(), store.Tenant{ID: op, RootPubKey: pub}); err != nil {
		t.Fatal(err)
	}
	admin := seat(t, e, op, rbac.Admin)
	off := map[string]any{"agent_kinds_off": []string{"grok"}, "ordered_by": "HUM-10", "ordered_via": "c-496"}
	for _, tok := range []string{"other-sa", "junk"} {
		if code, _ := opCall(t, e, op, http.MethodPatch, fleetLoadPath, tok, off); code != http.StatusForbidden && code != http.StatusUnauthorized {
			t.Errorf("token %s: %d, want 401/403", tok, code)
		}
	}
	for _, bad := range []map[string]any{
		{"agent_kinds_off": []string{"grok"}, "ordered_by": "bob"},
		{"agent_kinds_off": []string{"claude", "grok", "agy", "qwen", "mistral", "codex"}},
	} {
		if code, _ := opCall(t, e, op, http.MethodPatch, fleetLoadPath, "good", bad); code != http.StatusBadRequest {
			t.Errorf("PATCH %v = %d, want 400", bad, code)
		}
	}
	if _, body := call(t, e, op, http.MethodGet, fleetLoadPath, admin, nil); len(body["agent_kinds_off"].([]any)) != 0 {
		t.Fatalf("a refused call changed the row: %v", body)
	}
	code, body := opCall(t, e, op, http.MethodPatch, fleetLoadPath, "good", off)
	if ko, _ := body["agent_kinds_off"].([]any); code != http.StatusOK || len(ko) != 1 || ko[0] != "grok" {
		t.Fatalf("SA PATCH = %d %v", code, body)
	}
	if code, body = opCall(t, e, op, http.MethodGet, fleetLoadPath, "good", nil); code != http.StatusOK || body["source"] != "hub" {
		t.Fatalf("SA GET = %d %v", code, body)
	}
	if _, body = call(t, e, op, http.MethodGet, fleetLoadPath, admin, nil); body["agent_kinds_off"].([]any)[0] != "grok" {
		t.Fatalf("CONTROL: the admin does not see the SA's change: %v", body)
	}
}

// rdb 0152 (owner HUM-10 t1 338e5258 b3573121: "always some 20% extra
// capacity"): the runner CPU cap answers 80 by default, the operator admin
// sets it fleet-wide and per box, a value outside 1..100 is a 400 that
// leaves the row, a box reads both, and null resets it.
func TestFleetLoadRunnerCPU(t *testing.T) {
	e, op, other, who, _ := operatorEnv(t, func(op, _ string) string { return op })
	admin := who[rbac.Admin]
	code, body := call(t, e, op, http.MethodGet, fleetLoadPath, admin, nil)
	if code != http.StatusOK || body["runner_cpu_pct"] != 80.0 {
		t.Fatalf("default = %d %v, want runner_cpu_pct 80", code, body)
	}
	code, body = call(t, e, op, http.MethodPatch, fleetLoadPath, admin, map[string]any{"runner_cpu_pct": 70,
		"boxes": map[string]any{"box-s": map[string]any{"low": 50, "high": 75, "runner_cpu_pct": 60}}})
	if code != http.StatusOK || body["runner_cpu_pct"] != 70.0 || body["low"] != 50.0 {
		t.Fatalf("admin PATCH = %d %v", code, body)
	}
	for _, bad := range []map[string]any{
		{"runner_cpu_pct": 0}, {"runner_cpu_pct": 101}, {"runner_cpu_pct": "80"}, {"runner_cpu_pct": 80.5},
		{"boxes": map[string]any{"box-s": map[string]any{"low": 50, "high": 75, "runner_cpu_pct": 0}}},
		{"boxes": map[string]any{"box-s": map[string]any{"low": 50, "high": 75, "runner_cpu_pct": 101}}},
		{"boxes": map[string]any{"box-s": map[string]any{"low": 50, "runner_cpu_pct": 60}}},
	} {
		if code, _ := call(t, e, op, http.MethodPatch, fleetLoadPath, admin, bad); code != http.StatusBadRequest {
			t.Errorf("PATCH %v = %d, want 400", bad, code)
		}
	}
	b := e.box(other, "box-b", "CLE-08")
	e.pin(other, b)
	raw, err := b.c.Lane(context.Background(), "fleet_load_get", "", nil)
	var got struct {
		RunnerCPUPct int                       `json:"runner_cpu_pct"`
		Boxes        map[string]map[string]int `json:"boxes"`
	}
	if err != nil || json.Unmarshal(raw, &got) != nil || got.RunnerCPUPct != 70 || got.Boxes["box-s"]["runner_cpu_pct"] != 60 {
		t.Fatalf("box read %s %v", raw, err)
	}
	code, body = call(t, e, op, http.MethodPatch, fleetLoadPath, admin, map[string]any{"runner_cpu_pct": nil})
	if code != http.StatusOK || body["runner_cpu_pct"] != 80.0 {
		t.Fatalf("reset = %d %v", code, body)
	}
}

// rdb 0185 (owner HUM-10 t1 f67e3656 d4ba4b17 70480eb3 61cd35bc): the CI
// overflow answers on and runner_cpus 0 by default, the operator admin sets
// both fleet-wide and the count per box, a bad value is a 400 that leaves the
// row, a box reads them, and null resets each.
func TestFleetLoadCIOverflow(t *testing.T) {
	e, op, other, who, _ := operatorEnv(t, func(op, _ string) string { return op })
	admin := who[rbac.Admin]
	code, body := call(t, e, op, http.MethodGet, fleetLoadPath, admin, nil)
	if code != http.StatusOK || body["ci_overflow"] != true || body["runner_cpus"] != 0.0 {
		t.Fatalf("default = %d %v, want ci_overflow true, runner_cpus 0", code, body)
	}
	code, body = call(t, e, op, http.MethodPatch, fleetLoadPath, admin, map[string]any{"ci_overflow": false, "runner_cpus": 8,
		"boxes": map[string]any{"box-s": map[string]any{"low": 50, "high": 75, "runner_cpus": 4}}})
	if code != http.StatusOK || body["ci_overflow"] != false || body["runner_cpus"] != 8.0 || body["runner_cpu_pct"] != 80.0 {
		t.Fatalf("admin PATCH = %d %v", code, body)
	}
	for _, bad := range []map[string]any{
		{"ci_overflow": "no"}, {"ci_overflow": 0}, {"runner_cpus": -1}, {"runner_cpus": 257}, {"runner_cpus": "8"}, {"runner_cpus": 2.5},
		{"boxes": map[string]any{"box-s": map[string]any{"low": 50, "high": 75, "runner_cpus": 257}}},
		{"boxes": map[string]any{"box-s": map[string]any{"low": 50, "high": 75, "runner_cpus": "4"}}},
		{"boxes": map[string]any{"box-s": map[string]any{"low": 50, "high": 75, "ci_overflow": false}}},
	} {
		if code, _ := call(t, e, op, http.MethodPatch, fleetLoadPath, admin, bad); code != http.StatusBadRequest {
			t.Errorf("PATCH %v = %d, want 400", bad, code)
		}
	}
	b := e.box(other, "box-b", "CLE-08")
	e.pin(other, b)
	raw, err := b.c.Lane(context.Background(), "fleet_load_get", "", nil)
	var got struct {
		CIOverflow *bool                     `json:"ci_overflow"`
		RunnerCPUs int                       `json:"runner_cpus"`
		Boxes      map[string]map[string]int `json:"boxes"`
	}
	if err != nil || json.Unmarshal(raw, &got) != nil || got.CIOverflow == nil || *got.CIOverflow || got.RunnerCPUs != 8 ||
		got.Boxes["box-s"]["runner_cpus"] != 4 {
		t.Fatalf("box read %s %v", raw, err)
	}
	code, body = call(t, e, op, http.MethodPatch, fleetLoadPath, admin, map[string]any{"ci_overflow": nil, "runner_cpus": nil})
	if code != http.StatusOK || body["ci_overflow"] != true || body["runner_cpus"] != 0.0 {
		t.Fatalf("reset = %d %v", code, body)
	}
}

// Owner HUM-10, t1 f456ecd5 msg 61cd77e7: a box's band takes an aim,
// low <= aim <= high; it reads back with the band, a box reads it too, and
// an aim outside the band, not an integer or 0 is a 400.
func TestFleetLoadBoxAim(t *testing.T) {
	e, op, other, who, _ := operatorEnv(t, func(op, _ string) string { return op })
	admin := who[rbac.Admin]
	code, body := call(t, e, op, http.MethodPatch, fleetLoadPath, admin, map[string]any{
		"boxes": map[string]any{"box-s": map[string]any{"low": 70, "high": 90, "aim": 80}}})
	if code != http.StatusOK {
		t.Fatalf("admin PATCH = %d %v", code, body)
	}
	for _, aim := range []any{95, 60, 0, "80", 80.5} {
		bad := map[string]any{"boxes": map[string]any{"box-s": map[string]any{"low": 70, "high": 90, "aim": aim}}}
		if code, _ := call(t, e, op, http.MethodPatch, fleetLoadPath, admin, bad); code != http.StatusBadRequest {
			t.Errorf("aim %v on 70..90 = %d, want 400", aim, code)
		}
	}
	b := e.box(other, "box-b", "CLE-08")
	e.pin(other, b)
	raw, err := b.c.Lane(context.Background(), "fleet_load_get", "", nil)
	var got struct {
		Boxes map[string]map[string]int `json:"boxes"`
	}
	if err != nil || json.Unmarshal(raw, &got) != nil || got.Boxes["box-s"]["aim"] != 80 || got.Boxes["box-s"]["high"] != 90 {
		t.Fatalf("box read %s %v", raw, err)
	}
}
