package hub_test

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 209 row A2 (SPL-8761), section 9.1: the saved views API, on the
// Memory store and, with SPOOL_TEST_PG_DSN set (the hub-pg job), on
// Postgres. Every id and name here is invented.
//
// RED CONTROLS (each run by hand, outputs in the commit body):
//   - a refusal's check removed (views.go checkView / the store): its row of
//     TestViewsRefusals answers 201/200/204, not the refusal;
//   - an agent token resolved to a person instead of box:<box>
//     (viewsCaller): TestViewsOwners reads the person's view;
//   - the advisory lock dropped (saved_views_postgres.go pgViewsLock):
//     TestViewsTwoWriters stores 101 views or a duplicate position on
//     Postgres;
//   - the pg_notify dropped (pgViewsWake): TestViewsChangedAcrossProcesses
//     gets no frame on server 2.

const viewsMember = "X-Test-Member"

// viewsRoles is the rig's authorizer: each member's one role.
type viewsRoles map[string]string

func (f viewsRoles) Access(ctx context.Context, hum, tenant string) (rbac.Access, error) {
	role, ok := f[hum]
	if !ok {
		return rbac.Access{}, rbac.ErrNotMember
	}
	return rbac.FixedSet{role}.Access(ctx, hum, tenant)
}

func (viewsRoles) Roles(context.Context, string) (map[string]rbac.Role, error) {
	return rbac.DefaultRoles(), nil
}

// viewsOpts: the browser door off, the member from viewsMember, HUM-2 and
// HUM-3 developers, HUM-9 a demo visitor.
func viewsOpts(o *hub.Options) {
	o.ViewDoor, o.LobbyTaskID, o.ViewCORSOrigins = hub.ViewDoorOff, lobby, []string{wuiOrigin}
	o.SessionID = func(r *http.Request, _ string) (string, error) {
		if v := r.Header.Get(viewsMember); v != "" {
			return v, nil
		}
		return "", errors.New("no session")
	}
	o.Authorizer = viewsRoles{"HUM-2": rbac.Developer, "HUM-3": rbac.Developer, "HUM-9": rbac.DemoUser}
}

type viewsRig struct {
	e   *env
	tid string
}

func newViewsRig(t *testing.T, mut ...func(*hub.Options)) *viewsRig {
	t.Helper()
	e := newEnv(t, append([]func(*hub.Options){viewsOpts}, mut...)...)
	tid, _ := e.tenant()
	return &viewsRig{e: e, tid: tid}
}

// call sends one request as who: a HUM id (the session seam) or
// "Bearer <token>" (an agent token).
func (r *viewsRig) call(t *testing.T, who, method, path string, body any) (int, map[string]any) {
	t.Helper()
	var rd io.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	}
	req, _ := http.NewRequest(method, r.e.url(r.tid)+path, rd)
	if tok, ok := strings.CutPrefix(who, "Bearer "); ok {
		req.Header.Set("Authorization", "Bearer "+tok)
	} else if who != "" {
		req.Header.Set(viewsMember, who)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := r.e.client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	out := map[string]any{}
	raw, _ := io.ReadAll(resp.Body)
	_ = json.Unmarshal(raw, &out)
	return resp.StatusCode, out
}

// save creates a view as who and answers its id.
func (r *viewsRig) save(t *testing.T, who, name, q string) string {
	t.Helper()
	code, out := r.call(t, who, "POST", "/v1/views", map[string]any{"name": name, "q": q})
	if code != http.StatusCreated {
		t.Fatalf("save %q as %s: %d %v", name, who, code, out)
	}
	return out["view"].(map[string]any)["view_id"].(string)
}

// list answers who's stored views as "name@position" lines; the built-in view
// (spec 209 4.9) is left out here and held by views_builtin_test.go.
func (r *viewsRig) list(t *testing.T, who string) []string {
	t.Helper()
	code, out := r.call(t, who, "GET", "/v1/views", nil)
	if code != http.StatusOK {
		t.Fatalf("list as %s: %d %v", who, code, out)
	}
	var got []string
	for _, v := range out["views"].([]any) {
		m := v.(map[string]any)
		if m["builtin"] == true {
			continue
		}
		got = append(got, fmt.Sprintf("%s@%v", m["name"], m["position"]))
	}
	return got
}

