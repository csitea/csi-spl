package hub_test

import (
	"bytes"
	"context"
	"net/http"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 202 row L2 (SPL-7156): the translation routes and ?locale= on testkit
// Postgres (rdb 0410). A translation reads with its source's rights.
//
// RED CONTROL (commit body): with the Readable check of docReadableLangs
// removed, TestDocTranslationSourceDenied reads the translation with 200.
//
//	go test ./internal/hub -run DocTranslation -v   (SPOOL_TEST_PG_DSN)

// trRig is a workspace with fi and sv turned on and one source document.
type trRig struct {
	e      *env
	tid    string
	src    string // the source id
	editor docLockViewer
	reader docLockViewer // a visitor: docs.read only
	agent  docLockViewer
}

func newTrRig(t *testing.T) *trRig {
	t.Helper()
	e := rbacEnv(t, func(o *hub.Options) { o.WorkspaceDocs = wsDocs(t, t.TempDir()) })
	if _, ok := e.st.(*store.Postgres); !ok {
		t.Skip("document translations need Postgres (SPOOL_TEST_PG_DSN)")
	}
	tid, _ := e.tenant()
	b := e.box(tid, "box-tr", "CLE-07")
	e.pin(tid, b)
	r := &trRig{e: e, tid: tid, editor: docLockViewer{name: "editor", hum: seat(t, e, tid, rbac.Admin)},
		reader: docLockViewer{name: "reader", hum: seat(t, e, tid, rbac.Visitor)},
		agent:  docLockViewer{name: "agent", bearer: e.uploadToken(tid, b)}}
	r.sql(t, `UPDATE tenants SET doc_locales = '{fi,sv}' WHERE tenant_id = $1`, tid)
	d := r.want(t, r.editor, 200, http.MethodPost, "", map[string]any{"title": "Guide"})
	r.src = dtStr(d, "id")
	r.want(t, r.editor, 200, http.MethodPost, "/"+r.src+"/items", map[string]any{"rev": 1, "where": "child", "title": "Start", "body": "hello"})
	return r
}

func (r *trRig) sql(t *testing.T, q string, args ...any) {
	t.Helper()
	trSQL(t, r.e, r.tid, q, args...)
}

// trSQL runs one statement in tid's scope.
func trSQL(t *testing.T, e *env, tid, q string, args ...any) {
	t.Helper()
	ctx := context.Background()
	tx, err := e.st.(*store.Postgres).Pool().Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	if _, err := tx.Exec(ctx, `SELECT set_config('app.tenant_id', $1, true)`, tid); err != nil {
		t.Fatal(err)
	}
	tag, err := tx.Exec(ctx, q, args...)
	if err != nil || tag.RowsAffected() == 0 {
		t.Fatalf("%s: %v, %d rows", q, err, tag.RowsAffected())
	}
	if err := tx.Commit(ctx); err != nil {
		t.Fatal(err)
	}
}

// want calls path under the doctree API as v and fails unless it answers code.
func (r *trRig) want(t *testing.T, v docLockViewer, code int, method, path string, body any) map[string]any {
	t.Helper()
	got, out := v.do(t, r.e, r.tid, method, docTreeAPI+path, body)
	if got != code {
		t.Fatalf("%s: %s %s: %d %v, want %d", v.name, method, path, got, out, code)
	}
	return out
}

func (r *trRig) refused(t *testing.T, v docLockViewer, code int, token, method, path string, body any) {
	t.Helper()
	if out := r.want(t, v, code, method, path, body); dtStr(out, "error") != token {
		t.Fatalf("%s: %s %s: %v, want %s", v.name, method, path, out, token)
	}
}

// draft makes the fi draft (made by gct) with one Finnish section, and
// returns its document id.
func (r *trRig) draft(t *testing.T) string {
	t.Helper()
	out := r.want(t, r.agent, 201, http.MethodPost, "/"+r.src+"/translations", map[string]any{"lang": "fi", "made_by": "gct"})
	id := dtStr(out, "doc_id")
	if id == "" || dtStr(out, "state") != "draft" || out["machine"] != true {
		t.Fatalf("created %v", out)
	}
	it := dtList(r.want(t, r.agent, 200, http.MethodGet, "/"+id+"/children", nil), "items")[0]
	r.want(t, r.agent, 200, http.MethodPatch, "/"+id+"/items/"+dtStr(it, "id"), map[string]any{"field": "title", "value": "Alku", "rev": dtNum(it, "rev")})
	r.want(t, r.agent, 200, http.MethodPatch, "/"+id, map[string]any{"title": "Opas"})
	return id
}

// check records a check of the translation as it is now.
func (r *trRig) check(t *testing.T, id string) {
	t.Helper()
	root := rootItem(t, r.e, r.tid, docTreeAPI+"/"+id, r.editor.hum)
	itemRev := dtNum(root, "rev")
	for _, it := range dtList(r.want(t, r.editor, 200, http.MethodGet, "/"+id+"/subtree", nil), "items") {
		itemRev = max(itemRev, dtNum(it, "rev"))
	}
	r.want(t, r.agent, 200, http.MethodPatch, "/"+r.src+"/translations/fi", map[string]any{"check_run": "run-1",
		"check_rev": dtNum(r.want(t, r.editor, 200, http.MethodGet, "/"+id, nil), "rev"), "check_item_rev": itemRev})
}

func (r *trRig) publish(t *testing.T, id string) {
	t.Helper()
	r.check(t, id)
	r.want(t, r.agent, 200, http.MethodPatch, "/"+r.src+"/translations/fi", map[string]any{"state": "published"})
}

// trReads are the reads of one document that take ?locale=.
var trReads = []string{"", "/children", "/subtree", "/grid"}

func TestDocTranslationReadFlow(t *testing.T) {
	r := newTrRig(t)
	id := r.draft(t)
	fi := "/" + r.src + "?locale=fi"
	// A draft: its editors get it, a reader the source, and 404 on its id.
	if h := r.want(t, r.editor, 200, http.MethodGet, fi, nil); dtStr(h, "doc_id") != id || dtStr(h, "lang") != "fi" || h["fallback"] != false {
		t.Fatalf("editor's fi head %v", h)
	}
	h := r.want(t, r.reader, 200, http.MethodGet, fi, nil)
	if dtStr(h, "doc_id") != r.src || dtStr(h, "lang") != "en" || h["fallback"] != true || len(dtList(h, "translations")) != 0 {
		t.Fatalf("reader's fi head of a draft %v", h)
	}
	for _, p := range append([]string{"/translations"}, trReads...) {
		r.want(t, r.reader, 404, http.MethodGet, "/"+id+p, nil)
	}
	r.want(t, r.reader, 404, http.MethodGet, "/search?q=Alku&doc="+id, nil)
	if hits := dtList(r.want(t, r.editor, 200, http.MethodGet, "/search?q=Alku", nil), "hits"); len(hits) != 0 {
		t.Fatalf("a search over all documents finds the draft: %v", hits)
	}
	r.publish(t, id)
	h = r.want(t, r.reader, 200, http.MethodGet, fi, nil)
	if dtStr(h, "doc_id") != id || dtStr(h, "source_doc_id") != r.src || dtStr(h, "title") != "Opas" ||
		h["machine"] != true || h["stale"] != false || h["fallback"] != false {
		t.Fatalf("reader's fi head, published %v", h)
	}
	for _, p := range trReads[1:] {
		out := r.want(t, r.reader, 200, http.MethodGet, "/"+r.src+p+"?locale=fi-FI", nil)
		if items := dtList(out, "items"); dtStr(out, "doc") != id || len(items) != 1 || dtStr(items[0], "title") != "Alku" {
			t.Fatalf("%s in fi: %v", p, out)
		}
	}
	// No locale: the source, as before; a source edit makes the fi one stale.
	src := dtList(r.want(t, r.reader, 200, http.MethodGet, "/"+r.src+"/children", nil), "items")[0]
	if dtStr(src, "title") != "Start" {
		t.Fatalf("the source without a locale: %v", src)
	}
	r.want(t, r.editor, 200, http.MethodPatch, "/"+r.src+"/items/"+dtStr(src, "id"), map[string]any{"field": "body", "value": "new", "rev": dtNum(src, "rev")})
	// The second item edit passes the highest item rev the copy recorded.
	r.want(t, r.editor, 200, http.MethodPatch, "/"+r.src+"/items/"+dtStr(src, "id"), map[string]any{"field": "body", "value": "newer", "rev": dtNum(src, "rev") + 1})
	if h = r.want(t, r.reader, 200, http.MethodGet, fi, nil); h["stale"] != true {
		t.Fatalf("after a source edit %v", h)
	}
	r.refused(t, r.reader, 400, "bad_locale", http.MethodGet, "/"+r.src+"?locale=xx", nil)
	// Turned off: the source for everyone, the translation kept for editors.
	r.sql(t, `UPDATE tenants SET doc_locales = '{sv}' WHERE tenant_id = $1`, r.tid)
	if h = r.want(t, r.editor, 200, http.MethodGet, fi, nil); dtStr(h, "doc_id") != r.src || h["fallback"] != true ||
		len(dtList(h, "translations")) != 1 || dtList(h, "translations")[0]["on"] != false {
		t.Fatalf("editor's head with fi off %v", h)
	}
	r.want(t, r.reader, 404, http.MethodGet, "/"+id, nil)
}

func TestDocTranslationListOnce(t *testing.T) {
	r := newTrRig(t)
	id := r.draft(t)
	titles := func(v docLockViewer, q string) (string, string) {
		docs := dtList(r.want(t, v, 200, http.MethodGet, q, nil), "docs")
		nodes := dtList(r.want(t, v, 200, http.MethodGet, "/nodes"+q, nil), "nodes")
		if len(docs) != 1 || dtStr(docs[0], "id") != r.src || len(nodes) != 1 || dtStr(nodes[0], "doc") != r.src {
			t.Fatalf("%s %q: docs %v nodes %v, want the source once in each", v.name, q, docs, nodes)
		}
		return dtStr(docs[0], "title"), dtStr(nodes[0], "title")
	}
	expect := func(v docLockViewer, q, want string) {
		t.Helper()
		if l, n := titles(v, q); l != want || n != want {
			t.Fatalf("%s %q: list %q, nodes %q, want %q", v.name, q, l, n, want)
		}
	}
	expect(r.reader, "", "Guide")
	expect(r.reader, "?locale=fi", "Guide") // a draft
	expect(r.editor, "?locale=fi", "Opas")
	r.publish(t, id)
	expect(r.reader, "?locale=fi", "Opas")
	expect(r.reader, "?locale=sv", "Guide")
}

// TestDocTranslationSourceDenied: a reader denied the source gets 404 on its
// published translation, by its id and by ?locale=. The CONTROL before each
// denial is the same read answering 200.
func TestDocTranslationSourceDenied(t *testing.T) {
	rules := func(r *trRig, t *testing.T, subject string) {
		r.sql(t, `UPDATE workspace_doc_namespace SET rules = jsonb_build_object('readers',
			jsonb_build_object('mode', 'allowlist', 'subjects', jsonb_build_array($2::text))) WHERE tenant_id = $1`, r.tid, subject)
	}
	for name, deny := range map[string]func(*trRig, *testing.T){
		"doc ACL": func(r *trRig, t *testing.T) {
			r.sql(t, `INSERT INTO workspace_doc_acl (tenant_id, node_id, subject, action, effect)
				SELECT tenant_id, id, 'role:visitor', 'read', 'deny' FROM workspace_doc_node WHERE tenant_id = $1 AND kind = 'root'`, r.tid)
		},
		"namespace readers": func(r *trRig, t *testing.T) { rules(r, t, "role:admin") },
		"restricted_to_human": func(r *trRig, t *testing.T) {
			r.want(t, r.editor, 200, http.MethodPut, "/"+r.src+"/lock", map[string]any{"restricted": true})
		},
	} {
		t.Run(name, func(t *testing.T) {
			r := newTrRig(t)
			id := r.draft(t)
			r.publish(t, id)
			reads := []string{"/" + id + "/translations", "/" + r.src + "/translations"}
			for _, p := range trReads {
				reads = append(reads, "/"+id+p, "/"+r.src+p+"?locale=fi")
			}
			for _, p := range reads {
				r.want(t, r.reader, 200, http.MethodGet, p, nil)
			}
			deny(r, t)
			for _, p := range reads {
				r.want(t, r.reader, 404, http.MethodGet, p, nil)
				r.want(t, r.editor, 200, http.MethodGet, p, nil)
			}
			if name == "namespace readers" {
				r.want(t, r.agent, 404, http.MethodPatch, "/"+r.src+"/translations/fi", map[string]any{"state": "draft"})
				rules(r, t, "user:"+r.reader.hum)
				r.want(t, r.reader, 200, http.MethodGet, "/"+id, nil)
			}
		})
	}
}

func TestDocTranslationRefusals(t *testing.T) {
	r := newTrRig(t)
	tr := "/" + r.src + "/translations"
	r.refused(t, r.editor, 400, "locale_not_on", http.MethodPost, tr, map[string]any{"lang": "et"})
	r.refused(t, r.editor, 400, "bad_locale", http.MethodPost, tr, map[string]any{"lang": "en"})
	r.refused(t, r.editor, 400, "bad_locale", http.MethodPost, tr, map[string]any{"lang": "xx"})
	r.refused(t, r.editor, 400, "bad_request", http.MethodPost, tr, map[string]any{"lang": "fi", "made_by": "robot"})
	r.refused(t, r.agent, 403, "confirm_needs_human", http.MethodPost, tr, map[string]any{"lang": "fi", "made_by": "human"})
	r.want(t, r.reader, 403, http.MethodPost, tr, map[string]any{"lang": "fi"})
	r.want(t, r.editor, 404, http.MethodPatch, tr+"/fi", map[string]any{"state": "draft"})
	id := r.draft(t)
	r.refused(t, r.editor, 409, "translation_exists", http.MethodPost, tr, map[string]any{"lang": "fi"})
	// Publish: no check, then a check the text moved past, then a fresh one.
	pub := map[string]any{"state": "published"}
	r.refused(t, r.editor, 409, "check_stale", http.MethodPatch, tr+"/fi", pub)
	r.check(t, id)
	r.want(t, r.editor, 200, http.MethodPatch, "/"+id, map[string]any{"title": "Opas 2"})
	r.refused(t, r.editor, 409, "check_stale", http.MethodPatch, tr+"/fi", pub)
	r.publish(t, id)
	// Confirm: a person's only; it takes the machine mark off, false puts it back.
	r.refused(t, r.agent, 403, "confirm_needs_human", http.MethodPatch, tr+"/fi", map[string]any{"confirm": true})
	if out := r.want(t, r.editor, 200, http.MethodPatch, tr+"/fi", map[string]any{"confirm": true}); out["confirmed"] != true || out["machine"] != false {
		t.Fatalf("confirmed %v", out)
	}
	if out := r.want(t, r.agent, 200, http.MethodPatch, tr+"/fi", map[string]any{"confirm": false}); out["machine"] != true {
		t.Fatalf("confirm cleared %v", out)
	}
	for _, body := range []map[string]any{{}, {"check_run": "x"}, {"state": "draft", "confirm": true}, {"state": "gone"}} {
		r.refused(t, r.editor, 400, "bad_request", http.MethodPatch, tr+"/fi", body)
	}
	r.want(t, r.reader, 403, http.MethodDelete, tr+"/fi", nil)
	r.refused(t, r.editor, 422, "refused", http.MethodPut, "/"+id+"/lock", map[string]any{"restricted": true})
	r.want(t, r.editor, 200, http.MethodDelete, tr+"/fi", nil)
	r.want(t, r.editor, 404, http.MethodGet, "/"+id, nil)
	r.want(t, r.editor, 200, http.MethodGet, "/"+r.src, nil)
	// A person's own translation carries no mark.
	if out := r.want(t, r.editor, 201, http.MethodPost, tr, map[string]any{"lang": "sv"}); dtStr(out, "made_by") != "human" || out["machine"] != false {
		t.Fatalf("a person's translation %v", out)
	}
	// Another workspace's admin finds neither the source nor the translation.
	other, _ := r.e.tenant()
	if code, out := call(t, r.e, other, http.MethodGet, docTreeAPI+tr, seat(t, r.e, other, rbac.Admin), nil); code != 404 {
		t.Fatalf("another workspace: %d %v", code, out)
	}
}

// TestDocTranslationPromptGuard: the translation of a /prompts/sys document
// is written by the workspace's admins only, as its source.
func TestDocTranslationPromptGuard(t *testing.T) {
	r := newTrRig(t)
	folder := func(parent, name string) string {
		return dtStr(r.want(t, r.editor, 201, http.MethodPost, "/folders", map[string]any{"parent": parent, "name": name}), "id")
	}
	r.src = dtStr(r.want(t, r.editor, 200, http.MethodPost, "", map[string]any{"title": "Seed", "parent": folder(folder("", "prompts"), "sys")}), "id")
	tr := "/" + r.src + "/translations"
	r.refused(t, r.agent, 403, "prompt_docs_admin_only", http.MethodPost, tr, map[string]any{"lang": "fi", "made_by": "gct"})
	id := dtStr(r.want(t, r.editor, 201, http.MethodPost, tr, map[string]any{"lang": "fi", "made_by": "gct"}), "doc_id")
	r.refused(t, r.agent, 403, "prompt_docs_admin_only", http.MethodPatch, "/"+id, map[string]any{"title": "x"})
	r.want(t, r.agent, 404, http.MethodGet, "/"+id, nil) // a draft, and it is no editor here
	r.want(t, r.editor, 200, http.MethodPatch, "/"+id, map[string]any{"title": "Siemen"})
}

// TestDocTranslationPictures: a translation shows its source's images.
func TestDocTranslationPictures(t *testing.T) {
	r := newTrRig(t)
	img := pngOf(t, 7)
	path := docTreeAPI + "/" + r.src + "/images"
	if code, body, _ := rawCall(t, r.e, r.tid, http.MethodPost, path, r.editor.hum, "image/png", img); code != 200 {
		t.Fatalf("image put %d %s", code, body)
	}
	id := r.draft(t)
	r.publish(t, id)
	name := "/images/" + shaHex(img) + ".png"
	for _, p := range []string{"/" + r.src + name, "/" + r.src + name + "?locale=fi", "/" + id + name} {
		if code, got, _ := rawCall(t, r.e, r.tid, http.MethodGet, docTreeAPI+p, r.reader.hum, "", nil); code != 200 || !bytes.Equal(got, img) {
			t.Fatalf("GET %s: %d, %d bytes", p, code, len(got))
		}
	}
	asset := "/assets/guide.assets/01-map.png"
	if code, body, _ := rawCall(t, r.e, r.tid, http.MethodPut, docTreeAPI+"/"+r.src+asset, r.editor.hum, "image/png", img); code != 200 {
		t.Fatalf("asset put %d %s", code, body)
	}
	for _, p := range []string{"/" + r.src + asset + "?locale=fi", "/" + id + asset} {
		if code, got, _ := rawCall(t, r.e, r.tid, http.MethodGet, docTreeAPI+p, r.reader.hum, "", nil); code != 200 || !bytes.Equal(got, img) {
			t.Fatalf("GET %s: %d, %d bytes", p, code, len(got))
		}
	}
}
