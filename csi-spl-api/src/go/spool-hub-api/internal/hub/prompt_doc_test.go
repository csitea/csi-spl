package hub_test

import (
	"context"
	"net/http"
	"net/url"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 204 row QL-2 (SPL-7651): GET /v1/workspace/doctree/{doc}/prompt, the
// preview door of readPromptDoc (prompt_doc.go), on testkit Postgres; the
// memory store answers workspace_doc_tree_off (TestPromptDocOffOnMemory and
// prompt_doc_internal_test.go).
//
// RED CONTROLS (commit body):
//   - readPromptDoc on the human-marked request context (r.Context() after
//     docTreeCaller, i.e. WithHuman on the read): the owner's locked doc reads
//     200 -> TestPromptDocLocked fails ("owner: 200").
//   - drop "d.tenant_id = $4" from store.wsDocHeadSQL: the doc shared to the
//     other workspace reads -> TestPromptDocCrossTenant "cluster-shared" fails.
//   - promptDocItems' item rev / content_sha not taken from the Prompt item:
//     TestPromptDocTextEditProvenance fails.
//
//	go test ./internal/hub -run PromptDoc -v   (SPOOL_TEST_PG_DSN)

// promptPath is the route for doc (a uuid or a link, URL-escaped).
func promptPath(doc string) string { return docTreeAPI + "/" + url.PathEscape(doc) + "/prompt" }

// fence is text in one fenced code block.
func fence(text string) string { return "```\n" + text + "\n```" }

// pdDoc is one document made by as: a Notes section and, when prompt is not
// "-", a Prompt section with that body.
type pdDoc struct {
	id, item string
	rev      int64
}

func mkPromptDoc(t *testing.T, e *env, tid, as, title, prompt string, restricted bool) pdDoc {
	t.Helper()
	d := mustCall(t, e, tid, http.MethodPost, docTreeAPI, as, map[string]any{"title": title, "restricted": restricted}, 200)
	doc := pdDoc{id: dtStr(d, "id"), rev: dtNum(d, "rev")}
	n := mustCall(t, e, tid, http.MethodPost, docTreeAPI+"/"+doc.id+"/items", as,
		map[string]any{"rev": doc.rev, "anchor": "", "where": "child", "title": "Notes", "body": "never sent " + fence("notes")}, 200)
	doc.rev = dtNum(n, "rev")
	if prompt == "-" {
		return doc
	}
	p := mustCall(t, e, tid, http.MethodPost, docTreeAPI+"/"+doc.id+"/items", as,
		map[string]any{"rev": doc.rev, "anchor": "", "where": "child", "title": "Prompt", "body": prompt}, 200)
	doc.item, doc.rev = dtStr(p, "item"), dtNum(p, "rev")
	return doc
}

// TestPromptDocRead: 200 with the block's text and its provenance, no-store;
// every link form reads the same doc; prose and Notes never in the text.
func TestPromptDocRead(t *testing.T) {
	e, tid, as := docTreeEnv(t)
	d := mkPromptDoc(t, e, tid, as, "Daily digest", "Intro prose.\n\n"+fence("Summarise the day."), false)
	out := mustCall(t, e, tid, http.MethodGet, promptPath(d.id), as, nil, 200)
	if dtStr(out, "doc") != d.id || dtStr(out, "title") != "Daily digest" || dtStr(out, "text") != "Summarise the day." ||
		dtStr(out, "item_id") != d.item || dtNum(out, "rev") != d.rev || dtNum(out, "item_rev") < 1 ||
		len(dtStr(out, "content_sha")) != 12 || dtNum(out, "chars") != 18 || dtNum(out, "bytes") != 18 {
		t.Fatalf("prompt read = %v (doc %s item %s rev %d)", out, d.id, d.item, d.rev)
	}
	for _, link := range []string{strings.ToUpper(d.id), "https://h.example.com/workspace/docs?doc=" + d.id + "&view=doc#ws-doc-x",
		"/fi/workspace/docs?view=grid&doc=" + d.id} {
		if got := mustCall(t, e, tid, http.MethodGet, promptPath(link), as, nil, 200); dtStr(got, "content_sha") != dtStr(out, "content_sha") {
			t.Errorf("link %q reads %v", link, got)
		}
	}
	req, _ := http.NewRequest(http.MethodGet, e.url(tid)+promptPath(d.id), nil)
	req.Header.Set(memberHeader, as)
	if resp, err := e.client.Do(req); err != nil || resp.Header.Get("Cache-Control") != "no-store" {
		t.Fatalf("Cache-Control: %v %v", resp, err)
	} else {
		resp.Body.Close()
	}
}

// TestPromptDocTextEditProvenance (W4): a text-only edit of the Prompt item
// keeps workspace_doc.rev and changes item_rev and content_sha; a rename
// (a structural op) resolves with the new title.
func TestPromptDocTextEditProvenance(t *testing.T) {
	e, tid, as := docTreeEnv(t)
	d := mkPromptDoc(t, e, tid, as, "Loop prompt", fence("Say hi."), false)
	before := mustCall(t, e, tid, http.MethodGet, promptPath(d.id), as, nil, 200)
	mustCall(t, e, tid, http.MethodPatch, docTreeAPI+"/"+d.id+"/items/"+d.item, as,
		map[string]any{"field": "body", "value": fence("Say hi!"), "rev": dtNum(before, "item_rev")}, 200)
	after := mustCall(t, e, tid, http.MethodGet, promptPath(d.id), as, nil, 200)
	if dtNum(after, "rev") != dtNum(before, "rev") || dtNum(after, "item_rev") == dtNum(before, "item_rev") ||
		dtStr(after, "content_sha") == dtStr(before, "content_sha") || dtStr(after, "text") != "Say hi!" {
		t.Fatalf("W4: before %v, after %v: want the same rev, a new item_rev and content_sha", before, after)
	}
	mustCall(t, e, tid, http.MethodPatch, docTreeAPI+"/"+d.id, as, map[string]any{"title": "Renamed prompt", "rev": dtNum(after, "rev")}, 200)
	if got := mustCall(t, e, tid, http.MethodGet, promptPath(d.id), as, nil, 200); dtStr(got, "title") != "Renamed prompt" || dtStr(got, "text") != "Say hi!" {
		t.Fatalf("renamed doc reads %v", got)
	}
	t.Logf("W4: rev %d kept; item_rev %d -> %d; content_sha %s -> %s", dtNum(before, "rev"),
		dtNum(before, "item_rev"), dtNum(after, "item_rev"), dtStr(before, "content_sha"), dtStr(after, "content_sha"))
}

// TestPromptDocRefusals: spec 204 section 2.5, each with its token.
func TestPromptDocRefusals(t *testing.T) {
	e, tid, as := docTreeEnv(t)
	ok := mkPromptDoc(t, e, tid, as, "ok", fence("12345678"), false)
	cases := []struct {
		name, path string
		code       int
		token      string
	}{
		{"no Prompt heading", promptPath(mkPromptDoc(t, e, tid, as, "bare", "-", false).id), 422, "prompt_missing_heading"},
		{"empty block", promptPath(mkPromptDoc(t, e, tid, as, "empty", fence("  "), false).id), 422, "prompt_empty"},
		{"two blocks", promptPath(mkPromptDoc(t, e, tid, as, "two", fence("a")+"\n\n"+fence("b"), false).id), 422, "prompt_multiple_blocks"},
		{"over max_chars", promptPath(ok.id) + "?max_chars=7", 422, "prompt_too_long"},
		{"max_chars at the text", promptPath(ok.id) + "?max_chars=8", 200, ""},
		{"max_chars 0", promptPath(ok.id) + "?max_chars=0", 400, "bad_query"},
		{"max_chars over 20000", promptPath(ok.id) + "?max_chars=20001", 400, "bad_query"},
		{"short id", promptPath(ok.id[:8]), 400, "prompt_doc_invalid_link"},
		{"topic link", promptPath("/t/" + ok.id), 400, "prompt_doc_invalid_link"},
		{"repo docs", promptPath(ok.id) + "?fs=repo", 400, "prompt_doc_invalid_link"},
		{"never existed", promptPath(uuidV4()), 404, "prompt_doc_not_found"},
	}
	for _, c := range cases {
		code, out := call(t, e, tid, http.MethodGet, c.path, as, nil)
		if code != c.code || dtStr(out, "error") != c.token {
			t.Errorf("%s: %d %v, want %d %s", c.name, code, out, c.code, c.token)
		}
	}
}

// TestPromptDocTooLarge: a document over DocTreeMaxItems is 413
// prompt_doc_too_large, never read whole.
func TestPromptDocTooLarge(t *testing.T) {
	e, tid, as := docTreeEnv(t)
	d := mkPromptDoc(t, e, tid, as, "big", fence("x"), false)
	h := mustCall(t, e, tid, http.MethodGet, docTreeAPI+"/"+d.id, as, nil, 200)
	bulk(t, e, tid, d.id, dtStr(h, "root"), hub.DocTreeMaxItems)
	if code, out := call(t, e, tid, http.MethodGet, promptPath(d.id), as, nil); code != 413 || dtStr(out, "error") != "prompt_doc_too_large" {
		t.Fatalf("%d items: %d %v, want 413 prompt_doc_too_large", hub.DocTreeMaxItems+3, code, out)
	}
}

// TestPromptDocWho: docs.read opens it (a member, an agent token); a role
// without docs.read is 403.
func TestPromptDocWho(t *testing.T) {
	e, tid, as := docTreeEnv(t)
	d := mkPromptDoc(t, e, tid, as, "who", fence("go"), false)
	b := e.box(tid, "box-pd", "CLE-07")
	e.pin(tid, b)
	agent := docLockViewer{name: "agent", bearer: e.uploadToken(tid, b)}
	if code, out := agent.do(t, e, tid, http.MethodGet, promptPath(d.id), nil); code != 200 || dtStr(out, "text") != "go" {
		t.Fatalf("agent token: %d %v", code, out)
	}
	acct := seat(t, e, tid, rbac.InternalAccountant)
	if code, out := call(t, e, tid, http.MethodGet, promptPath(d.id), acct, nil); code != 403 || dtStr(out, "text") != "" {
		t.Fatalf("internal_accountant (no docs.read): %d %v, want 403", code, out)
	}
}

// TestPromptDocLocked: a doc locked to its owner is 403
// prompt_doc_restricted to the owner and 404 prompt_doc_not_found to another
// admin, an act-as clone of the owner and an agent; none gets the text.
func TestPromptDocLocked(t *testing.T) {
	r := newDocLockRig(t)
	owner := r.viewers[0].hum
	d := mkPromptDoc(t, r.e, r.tid, owner, "Locked", fence("secret prompt"), true)
	for _, v := range r.viewers {
		code, out := v.do(t, r.e, r.tid, http.MethodGet, promptPath(d.id), nil)
		want, token := 404, "prompt_doc_not_found"
		if v.sees {
			want, token = 403, "prompt_doc_restricted"
		}
		if code != want || dtStr(out, "error") != token || dtStr(out, "text") != "" {
			t.Errorf("%s: %d %v, want %d %s", v.name, code, out, want, token)
		}
	}
	open := mkPromptDoc(t, r.e, r.tid, owner, "Open", fence("open prompt"), false)
	for _, v := range r.viewers { // CONTROL: each of them reads an open doc
		if code, out := v.do(t, r.e, r.tid, http.MethodGet, promptPath(open.id), nil); code != 200 {
			t.Errorf("CONTROL %s open doc: %d %v", v.name, code, out)
		}
	}
}

// plantPromptShare plants a share_read policy (as store's T002a probe, own
// names) that lets tenant `to` read doc through RLS, and drops it at the end.
func plantPromptShare(t *testing.T, pg *store.Postgres, doc, to string) {
	t.Helper()
	ctx := context.Background()
	drop := func() {
		for _, q := range []string{`DROP POLICY IF EXISTS ql2_share_read ON workspace_doc`,
			`DROP POLICY IF EXISTS ql2_share_read ON workspace_doc_item`, `DROP TABLE IF EXISTS ql2_share_probe`} {
			if _, err := pg.Pool().Exec(ctx, q); err != nil {
				t.Errorf("%s: %v", q, err)
			}
		}
	}
	drop()
	t.Cleanup(drop)
	using := `(SELECT s.doc_id FROM ql2_share_probe s WHERE s.to_tenant = NULLIF(current_setting('app.tenant_id', true), ''))`
	for _, q := range []string{`CREATE TABLE ql2_share_probe (doc_id uuid NOT NULL, to_tenant text NOT NULL)`,
		`CREATE POLICY ql2_share_read ON workspace_doc FOR SELECT USING (id = ANY (ARRAY` + using + `))`,
		`CREATE POLICY ql2_share_read ON workspace_doc_item FOR SELECT USING (doc_id = ANY (ARRAY` + using + `))`} {
		if _, err := pg.Pool().Exec(ctx, q); err != nil {
			t.Fatalf("plant share: %v", err)
		}
	}
	if _, err := pg.Pool().Exec(ctx, `INSERT INTO ql2_share_probe VALUES ($1, $2)`, doc, to); err != nil {
		t.Fatal(err)
	}
}

// TestPromptDocCrossTenant (N2, spec 204 section 2.6.1): a doc of another
// workspace answers exactly what a uuid that never existed answers, 404
// prompt_doc_not_found, to a member, a demo visitor and (with the doc
// shared to that workspace through RLS) a member again; a channel guest is
// stopped at the door with the same 403 for every uuid. CONTROL: the demo
// visitor reads its own workspace's unlocked prompt doc (200).
func TestPromptDocCrossTenant(t *testing.T) {
	e, demo := demoEnv(t)
	pg, ok := e.st.(*store.Postgres)
	if !ok {
		t.Skip("workspace documents need Postgres (SPOOL_TEST_PG_DSN)")
	}
	tid, _ := e.tenant()
	a := mkPromptDoc(t, e, tid, seat(t, e, tid, rbac.Developer), "A's prompt", fence("tenant A text"), false)
	own := mkPromptDoc(t, e, demo, seat(t, e, demo, rbac.Developer), "Demo prompt", fence("demo text"), false)
	member, visitor := seat(t, e, demo, rbac.Developer), seat(t, e, demo, rbac.DemoUser)
	guest, _ := seatIdent(t, e, demo, rbac.ChannelGuest)
	if out := mustCall(t, e, demo, http.MethodGet, promptPath(own.id), visitor, nil, 200); dtStr(out, "text") != "demo text" {
		t.Fatalf("CONTROL demo visitor own doc: %v", out)
	}
	check := func(label string) {
		for _, w := range []struct {
			name, as string
			code     int
			token    string
		}{{"member", member, 404, "prompt_doc_not_found"}, {"demo visitor", visitor, 404, "prompt_doc_not_found"},
			{"channel guest", guest, 403, "forbidden"}} {
			_, ghost := call(t, e, demo, http.MethodGet, promptPath(uuidV4()), w.as, nil)
			code, out := call(t, e, demo, http.MethodGet, promptPath(a.id), w.as, nil)
			if code != w.code || dtStr(out, "error") != w.token || dtStr(out, "text") != "" || dtStr(out, "error") != dtStr(ghost, "error") {
				t.Errorf("%s, %s: %d %v (unknown uuid: %v), want %d %s", label, w.name, code, out, ghost, w.code, w.token)
			}
		}
	}
	check("foreign doc")
	plantPromptShare(t, pg, a.id, demo)
	check("cluster-shared doc")
	other, _ := e.tenant()
	if code, out := call(t, e, other, http.MethodGet, promptPath(a.id), seat(t, e, other, rbac.DemoUser), nil); code != 403 {
		t.Errorf("demo_user outside the demo workspace: %d %v, want 403", code, out)
	}
}

// TestPromptDocOffOnMemory: the memory store has no tree: 404 off.
func TestPromptDocOffOnMemory(t *testing.T) {
	mem := store.NewMemory()
	e := rbacEnv(t, func(o *hub.Options) { o.Store = mem })
	e.st = mem
	tid, _ := e.tenant()
	code, out := call(t, e, tid, http.MethodGet, promptPath(uuidV4()), seat(t, e, tid, rbac.Developer), nil)
	if code != 404 || dtStr(out, "error") != "workspace_doc_tree_off" {
		t.Fatalf("memory store: %d %v, want 404 workspace_doc_tree_off", code, out)
	}
}