func eqLines(t *testing.T, what string, got []string, want ...string) {
	t.Helper()
	if strings.Join(got, "|") != strings.Join(want, "|") {
		t.Fatalf("%s: got %q, want %q", what, got, want)
	}
}

// Create, rename, edit, reorder, delete (9.1 row A2).
func TestViewsLifecycle(t *testing.T) {
	r := newViewsRig(t)
	code, out := r.call(t, "HUM-2", "POST", "/v1/views", map[string]any{"name": "  Billing  ", "q": "tag:billing"})
	v, _ := out["view"].(map[string]any)
	if code != 201 || v["name"] != "Billing" || v["sort"] != "newest" || v["types"] != nil || v["position"] != float64(0) {
		t.Fatalf("create: %d %v", code, out)
	}
	a := v["view_id"].(string)
	b := r.save(t, "HUM-2", "Deploys", "deploy")
	c := r.save(t, "HUM-2", "Files", "has:file")
	eqLines(t, "after create", r.list(t, "HUM-2"), "Billing@0", "Deploys@1", "Files@2")
	if code, out = r.call(t, "HUM-2", "PATCH", "/v1/views/"+a, map[string]any{"name": "Bills"}); code != 200 {
		t.Fatalf("rename: %d %v", code, out)
	}
	code, out = r.call(t, "HUM-2", "PATCH", "/v1/views/"+b, map[string]any{"q": "deploy failed", "sort": "relevance", "types": "message,topic"})
	v, _ = out["view"].(map[string]any)
	if code != 200 || v["q"] != "deploy failed" || v["sort"] != "relevance" || v["types"] != "message,topic" || v["name"] != "Deploys" {
		t.Fatalf("edit: %d %v", code, out)
	}
	if code, out = r.call(t, "HUM-2", "PATCH", "/v1/views/"+b, map[string]any{"types": nil}); code != 200 || out["view"].(map[string]any)["types"] != nil {
		t.Fatalf("clear types: %d %v", code, out)
	}
	if code, out = r.call(t, "HUM-2", "PUT", "/v1/views/order", map[string]any{"view_ids": []string{c, a, b}}); code != 200 {
		t.Fatalf("reorder: %d %v", code, out)
	}
	eqLines(t, "after reorder", r.list(t, "HUM-2"), "Files@0", "Bills@1", "Deploys@2")
	if code, _ = r.call(t, "HUM-2", "DELETE", "/v1/views/"+a, nil); code != http.StatusNoContent {
		t.Fatalf("delete: %d", code)
	}
	eqLines(t, "after delete", r.list(t, "HUM-2"), "Files@0", "Deploys@2")
	d := r.save(t, "HUM-2", "Bills", "tag:billing") // a freed name is free again, at the end
	eqLines(t, "after re-save", r.list(t, "HUM-2"), "Files@0", "Deploys@2", "Bills@3")
	if code, _ = r.call(t, "HUM-2", "DELETE", "/v1/views/"+d, nil); code != http.StatusNoContent {
		t.Fatalf("delete again: %d", code)
	}
}

