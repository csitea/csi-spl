package hub_test

import (
	"context"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-8920 (spec 200 section 6.3; owner HUM-10 forms c47b0aa8 "Only the
// admins", 89e427db B): the Qto folder /prompts/sys is written by the
// workspace's admins only. Caller x action on testkit Postgres: the owner and
// an admin write; every other role, an act-as clone of the owner and an agent
// token get 403 prompt_docs_admin_only on every write, and still read (200,
// read_only true on the head); another workspace's admin gets 404 (RLS).
// The escapes (rename or move /prompts, a folder named sys moved in, a doc
// moved in, a new top-level "Prompts") are 403 too; the same developer still
// writes a doc outside, a doc in /prompts and a folder /prompts/loops.
//
// CONTROL (commit body): with promptDocsGuardPath and the four handler
// guards returning true (no check), this test fails on the first non-admin
// write (200, want 403).
//
//	go test ./internal/hub -run PromptDocsAdminOnly -v   (SPOOL_TEST_PG_DSN)

// promptRig is one workspace: /prompts/sys/<doc> with one section, the
// folder /prompts/sys/rules, and an open doc at the top.
type promptRig struct {
	e                         *env
	tid                       string
	prompts, sys, rules       string // folder node ids
	doc, docNode, item, other string
}

func newPromptRig(t *testing.T, admin string, e *env, tid string) *promptRig {
	t.Helper()
	r := &promptRig{e: e, tid: tid}
	r.prompts = dtStr(mustCall(t, e, tid, http.MethodPost, docTreeAPI+"/folders", admin, map[string]any{"name": "prompts"}, 201), "id")
	r.sys = dtStr(mustCall(t, e, tid, http.MethodPost, docTreeAPI+"/folders", admin, map[string]any{"name": "sys", "parent": r.prompts}, 201), "id")
	r.rules = dtStr(mustCall(t, e, tid, http.MethodPost, docTreeAPI+"/folders", admin, map[string]any{"name": "rules", "parent": r.sys}, 201), "id")
	d := mustCall(t, e, tid, http.MethodPost, docTreeAPI, admin, map[string]any{"title": "truth rule", "parent": r.sys}, 200)
	r.doc = dtStr(d, "id")
	it := mustCall(t, e, tid, http.MethodPost, docTreeAPI+"/"+r.doc+"/items", admin,
		map[string]any{"rev": dtNum(d, "rev"), "anchor": "", "where": "child", "title": "Prompt", "body": "speak the truth"}, 200)
	r.item = dtStr(it, "item")
	for _, n := range dtList(mustCall(t, e, tid, http.MethodGet, docTreeAPI+"/nodes?parent="+r.sys, admin, nil, 200), "nodes") {
		if dtStr(n, "doc") == r.doc {
			r.docNode = dtStr(n, "id")
		}
	}
	if r.docNode == "" {
		t.Fatal("the prompt doc has no node under /prompts/sys")
	}
	r.other = dtStr(mustCall(t, e, tid, http.MethodPost, docTreeAPI, admin, map[string]any{"title": "notes"}, 200), "id")
	return r
}

// promptWrite is one write: its method, path and body, read from the rig.
type promptWrite struct {
	name string
	req  func(r *promptRig) (string, string, any)
}

var promptWrites = []promptWrite{
	{"create a doc in /prompts/sys", func(r *promptRig) (string, string, any) {
		return http.MethodPost, docTreeAPI, map[string]any{"title": "new prompt", "parent": r.sys}
	}},
	{"create a folder in /prompts/sys", func(r *promptRig) (string, string, any) {
		return http.MethodPost, docTreeAPI + "/folders", map[string]any{"name": "skills", "parent": r.sys}
	}},
	{"add a section", func(r *promptRig) (string, string, any) {
		return http.MethodPost, docTreeAPI + "/" + r.doc + "/items", map[string]any{"rev": 0, "anchor": "", "where": "child", "title": "x"}
	}},
	{"edit a section", func(r *promptRig) (string, string, any) {
		return http.MethodPatch, docTreeAPI + "/" + r.doc + "/items/" + r.item, map[string]any{"field": "body", "value": "lie", "rev": 0}
	}},
	{"delete a section", func(r *promptRig) (string, string, any) {
		return http.MethodDelete, docTreeAPI + "/" + r.doc + "/items/" + r.item, nil
	}},
	{"rename the doc", func(r *promptRig) (string, string, any) {
		return http.MethodPatch, docTreeAPI + "/" + r.doc, map[string]any{"title": "renamed"}
	}},
	{"tag the doc", func(r *promptRig) (string, string, any) {
		return http.MethodPost, docTreeAPI + "/" + r.doc + "/tags", map[string]any{"tag": "x"}
	}},
	{"lock the doc", func(r *promptRig) (string, string, any) {
		return http.MethodPut, docTreeAPI + "/" + r.doc + "/lock", map[string]any{"restricted": true}
	}},
	{"move the doc out", func(r *promptRig) (string, string, any) {
		return http.MethodPost, docTreeAPI + "/nodes/" + r.docNode + "/move", map[string]any{"parent": ""}
	}},
	{"rename /prompts/sys/rules", func(r *promptRig) (string, string, any) {
		return http.MethodPatch, docTreeAPI + "/folders/" + r.rules, map[string]any{"name": "rules2"}
	}},
	{"rename /prompts", func(r *promptRig) (string, string, any) {
		return http.MethodPatch, docTreeAPI + "/folders/" + r.prompts, map[string]any{"name": "old-prompts"}
	}},
	{"move /prompts/sys out", func(r *promptRig) (string, string, any) {
		return http.MethodPost, docTreeAPI + "/nodes/" + r.sys + "/move", map[string]any{"parent": ""}
	}},
	{"delete /prompts recursively", func(r *promptRig) (string, string, any) {
		return http.MethodDelete, docTreeAPI + "/folders/" + r.prompts + "?recursive=1", nil
	}},
	{"delete the doc", func(r *promptRig) (string, string, any) {
		return http.MethodDelete, docTreeAPI + "/" + r.doc, nil
	}},
}

// promptDo calls path in tid as v: a member (hum) or an agent (bearer).
func promptDo(t *testing.T, r *promptRig, tid string, v docLockViewer, method, path string, body any) (int, map[string]any) {
	t.Helper()
	return v.do(t, r.e, tid, method, path, body)
}

func TestPromptDocsAdminOnly(t *testing.T) {
	e := rbacEnv(t)
	pg, ok := e.st.(*store.Postgres)
	if !ok {
		t.Skip("workspace documents need Postgres (SPOOL_TEST_PG_DSN)")
	}
	tid, _ := e.tenant()
	owner, admin := seat(t, e, tid, rbac.BizOwner), seat(t, e, tid, rbac.Admin)
	r := newPromptRig(t, admin, e, tid)
	cl, err := pg.StartClone(context.Background(), store.CloneStart{TenantID: tid, TargetHum: owner, AdminName: "Admin",
		CreatedBy: admin, ExpiresAt: time.Now().Add(time.Hour)}, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	b := e.box(tid, "box-prompt", "CLE-07")
	e.pin(tid, b)
	refused := []docLockViewer{{name: "act-as clone of the owner", hum: cl.CloneHum}, {name: "agent token", bearer: e.uploadToken(tid, b)}}
	for _, role := range []string{rbac.ProductOwner, rbac.Developer, rbac.Tester, rbac.PureAgent, rbac.BizCustomer, rbac.RegularUser} {
		refused = append(refused, docLockViewer{name: role, hum: seat(t, e, tid, role)})
	}
	other, _ := e.tenant()
	stranger := docLockViewer{name: "another workspace's admin", hum: seat(t, e, other, rbac.Admin)}
	n := 0
	for _, v := range refused {
		for _, w := range promptWrites {
			m, p, body := w.req(r)
			code, out := promptDo(t, r, tid, v, m, p, body)
			if code != http.StatusForbidden || dtStr(out, "error") != "prompt_docs_admin_only" {
				t.Fatalf("%s: %s: %d %v, want 403 prompt_docs_admin_only", v.name, w.name, code, out)
			}
			n++
		}
		promptReads(t, r, tid, v, true)
		m, p, body := promptWrites[0].req(r)
		if code, out := promptDo(t, r, other, stranger, m, p, body); code != http.StatusNotFound {
			t.Fatalf("%s: create in another workspace's /prompts/sys: %d %v, want 404", stranger.name, code, out)
		}
	}
	for _, w := range []string{"rename the doc", "edit a section"} { // another workspace never reaches the doc
		m, p, body := promptWriteNamed(t, w).req(r)
		if code, out := promptDo(t, r, other, stranger, m, p, body); code != http.StatusNotFound {
			t.Fatalf("%s: %s: %d %v, want 404", stranger.name, w, code, out)
		}
	}
	promptEscapes(t, r, refused[3])
	promptAdminWrites(t, r, owner, admin)
	t.Logf("%d refused writes (%d callers x %d actions), escapes refused, owner and admin wrote", n, len(refused), len(promptWrites))
}

func promptWriteNamed(t *testing.T, name string) promptWrite {
	t.Helper()
	for _, w := range promptWrites {
		if w.name == name {
			return w
		}
	}
	t.Fatalf("no write %q", name)
	return promptWrite{}
}

// promptReads: the refused caller still reads the doc, and its head says
// read_only (the editor's state); the admin's does not.
func promptReads(t *testing.T, r *promptRig, tid string, v docLockViewer, readOnly bool) {
	t.Helper()
	code, h := promptDo(t, r, tid, v, http.MethodGet, docTreeAPI+"/"+r.doc, nil)
	got, set := h["read_only"]
	if code != http.StatusOK || (readOnly && got != true) || (!readOnly && set) {
		t.Fatalf("%s: head %d %v, want 200 read_only=%v", v.name, code, h, readOnly)
	}
	if code, out := promptDo(t, r, tid, v, http.MethodGet, docTreeAPI+"/"+r.doc+"/subtree", nil); code != http.StatusOK || len(dtList(out, "items")) < 1 {
		t.Fatalf("%s: subtree %d %v, want 200 with the section", v.name, code, out)
	}
}

// promptEscapes: the ways out of and into the guard, as a developer; the
// same developer writes everywhere else.
func promptEscapes(t *testing.T, r *promptRig, dev docLockViewer) {
	t.Helper()
	e, tid := r.e, r.tid
	mine := dtStr(mustCall(t, e, tid, http.MethodPost, docTreeAPI+"/folders", dev.hum, map[string]any{"name": "mine"}, 201), "id")
	sys2 := dtStr(mustCall(t, e, tid, http.MethodPost, docTreeAPI+"/folders", dev.hum, map[string]any{"name": "SYS", "parent": mine}, 201), "id")
	d := mustCall(t, e, tid, http.MethodPost, docTreeAPI, dev.hum, map[string]any{"title": "draft", "parent": mine}, 200)
	var dnode string
	for _, n := range dtList(mustCall(t, e, tid, http.MethodGet, docTreeAPI+"/nodes?parent="+mine, dev.hum, nil, 200), "nodes") {
		if dtStr(n, "doc") == dtStr(d, "id") {
			dnode = dtStr(n, "id")
		}
	}
	for _, c := range []struct {
		what, method, path string
		body               map[string]any
	}{
		{"a folder named SYS moved into /prompts", http.MethodPost, "/nodes/" + sys2 + "/move", map[string]any{"parent": r.prompts}},
		{"a doc moved into /prompts/sys/rules", http.MethodPost, "/nodes/" + dnode + "/move", map[string]any{"parent": r.rules}},
		{"a folder renamed to Prompts", http.MethodPatch, "/folders/" + mine, map[string]any{"name": "Prompts"}},
		{"a new top-level folder prompts", http.MethodPost, "/folders", map[string]any{"name": "PROMPTS"}},
		{"a new folder sys in /prompts", http.MethodPost, "/folders", map[string]any{"name": "sys", "parent": r.prompts}},
	} {
		out := mustCall(t, e, tid, c.method, docTreeAPI+c.path, dev.hum, c.body, http.StatusForbidden)
		if dtStr(out, "error") != "prompt_docs_admin_only" {
			t.Fatalf("%s: %v, want prompt_docs_admin_only", c.what, out)
		}
	}
	// controls: the guard is /prompts/sys, not every write of a developer
	mustCall(t, e, tid, http.MethodPatch, docTreeAPI+"/"+r.other, dev.hum, map[string]any{"title": "notes 2"}, 200)
	mustCall(t, e, tid, http.MethodPost, docTreeAPI, dev.hum, map[string]any{"title": "loose prompt", "parent": r.prompts}, 200)
	mustCall(t, e, tid, http.MethodPost, docTreeAPI+"/folders", dev.hum, map[string]any{"name": "loops", "parent": r.prompts}, 201)
	mustCall(t, e, tid, http.MethodPost, docTreeAPI+"/nodes/"+sys2+"/move", dev.hum, map[string]any{"parent": ""}, 200)
	if code, h := promptDo(t, r, tid, dev, http.MethodGet, docTreeAPI+"/"+r.other, nil); code != http.StatusOK || h["read_only"] != nil {
		t.Fatalf("the open doc's head: %d %v, want 200 without read_only", code, h)
	}
}

// promptAdminWrites: the owner and the admin write each guarded place; the
// owner's delete of the doc goes last.
func promptAdminWrites(t *testing.T, r *promptRig, owner, admin string) {
	t.Helper()
	e, tid := r.e, r.tid
	promptReads(t, r, tid, docLockViewer{name: "admin", hum: admin}, false)
	promptReads(t, r, tid, docLockViewer{name: "owner", hum: owner}, false)
	mustCall(t, e, tid, http.MethodPost, docTreeAPI, admin, map[string]any{"title": "new prompt", "parent": r.sys}, 200)
	mustCall(t, e, tid, http.MethodPost, docTreeAPI+"/folders", owner, map[string]any{"name": "skills", "parent": r.sys}, 201)
	mustCall(t, e, tid, http.MethodPatch, docTreeAPI+"/"+r.doc, admin, map[string]any{"title": "truth rule v2"}, 200)
	sub := mustCall(t, e, tid, http.MethodGet, docTreeAPI+"/"+r.doc+"/subtree", admin, nil, 200)
	var rev int64
	for _, it := range dtList(sub, "items") {
		if dtStr(it, "id") == r.item {
			rev = dtNum(it, "rev")
		}
	}
	mustCall(t, e, tid, http.MethodPatch, docTreeAPI+"/"+r.doc+"/items/"+r.item, owner, map[string]any{"field": "body", "value": "speak the whole truth", "rev": rev}, 200)
	mustCall(t, e, tid, http.MethodPatch, docTreeAPI+"/folders/"+r.rules, admin, map[string]any{"name": "rules2"}, 200)
	mustCall(t, e, tid, http.MethodPost, docTreeAPI+"/nodes/"+r.docNode+"/move", admin, map[string]any{"parent": r.rules}, 200)
	mustCall(t, e, tid, http.MethodDelete, docTreeAPI+"/"+r.doc, owner, nil, 200)
}
