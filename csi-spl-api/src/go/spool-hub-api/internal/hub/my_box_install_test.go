package hub_test

import (
	"context"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-7851: a member connects her own computer with her own session
// (my_box_install.go). Every case states its n and carries its control.

const myBoxPath = "/v1/me/box-install"

// myMint mints as hum on /v1/me/box-install and answers the code and body.
func myMint(t *testing.T, e *env, tid, hum string, body map[string]any) (int, map[string]any) {
	t.Helper()
	if body == nil {
		body = map[string]any{}
	}
	return call(t, e, tid, http.MethodPost, myBoxPath, hum, body)
}

// A developer (no agents.join) mints, the box redeems it, her list shows it
// used by that box and never a token; the hub log carries no token. n = 1
// flow. CONTROL: the same member on the admin route is 403 agents.join, so
// it is this route that lets her; the log captured the mint.
func TestMyBoxInstallMemberMintsOwnBox(t *testing.T) {
	logs := &lockedBuf{}
	e := joinEnv(t, func(o *hub.Options) { o.Log = zerolog.New(logs) })
	tid, _ := joinTenant(t, e)
	dev := seat(t, e, tid, rbac.Developer)
	if code, out := call(t, e, tid, http.MethodPost, joinPath, dev, map[string]any{}); code != http.StatusForbidden || out["permission"] != rbac.AgentsJoin {
		t.Fatalf("CONTROL: a developer on the admin route: %d %v", code, out)
	}
	code, out := myMint(t, e, tid, dev, map[string]any{"label": "laptop"})
	tok, _ := out["token"].(string)
	box, _ := out["box_id"].(string)
	if code != http.StatusCreated || !strings.HasPrefix(tok, "spj1."+tid+".") || !strings.HasPrefix(box, strings.ToLower(dev)+"-laptop-") ||
		len(box) > 32 || out["hub"] != "http://"+tid+domain {
		t.Fatalf("mint: %d %v", code, out)
	}
	if code, eb := redeem(t, e, nil, tok, box, newKey(t), time.Now()); code != http.StatusOK {
		t.Fatalf("redeem: %d %+v", code, eb)
	}
	code, list := call(t, e, tid, http.MethodGet, myBoxPath, dev, nil)
	toks, _ := list["tokens"].([]any)
	if code != http.StatusOK || len(toks) != 1 || list["enabled"] != true {
		t.Fatalf("list: %d %v", code, list)
	}
	m := toks[0].(map[string]any)
	if _, leaked := m["token"]; leaked || m["state"] != "used" || m["consumed_box"] != box || m["for_human"] != dev {
		t.Fatalf("list row %v", m)
	}
	logs.mu.Lock()
	l := logs.b.String()
	logs.mu.Unlock()
	if !strings.Contains(l, "member box install") {
		t.Fatalf("CONTROL: the log did not capture the mint:\n%s", l)
	}
	if strings.Count(l, "spj1.") != 0 {
		t.Fatal("the hub log carries a join token")
	}
}

// The gates, n = 1 each: the switch off is 403 box_join_disabled (CONTROL:
// on, 201); demo_user and channel_guest are refused (403: topics.read stops
// them before self.keys; CONTROL: a tester, 201); no session 401/403; a bad label 400 (CONTROL: no
// label = pc); the label "pc" default.
func TestMyBoxInstallGates(t *testing.T) {
	e := joinEnv(t)
	tid, _ := joinTenant(t, e)
	tester := seat(t, e, tid, rbac.Tester)
	setBoxJoin(t, e, tid, false)
	if code, out := myMint(t, e, tid, tester, nil); code != http.StatusForbidden || out["error"] != "box_join_disabled" {
		t.Fatalf("switch off: %d %v", code, out)
	}
	setBoxJoin(t, e, tid, true)
	code, out := myMint(t, e, tid, tester, nil)
	if box, _ := out["box_id"].(string); code != http.StatusCreated || !strings.HasPrefix(box, strings.ToLower(tester)+"-pc-") {
		t.Fatalf("CONTROL switch on, no label: %d %v", code, out)
	}
	for _, role := range []string{rbac.DemoUser, rbac.ChannelGuest} {
		h := seat(t, e, tid, role)
		// both are stopped at the topics.read gate before this route's self.keys; both 403
		if code, out := myMint(t, e, tid, h, nil); code != http.StatusForbidden || (out["permission"] != rbac.SelfKeys && out["permission"] != rbac.TopicsRead) {
			t.Fatalf("%s: %d %v", role, code, out)
		}
	}
	if code, _ := myMint(t, e, tid, "", nil); code != http.StatusUnauthorized && code != http.StatusForbidden {
		t.Fatalf("no session: %d", code)
	}
	for _, bad := range []string{"My Laptop", "a-very-long-label-x", "x--y", "-x"} {
		if code, out := myMint(t, e, tid, tester, map[string]any{"label": bad}); code != http.StatusBadRequest {
			t.Fatalf("label %q: %d %v", bad, code, out)
		}
	}
	if code, out := myMint(t, e, tid, tester, map[string]any{"label": "x", "box_id": "box-any"}); code != http.StatusBadRequest {
		t.Fatalf("a box_id field is refused (she never names a box): %d %v", code, out)
	}
}

// Her own boxes only, n = 1 each: A revokes her seated box (200, a second
// revoke is the no-op 200); A on B's box and on an admin's box is 403
// not_your_box; a never-seated id under her prefix is 404. A's list never
// shows B's token. CONTROL: B revokes B's box, 200.
func TestMyBoxInstallRevokeOwnOnly(t *testing.T) {
	e := joinEnv(t)
	tid, _ := joinTenant(t, e)
	a, b := seat(t, e, tid, rbac.Developer), seat(t, e, tid, rbac.Developer)
	seatOwn := func(hum string) string {
		_, out := myMint(t, e, tid, hum, nil)
		box := out["box_id"].(string)
		if code, eb := redeem(t, e, nil, out["token"].(string), box, newKey(t), time.Now()); code != http.StatusOK {
			t.Fatalf("redeem %s: %d %+v", hum, code, eb)
		}
		return box
	}
	boxA, boxB := seatOwn(a), seatOwn(b)
	for _, other := range []string{boxB, "box-admin"} {
		if code, out := call(t, e, tid, http.MethodDelete, myBoxPath+"/"+other, a, nil); code != http.StatusForbidden || out["error"] != "not_your_box" {
			t.Fatalf("A on %s: %d %v", other, code, out)
		}
	}
	if code, out := call(t, e, tid, http.MethodDelete, myBoxPath+"/"+strings.ToLower(a)+"-pc-0000", a, nil); code != http.StatusNotFound {
		t.Fatalf("never seated: %d %v", code, out)
	}
	for i := 0; i < 2; i++ {
		if code, out := call(t, e, tid, http.MethodDelete, myBoxPath+"/"+boxA, a, nil); code != http.StatusOK || out["revoked"] != "true" {
			t.Fatalf("A revokes own (try %d): %d %v", i, code, out)
		}
	}
	if code, out := call(t, e, tid, http.MethodDelete, myBoxPath+"/"+boxB, b, nil); code != http.StatusOK {
		t.Fatalf("CONTROL B revokes own: %d %v", code, out)
	}
	_, list := call(t, e, tid, http.MethodGet, myBoxPath, a, nil)
	for _, x := range list["tokens"].([]any) {
		if x.(map[string]any)["for_human"] != a {
			t.Fatalf("A's list shows %v", x)
		}
	}
}

// The per-human window: 30 mints an hour, the 31st is 429 with Retry-After.
// n = 31. CONTROL: another member mints at once (the window is per human).
func TestMyBoxInstallRateLimited(t *testing.T) {
	e := joinEnv(t)
	tid, _ := joinTenant(t, e)
	a, b := seat(t, e, tid, rbac.Developer), seat(t, e, tid, rbac.Developer)
	for i := 0; i < 30; i++ {
		if code, out := myMint(t, e, tid, a, nil); code != http.StatusCreated {
			t.Fatalf("mint %d: %d %v", i, code, out)
		}
	}
	if code, out := myMint(t, e, tid, a, nil); code != http.StatusTooManyRequests {
		t.Fatalf("31st: %d %v", code, out)
	}
	if code, out := myMint(t, e, tid, b, nil); code != http.StatusCreated {
		t.Fatalf("CONTROL another member: %d %v", code, out)
	}
}

// An act-as clone never mints or revokes a box for its target: 403
// person_only on both writes. n = 2 writes.
// CONTROL: the target herself mints, the box seats, she revokes it (201, 200).
func TestMyBoxInstallActAsClone(t *testing.T) {
	e := joinEnv(t)
	cs, ok := e.st.(dmCloneStore)
	if !ok {
		t.Skip("act-as clone store needs Postgres (SPOOL_TEST_PG_DSN)")
	}
	tid, _ := joinTenant(t, e)
	target := seat(t, e, tid, rbac.Admin)
	now := time.Now().UTC().Truncate(time.Microsecond)
	cl, err := cs.StartClone(context.Background(), store.CloneStart{TenantID: tid, TargetHum: target, AdminName: "Admin",
		CreatedBy: target, ExpiresAt: now.Add(time.Hour)}, now)
	if err != nil {
		t.Fatal(err)
	}
	if code, out := myMint(t, e, tid, cl.CloneHum, nil); code != http.StatusForbidden || out["error"] != "person_only" {
		t.Errorf("clone mint = %d %v, want 403 person_only", code, out)
	}
	code, out := myMint(t, e, tid, target, map[string]any{"label": "laptop"})
	box, _ := out["box_id"].(string)
	tok, _ := out["token"].(string)
	if code != http.StatusCreated || box == "" {
		t.Fatalf("CONTROL target mint: %d %v", code, out)
	}
	if code, eb := redeem(t, e, nil, tok, box, newKey(t), time.Now()); code != http.StatusOK {
		t.Fatalf("redeem: %d %+v", code, eb)
	}
	if code, out := call(t, e, tid, http.MethodDelete, myBoxPath+"/"+box, cl.CloneHum, nil); code != http.StatusForbidden || out["error"] != "person_only" {
		t.Errorf("clone revoke = %d %v, want 403 person_only", code, out)
	}
	if code, out := call(t, e, tid, http.MethodDelete, myBoxPath+"/"+box, target, nil); code != http.StatusOK {
		t.Fatalf("CONTROL target revoke: %d %v", code, out)
	}
}