// Every refusal of 4.6: each row answers its status and token, and stores
// nothing (the list is unchanged at the end).
func TestViewsRefusals(t *testing.T) {
	r := newViewsRig(t)
	a := r.save(t, "HUM-2", "Q4 plan", "tag:plan")
	b := r.save(t, "HUM-2", "Other", "other")
	gone := "00000000-0000-4000-8000-00000000dead"
	cases := []struct {
		name, method, path string
		body               any
		code               int
		token              string
	}{
		{"name empty", "POST", "/v1/views", map[string]any{"name": "   ", "q": "x"}, 400, "bad_view_name"},
		{"name missing", "POST", "/v1/views", map[string]any{"q": "x"}, 400, "bad_view_name"},
		{"name over 80", "POST", "/v1/views", map[string]any{"name": strings.Repeat("n", 81), "q": "x"}, 400, "bad_view_name"},
		{"q empty", "POST", "/v1/views", map[string]any{"name": "n", "q": " "}, 400, "bad_query"},
		{"q over 512", "POST", "/v1/views", map[string]any{"name": "n", "q": strings.Repeat("a", 513)}, 400, "bad_query"},
		{"q over 32 terms", "POST", "/v1/views", map[string]any{"name": "n", "q": strings.Repeat("w ", 33)}, 400, "bad_query"},
		{"q parse error", "POST", "/v1/views", map[string]any{"name": "n", "q": "(a OR"}, 400, "bad_query"},
		{"type: plus types", "POST", "/v1/views", map[string]any{"name": "n", "q": "type:topic deploy", "types": "message"}, 400, "bad_query"},
		{"types unknown", "POST", "/v1/views", map[string]any{"name": "n", "q": "deploy", "types": "nope"}, 400, "bad_query"},
		{"sort", "POST", "/v1/views", map[string]any{"name": "n", "q": "x", "sort": "oldest"}, 400, "bad_sort"},
		{"unknown field", "POST", "/v1/views", map[string]any{"name": "n", "q": "x", "owner_id": "HUM-3"}, 400, "bad_json"},
		{"name taken (folded)", "POST", "/v1/views", map[string]any{"name": " q4 PLAN", "q": "x"}, 409, "view_name_taken"},
		{"rename into taken", "PATCH", "/v1/views/" + b, map[string]any{"name": "Q4 Plan"}, 409, "view_name_taken"},
		{"patch bad q", "PATCH", "/v1/views/" + a, map[string]any{"q": "(a"}, 400, "bad_query"},
		{"patch types onto type:", "PATCH", "/v1/views/" + a, map[string]any{"q": "type:doc x", "types": "doc"}, 400, "bad_query"},
		{"patch sort", "PATCH", "/v1/views/" + a, map[string]any{"sort": ""}, 400, "bad_sort"},
		{"patch no such id", "PATCH", "/v1/views/" + gone, map[string]any{"name": "x"}, 404, "not_found"},
		{"patch not a uuid", "PATCH", "/v1/views/nope", map[string]any{"name": "x"}, 404, "not_found"},
		{"delete no such id", "DELETE", "/v1/views/" + gone, nil, 404, "not_found"},
		{"order missing one", "PUT", "/v1/views/order", map[string]any{"view_ids": []string{a}}, 400, "bad_order"},
		{"order twice", "PUT", "/v1/views/order", map[string]any{"view_ids": []string{a, a}}, 400, "bad_order"},
		{"order foreign id", "PUT", "/v1/views/order", map[string]any{"view_ids": []string{a, gone}}, 400, "bad_order"},
		{"order extra id", "PUT", "/v1/views/order", map[string]any{"view_ids": []string{a, b, gone}}, 400, "bad_order"},
	}
	for _, c := range cases {
		code, out := r.call(t, "HUM-2", c.method, c.path, c.body)
		if code != c.code || out["error"] != c.token {
			t.Errorf("%s: %d %v, want %d %s", c.name, code, out, c.code, c.token)
		}
	}
	eqLines(t, "nothing stored", r.list(t, "HUM-2"), "Q4 plan@0", "Other@1")
	code, out := r.call(t, "HUM-2", "POST", "/v1/views", map[string]any{"name": "n", "q": "(a OR"})
	if code != 400 || out["detail"] == "" || out["pos"] == nil {
		t.Fatalf("bad_query carries the search's answer (detail, pos, token): %v", out)
	}
}

