package hub_test

import (
	"context"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The architect and visitor roles (specs/025 section 14, SPL-9220), on the
// memory store and, with SPOOL_TEST_PG_DSN set, on Postgres.

// visitorOwn is every mutating route a visitor's session gets past, beyond
// the reads and read marks of demoAllowed: its own sign-in addresses, its own
// keys and event log (per human, not per workspace: selfKeys), a telemetry
// count, and the marketing routes, which answer 404 while marketing is off
// and ask tenant.settings when it is on (marketing_drafts_test.go).
func visitorOwn(route string) bool {
	switch _, path, _ := strings.Cut(route, " "); {
	case path == "/v1/members/{human_id}/emails", path == "/v1/perf/ui-counts",
		strings.HasPrefix(path, "/api/v1/auth/"), strings.HasPrefix(path, "/v1/marketing/"):
		return true
	}
	return false
}

// visitorReads is the subset of demoAllowed a visitor keeps: per-user read
// state, reads sent as POST, and the anonymous perf ingest. The rest of that
// list (own messages, reactions, own topics) asks notes.send.
var visitorReads = map[string]bool{
	"PUT /v1/me/channel-order": true, "PUT /v1/me/reads": true, "POST /v1/issues/{ref}/opened": true,
	"POST /v1/view/ids": true, "POST /v1/view/previews": true, "POST /v1/perf/samples": true,
	"POST /v1/workspace/doctree/{doc}/media/{name}/url": true,
}

// Every other mutating route refuses a visitor, 401 or 403, before it looks
// anything up. CONTROL: a tester passes the gates that name no permission.
func TestVisitorRouteWalk(t *testing.T) {
	e, tid := demoEnv(t, func(o *hub.Options) { o.EmbedEnabled, o.DemoWorkspace = true, "" })
	visitor, tester := seat(t, e, tid, rbac.Visitor), seat(t, e, tid, rbac.Tester)
	fill := strings.NewReplacer("{msg_id}", "7a1c0d2e-3f4b-4c5d-8e6f-7a8b9c0d1e01", "{channel}", "general",
		"{human_id}", "HUM-1", "{box}", "box-1", "{id}", "x1", "{ref}", "ISS-1", "{file_id}",
		strings.Repeat("a", 64), "{box_id}", "box-1", "{path...}", "guide.md")
	try := func(route, as string) (int, map[string]any) {
		method, path, _ := strings.Cut(route, " ")
		return call(t, e, tid, method, fill.Replace(path), as, map[string]any{})
	}
	walked := 0
	for _, route := range mutatingRoutes(t) {
		if visitorReads[route] || visitorOwn(route) || demoOutOfReach[route] || strings.Contains(route, " /v1/operator/") {
			continue
		}
		if code, body := try(route, visitor); code != http.StatusForbidden && code != http.StatusUnauthorized {
			t.Errorf("%s: a visitor got %d %v, want 403", route, code, body)
		}
		walked++
	}
	if walked < 60 {
		t.Fatalf("walked only %d routes", walked)
	}
	for _, route := range []string{"POST /v1/tasks", "POST /v1/views", "POST /v1/boxes/{box}/lock"} {
		if code, body := try(route, tester); code == http.StatusForbidden {
			t.Errorf("CONTROL: %s: a tester got 403 %v", route, body)
		}
	}
}

// A visitor reads and cannot post, and an admin's workspace grant of
// notes.send opens exactly that. CONTROL: a tester posts.
func TestVisitorReadsOnly(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	visitor, tester := seat(t, e, tid, rbac.Visitor), seat(t, e, tid, rbac.Tester)
	for _, path := range []string{"/v1/view/me", "/v1/view/topics", "/v1/view/channels", "/v1/view/roster"} {
		if code, body := call(t, e, tid, http.MethodGet, path, visitor, nil); code != http.StatusOK {
			t.Errorf("visitor GET %s: %d %v", path, code, body)
		}
	}
	if code, _ := call(t, e, tid, http.MethodGet, "/v1/members", visitor, nil); code != http.StatusForbidden {
		t.Errorf("visitor GET /v1/members: %d, want 403", code)
	}
	vw, tw := dialMember(t, e, tid, "Vis", visitor), dialMember(t, e, tid, "Tess", tester)
	if f := sendFrame(t, vw, "7a1c0d2e-3f4b-4c5d-8e6f-7a8b9c0d2e01", "note", "hello", ""); f["error"] != "forbidden" {
		t.Fatalf("visitor note: %v, want forbidden", f)
	}
	if f := sendFrame(t, tw, "7a1c0d2e-3f4b-4c5d-8e6f-7a8b9c0d2e02", "note", "hello", ""); f["type"] != "ack" {
		t.Fatalf("CONTROL: tester note: %v", f)
	}
	if code := putFile(t, e, tid, uploadToken(t, e, tid, visitor)); code != http.StatusForbidden {
		t.Errorf("visitor upload: %d, want 403", code)
	}
}

// With notes.send granted to the visitor role in one workspace (spec 152
// rows, what spec 214's community needs), its post passes the hub and rdb
// 0424's policy; an agent stays out of reach.
func TestVisitorGrantedNotesPosts(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	visitor, yes := seat(t, e, tid, rbac.Visitor), true
	if err := e.st.(store.RoleGrants).SetRoleCells(context.Background(), tid, store.AdmittedOperator,
		[]store.RoleCell{{Action: rbac.NotesSend, Role: rbac.Visitor, Granted: &yes}}, time.Now()); err != nil {
		t.Fatal(err)
	}
	vw := dialMember(t, e, tid, "Vis", visitor)
	if f := sendFrame(t, vw, "7a1c0d2e-3f4b-4c5d-8e6f-7a8b9c0d2e03", "note", "hello", ""); f["type"] != "ack" {
		t.Errorf("granted visitor note: %v, want ack", f)
	}
	if f := sendFrame(t, vw, "7a1c0d2e-3f4b-4c5d-8e6f-7a8b9c0d2e04", "task", "@CLE-07 run tests", ""); f["error"] != "forbidden" {
		t.Errorf("granted visitor commands an agent: %v, want forbidden", f)
	}
}

// biz_owner and admin give both roles, by invite and by re-role; nobody
// below them can, an architect included.
func TestArchitectVisitorGrantedByAdminsOnly(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	who := map[string]string{}
	for _, r := range rbac.RoleIDs {
		who[r] = seat(t, e, tid, r)
	}
	target := seat(t, e, tid, rbac.Tester)
	for by, hum := range who {
		may := by == rbac.BizOwner || by == rbac.Admin
		for _, role := range []string{rbac.Architect, rbac.Visitor} {
			code, body := call(t, e, tid, http.MethodPost, "/v1/members/invites", hum,
				map[string]string{"email": by + "-" + role + "@example.com", "role": role})
			if may != (code == http.StatusCreated) || (!may && code != http.StatusForbidden) {
				t.Errorf("%s invites a %s: %d %v", by, role, code, body)
			}
			code, body = call(t, e, tid, http.MethodPut, "/v1/members/"+target+"/role", hum, map[string]string{"role": role})
			if may != (code == http.StatusOK) || (!may && code != http.StatusForbidden) {
				t.Errorf("%s re-roles to %s: %d %v", by, role, code, body)
			}
		}
	}
	_, body := call(t, e, tid, http.MethodGet, "/v1/members", who[rbac.Admin], nil)
	offered := map[string]bool{}
	for _, r := range body["roles"].([]any) {
		m := r.(map[string]any)
		offered[m["id"].(string)] = m["grantable"] == true
	}
	if !offered[rbac.Architect] || !offered[rbac.Visitor] {
		t.Errorf("the Users page offers %v, want architect and visitor grantable", offered)
	}
}

// A visitor's member list is names: no address or number on another member's
// card. CONTROL: a developer of the same workspace reads the address.
func TestVisitorMemberCardIsNamesOnly(t *testing.T) {
	c := newContactsRig(t, onAll)
	v, vHum := c.other(t, rbac.Visitor)
	dev, _ := c.other(t, rbac.Developer)
	code, raw, out := c.do(t, v, http.MethodGet, memberCardPath(c.p1), nil, nil)
	if code != http.StatusOK || out["display_name"] == nil || out["email"] != nil || strings.Contains(string(raw), "@") {
		t.Errorf("visitor reads P1's card: %d %s, want the name and no address", code, raw)
	}
	if code, raw, out := c.do(t, v, http.MethodGet, memberCardPath(vHum), nil, nil); code != http.StatusOK || out["email"] == nil {
		t.Errorf("visitor reads its own card: %d %s, want its address", code, raw)
	}
	if code, raw, out := c.do(t, dev, http.MethodGet, memberCardPath(c.p1), nil, nil); code != http.StatusOK || out["email"] != c.email {
		t.Errorf("CONTROL: developer reads P1's card: %d %s", code, raw)
	}
}