// Owners (4.2, 4.6, Q5 = B): a person's view is 404 to another person and
// to an agent; an agent token saves and reads its box's views
// (box:<box>), and a person gets 404 on a box's view.
func TestViewsOwners(t *testing.T) {
	r := newViewsRig(t)
	mine := r.save(t, "HUM-2", "Mine", "deploy")
	b := r.e.box(r.tid, "box-views", "c-101")
	r.e.pin(r.tid, b)
	agent := "Bearer " + r.e.uploadToken(r.tid, b)
	boxView := r.save(t, agent, "Box view", "from:c-101")
	eqLines(t, "the box's list", r.list(t, agent), "Box view@0")
	eqLines(t, "HUM-2's list", r.list(t, "HUM-2"), "Mine@0")
	eqLines(t, "HUM-3's list", r.list(t, "HUM-3"))
	r.save(t, "HUM-3", "Mine", "deploy") // the same name is free for another owner
	for _, c := range []struct{ who, id string }{{"HUM-3", mine}, {agent, mine}, {"HUM-2", boxView}, {"HUM-3", boxView}} {
		if code, out := r.call(t, c.who, "PATCH", "/v1/views/"+c.id, map[string]any{"name": "stolen"}); code != 404 {
			t.Errorf("PATCH %s as %.12s: %d %v, want 404", c.id, c.who, code, out)
		}
		if code, _ := r.call(t, c.who, "DELETE", "/v1/views/"+c.id, nil); code != 404 {
			t.Errorf("DELETE %s as %.12s: %d, want 404", c.id, c.who, code)
		}
	}
	if code, out := r.call(t, "HUM-3", "PUT", "/v1/views/order", map[string]any{"view_ids": []string{mine}}); code != 400 || out["error"] != "bad_order" {
		t.Errorf("another person's id in an order: %d %v", code, out)
	}
	eqLines(t, "HUM-2's list kept", r.list(t, "HUM-2"), "Mine@0")
	eqLines(t, "the box's list kept", r.list(t, agent), "Box view@0")
	if code, _ := r.call(t, "", "GET", "/v1/views", nil); code != http.StatusForbidden {
		t.Errorf("no session, no token: %d, want 403", code)
	}
}

// fill stores n views of owner straight through the store.
func (r *viewsRig) fill(t *testing.T, owner string, n int) {
	t.Helper()
	vs := r.e.st.(store.SavedViewStore)
	for i := range n {
		v := store.SavedView{ViewID: fmt.Sprintf("00000000-0000-4000-a000-%012d", i+1), Name: fmt.Sprintf("v%03d", i), Q: "x", Sort: "newest"}
		if _, err := vs.CreateView(context.Background(), r.tid, owner, v, time.Now()); err != nil {
			t.Fatalf("fill %d: %v", i, err)
		}
	}
}

// The cap (Q6 = A): the 101st view is 409 views_cap; another owner is not
// counted.
func TestViewsCap(t *testing.T) {
	r := newViewsRig(t)
	r.fill(t, "HUM-2", store.ViewsCap)
	code, out := r.call(t, "HUM-2", "POST", "/v1/views", map[string]any{"name": "one more", "q": "x"})
	if code != http.StatusConflict || out["error"] != "views_cap" {
		t.Fatalf("101st view: %d %v", code, out)
	}
	if n := len(r.list(t, "HUM-2")); n != store.ViewsCap {
		t.Fatalf("stored %d views", n)
	}
	r.save(t, "HUM-3", "one more", "x")
}

// Two writers (4.6, concurrency): at 99 views two concurrent POSTs store
// exactly 100 (one 409 views_cap), and two concurrent saves on a short list
// get two different positions. Rounds repeat the race.
func TestViewsTwoWriters(t *testing.T) {
	for round := range 5 {
		r := newViewsRig(t)
		r.fill(t, "HUM-2", store.ViewsCap-1)
		codes := r.race(t, "HUM-2", "last")
		if codes[201] != 1 || codes[409] != 1 {
			t.Fatalf("round %d at 99 views: %v, want one 201 and one 409", round, codes)
		}
		if n := len(r.list(t, "HUM-2")); n != store.ViewsCap {
			t.Fatalf("round %d: stored %d views", round, n)
		}
		r.race(t, "HUM-3", "pos")
		seen := map[string]bool{}
		for _, l := range r.list(t, "HUM-3") {
			p := l[strings.LastIndex(l, "@"):]
			if seen[p] {
				t.Fatalf("round %d: two views at position %s: %q", round, p, r.list(t, "HUM-3"))
			}
			seen[p] = true
		}
	}
}

// race posts two views of who at once and counts the answers by status.
func (r *viewsRig) race(t *testing.T, who, name string) map[int]int {
	t.Helper()
	var mu sync.Mutex
	codes := map[int]int{}
	var wg sync.WaitGroup
	for i := range 2 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			code, _ := r.call(t, who, "POST", "/v1/views", map[string]any{"name": fmt.Sprintf("%s %d", name, i), "q": "x"})
			mu.Lock()
			codes[code]++
			mu.Unlock()
		}()
	}
	wg.Wait()
	return codes
}

// A demo visitor reads an empty list and every write is the demo door's
// refusal (4.6).
func TestViewsDemoVisitor(t *testing.T) {
	demo := "tdemoviews" + strings.ToLower(freshEmail()[:6])
	r := newViewsRig(t, func(o *hub.Options) { o.DemoWorkspace = demo })
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := r.e.st.CreateTenant(context.Background(), store.Tenant{ID: demo, RootPubKey: pub}); err != nil {
		t.Fatal(err)
	}
	r.tid = demo
	if vs := r.raw(t, "HUM-9"); len(vs) != 0 { // the built-in view neither (4.6)
		t.Fatalf("demo list: %v, want empty", vs)
	}
	for _, c := range []struct{ method, path string }{{"POST", "/v1/views"}, {"PATCH", "/v1/views/00000000-0000-4000-8000-000000000001"},
		{"PUT", "/v1/views/order"}, {"DELETE", "/v1/views/00000000-0000-4000-8000-000000000001"}} {
		if code, out := r.call(t, "HUM-9", c.method, c.path, map[string]any{"name": "n", "q": "x"}); code != 403 || out["error"] != "demo_read_only" {
			t.Errorf("demo %s %s: %d %v", c.method, c.path, code, out)
		}
	}
	r.save(t, "HUM-2", "member view", "x") // a member of the demo workspace still saves
}

// Member removal (4.6): a removed member's views go with the membership;
// another member's stay.
func TestViewsGoWithTheMembership(t *testing.T) {
	r := newViewsRig(t)
	h := r.e.st.(store.Humans)
	seat := func() string {
		email, now := freshEmail(), time.Now()
		if err := h.PutInvite(context.Background(), store.Invite{TenantID: r.tid, Email: email, Role: rbac.Developer,
			InvitedBy: store.AdmittedOperator, ExpiresAt: now.Add(time.Hour)}, now); err != nil {
			t.Fatal(err)
		}
		hum, err := h.Admit(context.Background(), store.Identity{Provider: "google", Subject: "s-" + email, Email: email}, r.tid, store.AdmitPolicy{}, now)
		if err != nil {
			t.Fatal(err)
		}
		return hum
	}
	gone, stays := seat(), seat()
	vs := r.e.st.(store.SavedViewStore)
	for _, o := range []string{gone, stays} {
		if _, err := vs.CreateView(context.Background(), r.tid, o, store.SavedView{ViewID: newViewID(), Name: "v", Q: "x", Sort: "newest"}, time.Now()); err != nil {
			t.Fatal(err)
		}
	}
	if err := r.e.st.(interface {
		RemoveMember(ctx context.Context, tenant, humanID string) error
	}).RemoveMember(context.Background(), r.tid, gone); err != nil {
		t.Fatal(err)
	}
	for o, want := range map[string]int{gone: 0, stays: 1} {
		got, err := vs.ListViews(context.Background(), r.tid, o)
		if err != nil || len(got) != want {
			t.Fatalf("%s after the removal: %d views, %v; want %d", o, len(got), err, want)
		}
	}
}

var viewIDSeq struct {
	sync.Mutex
	n int
}

func newViewID() string {
	viewIDSeq.Lock()
	defer viewIDSeq.Unlock()
	viewIDSeq.n++
	return fmt.Sprintf("00000000-0000-4000-9000-%012d", viewIDSeq.n)
}

// viewsChangedWithin reports whether w gets a views_changed frame within d.
func (w *wuiClient) viewsChangedWithin(d time.Duration) bool {
	ctx, cancel := context.WithTimeout(context.Background(), d)
	defer cancel()
	for {
		var f wuiFrame
		if err := wsjson.Read(ctx, w.c, &f); err != nil {
			return false
		}
		if f.Type == "views_changed" {
			return true
		}
	}
}
