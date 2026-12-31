package store

import (
	"context"
	"encoding/json"
	"errors"
	"testing"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// Spec 202 row L1 (SPL-8868): the translation store on testkit Postgres
// (rdb 0410). The four guards of the row each carry their red control in the
// same test: the guard is dropped inside a transaction that is rolled back,
// and the write it refused must then go through.
//
//	composite tenant FK   TestDocTranslationTenantFK
//	trigger _no_chain     TestDocTranslationNoChain
//	trigger _drop_doc     TestDocTranslationSourceDeleteCascade
//	doc_locales CHECK     TestDocLocalesCheck

// trSource is a source document of tenant with two sections, the first
// with one child, and fi and sv turned on for the workspace.
func trSource(t *testing.T, pg *Postgres, tenant string) string {
	t.Helper()
	ctx := context.Background()
	doc, root, err := pg.DocCreate(ctx, tenant, "Guide", "how to", "t")
	if err != nil {
		t.Fatal(err)
	}
	r, err := pg.DocItemAdd(ctx, tenant, DocItemAddReq{DocID: doc, Anchor: root, Where: DocChild,
		Title: "Start", Body: "make deploy", Attrs: `{"kind":"code","src":"make deploy","lang":"sh"}`, Actor: "t"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := pg.DocItemAdd(ctx, tenant, DocItemAddReq{DocID: doc, Anchor: r.ItemID, Where: DocChild, Title: "Child", Actor: "t"}); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.DocItemAdd(ctx, tenant, DocItemAddReq{DocID: doc, Anchor: r.ItemID, Where: DocSibling, Title: "End", Actor: "t"}); err != nil {
		t.Fatal(err)
	}
	trExec(t, pg, tenant, `UPDATE tenants SET doc_locales = '{fi,sv}' WHERE tenant_id = $1`, tenant)
	return doc
}

// trExec runs one statement in tenant's scope.
func trExec(t *testing.T, pg *Postgres, tenant, sql string, args ...any) {
	t.Helper()
	if err := pg.inTenant(context.Background(), tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(context.Background(), sql, args...)
		return err
	}); err != nil {
		t.Fatalf("%s: %v", sql, err)
	}
}

// trControl runs ddl (the guard dropped) and then write in tenant's scope,
// in one transaction that is always rolled back, and returns write's error
// with check's error if check (nil = none) fails afterwards.
func trControl(t *testing.T, pg *Postgres, tenant, ddl string, write func(pgx.Tx) error) error {
	t.Helper()
	ctx := context.Background()
	tx, err := pg.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if _, err := tx.Exec(ctx, `SET LOCAL lock_timeout = '10s'`); err != nil {
		t.Fatal(err)
	}
	if ddl != "" {
		if _, err := tx.Exec(ctx, ddl); err != nil {
			t.Fatalf("control ddl %q: %v", ddl, err)
		}
	}
	if _, err := tx.Exec(ctx, pgScopeTenant, tenant); err != nil {
		t.Fatal(err)
	}
	return write(tx)
}

func trCode(err error) string {
	var pe *pgconn.PgError
	if errors.As(err, &pe) {
		return pe.Code
	}
	return ""
}

func trCount(t *testing.T, pg *Postgres, tenant, sql string, args ...any) int {
	t.Helper()
	var n int
	if err := pg.queryRowTenant(context.Background(), tenant, sql, args, &n); err != nil {
		t.Fatalf("%s: %v", sql, err)
	}
	return n
}

func TestDocTranslationCreateAndRead(t *testing.T) {
	pg, tid := wsDocPG(t)
	ctx := context.Background()
	src := trSource(t, pg, tid)
	tr, err := pg.DocTranslationCreate(ctx, tid, DocTranslationNew{Source: src, Lang: "fi", MadeBy: "gct", Actor: "t"})
	if err != nil {
		t.Fatal(err)
	}
	if tr.SourceDocID != src || tr.Lang != "fi" || tr.State != "draft" || tr.MadeBy != "gct" || tr.DocID == src {
		t.Fatalf("created %+v", tr)
	}
	var srcRev, srcItemRev int64
	if err := pg.queryRowTenant(ctx, tid, trItemRevs, []any{src}, &srcRev, &srcItemRev); err != nil {
		t.Fatal(err)
	}
	if tr.SourceRev != srcRev || tr.SourceItemRev != srcItemRev {
		t.Errorf("source revs %d/%d, want %d/%d", tr.SourceRev, tr.SourceItemRev, srcRev, srcItemRev)
	}
	// Same structure, empty text, every item maps to its source item.
	srcItems, err := pg.DocSubtree(ctx, tid, src, "")
	if err != nil {
		t.Fatal(err)
	}
	got, err := pg.DocSubtree(ctx, tid, tr.DocID, "")
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != len(srcItems) || len(got) != 4 {
		t.Fatalf("translation has %d items, source %d (want 4)", len(got), len(srcItems))
	}
	for i, it := range got {
		var a map[string]any
		if err := json.Unmarshal(it.Attrs, &a); err != nil {
			t.Fatal(err)
		}
		if a["translation_of"] != srcItems[i].ID || it.Outline != srcItems[i].Outline || it.Title != "" || it.Body != "" {
			t.Errorf("item %d: outline %q attrs %s title %q body %q; source %s %q", i, it.Outline, it.Attrs, it.Title, it.Body, srcItems[i].ID, srcItems[i].Outline)
		}
		if i == 1 && a["src"] != "make deploy" {
			t.Errorf("code section attrs not copied: %s", it.Attrs)
		}
	}
	// No tree node (spec 202 section 3.1 rule 1).
	if n := trCount(t, pg, tid, `SELECT count(*) FROM workspace_doc_node WHERE doc_id = $1`, tr.DocID); n != 0 {
		t.Errorf("translation has %d tree nodes, want 0", n)
	}
	list, err := pg.DocTranslations(ctx, tid, src)
	if err != nil || len(list) != 1 || list[0].DocID != tr.DocID {
		t.Fatalf("list %+v %v", list, err)
	}
	if g, err := pg.DocTranslationGet(ctx, tid, src, "fi"); err != nil || g.DocID != tr.DocID {
		t.Fatalf("get %+v %v", g, err)
	}
	if g, err := pg.DocTranslationByDoc(ctx, tid, tr.DocID); err != nil || g.SourceDocID != src {
		t.Fatalf("by doc %+v %v", g, err)
	}
	if _, err := pg.DocTranslationByDoc(ctx, tid, src); !errors.Is(err, ErrDocTranslationNotFound) {
		t.Errorf("by doc of the source: %v, want not found", err)
	}
	// Another workspace sees none of it.
	other := newTenant(t, pg)
	if l, err := pg.DocTranslations(ctx, other, src); err != nil || len(l) != 0 {
		t.Errorf("tenant b lists %d of tenant a's translations (%v)", len(l), err)
	}
	if locs, err := pg.DocLocales(ctx, tid); err != nil || len(locs) != 2 || locs[0] != "fi" || locs[1] != "sv" {
		t.Errorf("DocLocales %v %v", locs, err)
	}
}

func TestDocTranslationRefusals(t *testing.T) {
	pg, tid := wsDocPG(t)
	ctx := context.Background()
	src := trSource(t, pg, tid)
	cases := []struct {
		name string
		n    DocTranslationNew
		want error
	}{
		{"not turned on", DocTranslationNew{Source: src, Lang: "bg", MadeBy: "gct"}, ErrDocLocaleNotOn},
		{"the source's own language", DocTranslationNew{Source: src, Lang: "en", MadeBy: "gct"}, ErrDocTranslationLocale},
		{"outside the 19", DocTranslationNew{Source: src, Lang: "xx", MadeBy: "gct"}, ErrDocTranslationLocale},
		{"bad made_by", DocTranslationNew{Source: src, Lang: "fi", MadeBy: "robot"}, ErrDocTranslationField},
		{"no such source", DocTranslationNew{Source: "00000000-0000-4000-8000-000000000000", Lang: "fi", MadeBy: "gct"}, ErrDocNotFound},
	}
	for _, c := range cases {
		if _, err := pg.DocTranslationCreate(ctx, tid, c.n); !errors.Is(err, c.want) {
			t.Errorf("%s: %v, want %v", c.name, err, c.want)
		}
	}
	// A source in Finnish: fi is its own language, en may be translated to
	// once turned on.
	trExec(t, pg, tid, `UPDATE workspace_doc SET lang = 'fi' WHERE id = $1`, src)
	if _, err := pg.DocTranslationCreate(ctx, tid, DocTranslationNew{Source: src, Lang: "fi", MadeBy: "gct"}); !errors.Is(err, ErrDocTranslationLocale) {
		t.Errorf("fi of a Finnish source: %v, want bad locale", err)
	}
	trExec(t, pg, tid, `UPDATE workspace_doc SET lang = NULL WHERE id = $1`, src)
	if _, err := pg.DocTranslationCreate(ctx, tid, DocTranslationNew{Source: src, Lang: "fi", MadeBy: "gct"}); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.DocTranslationCreate(ctx, tid, DocTranslationNew{Source: src, Lang: "fi", MadeBy: "human"}); !errors.Is(err, ErrDocTranslationExists) {
		t.Errorf("second fi: %v, want exists", err)
	}
	if n := trCount(t, pg, tid, `SELECT count(*) FROM workspace_doc WHERE tenant_id = $1`, tid); n != 2 {
		t.Errorf("%d documents after the refused second fi, want 2 (its copy rolled back)", n)
	}
}

// TestDocTranslationTenantFK: a tenant-a session cannot insert a row naming
// tenant b's document. Control: with the composite FK replaced by a plain
// one on the doc id (FK checks bypass RLS), the same insert goes through.
func TestDocTranslationTenantFK(t *testing.T) {
	pg, a := wsDocPG(t)
	ctx := context.Background()
	b := newTenant(t, pg)
	own, _, err := pg.DocCreate(ctx, a, "Mine", "", "t")
	if err != nil {
		t.Fatal(err)
	}
	theirs, _, err := pg.DocCreate(ctx, b, "Theirs", "", "t")
	if err != nil {
		t.Fatal(err)
	}
	insert := func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO workspace_doc_translation
			(tenant_id, source_doc_id, lang, doc_id, source_rev, source_item_rev, made_by)
			VALUES ($1, $2, 'fi', $3, 1, 1, 'gct')`, a, theirs, own)
		return err
	}
	if err := trControl(t, pg, a, "", insert); trCode(err) != "23503" {
		t.Fatalf("tenant a naming tenant b's doc: %v, want 23503 foreign_key_violation", err)
	}
	ddl := `ALTER TABLE workspace_doc_translation DROP CONSTRAINT IF EXISTS workspace_doc_translation_source_fk;
		ALTER TABLE workspace_doc_translation ADD FOREIGN KEY (source_doc_id) REFERENCES workspace_doc (id)`
	if err := trControl(t, pg, a, ddl, insert); err != nil {
		t.Fatalf("CONTROL: without the composite FK the insert must go through, got %v", err)
	}
	t.Log("CONTROL composite FK: refused with it (23503), accepted without it")
}

// TestDocTranslationNoChain: a translation of a translation is refused, and
// a source never becomes a translation. Control: without the trigger the
// same insert goes through.
func TestDocTranslationNoChain(t *testing.T) {
	pg, tid := wsDocPG(t)
	ctx := context.Background()
	src := trSource(t, pg, tid)
	tr, err := pg.DocTranslationCreate(ctx, tid, DocTranslationNew{Source: src, Lang: "fi", MadeBy: "gct", Actor: "t"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := pg.DocTranslationCreate(ctx, tid, DocTranslationNew{Source: tr.DocID, Lang: "sv", MadeBy: "gct"}); !errors.Is(err, ErrDocTranslationChain) {
		t.Errorf("sv of the fi translation: %v, want %v", err, ErrDocTranslationChain)
	}
	other, _, err := pg.DocCreate(ctx, tid, "Other", "", "t")
	if err != nil {
		t.Fatal(err)
	}
	insert := func(source, doc string) func(pgx.Tx) error {
		return func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, `INSERT INTO workspace_doc_translation
				(tenant_id, source_doc_id, lang, doc_id, source_rev, source_item_rev, made_by)
				VALUES ($1, $2, 'sv', $3, 1, 1, 'gct')`, tid, source, doc)
			return err
		}
	}
	if err := trControl(t, pg, tid, "", insert(tr.DocID, other)); trCode(err) != "23514" {
		t.Errorf("a translation as a source: %v, want 23514", err)
	}
	if err := trControl(t, pg, tid, "", insert(other, src)); trCode(err) != "23514" {
		t.Errorf("a source as a translation: %v, want 23514", err)
	}
	drop := `DROP TRIGGER IF EXISTS workspace_doc_translation_no_chain ON workspace_doc_translation`
	if err := trControl(t, pg, tid, drop, insert(tr.DocID, other)); err != nil {
		t.Fatalf("CONTROL: without the trigger the chain insert must go through, got %v", err)
	}
	t.Log("CONTROL trigger _no_chain: refused with it (23514), accepted without it")
}

// TestDocTranslationSourceDeleteCascade: deleting the source deletes its
// translations, row and document. Control: without the _drop_doc trigger
// the row goes (the FK cascade) and the translation's document is left.
func TestDocTranslationSourceDeleteCascade(t *testing.T) {
	pg, tid := wsDocPG(t)
	ctx := context.Background()
	src := trSource(t, pg, tid)
	tr, err := pg.DocTranslationCreate(ctx, tid, DocTranslationNew{Source: src, Lang: "fi", MadeBy: "gct", Actor: "t"})
	if err != nil {
		t.Fatal(err)
	}
	orphan := func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `DELETE FROM workspace_doc WHERE id = $1`, src); err != nil {
			return err
		}
		var n int
		if err := tx.QueryRow(ctx, `SELECT count(*) FROM workspace_doc WHERE id = $1`, tr.DocID).Scan(&n); err != nil {
			return err
		}
		if n != 1 {
			return errors.New("the translation's document went without the trigger")
		}
		return nil
	}
	drop := `DROP TRIGGER IF EXISTS workspace_doc_translation_drop_doc ON workspace_doc_translation`
	if err := trControl(t, pg, tid, drop, orphan); err != nil {
		t.Fatalf("CONTROL: without the trigger the translation's document must stay: %v", err)
	}
	t.Log("CONTROL trigger _drop_doc: without it the source delete leaves the translation's document")

	if _, err := pg.DocDelete(ctx, tid, src, 0); err != nil {
		t.Fatal(err)
	}
	if n := trCount(t, pg, tid, `SELECT count(*) FROM workspace_doc WHERE id = $1`, tr.DocID); n != 0 {
		t.Errorf("translation document left after the source delete: %d", n)
	}
	if n := trCount(t, pg, tid, `SELECT count(*) FROM workspace_doc_translation WHERE source_doc_id = $1`, src); n != 0 {
		t.Errorf("translation rows left after the source delete: %d", n)
	}

	// DocTranslationDelete takes the document; a delete of the document takes the row.
	src2 := trSource(t, pg, tid)
	fi, err := pg.DocTranslationCreate(ctx, tid, DocTranslationNew{Source: src2, Lang: "fi", MadeBy: "gct"})
	if err != nil {
		t.Fatal(err)
	}
	if err := pg.DocTranslationDelete(ctx, tid, src2, "fi"); err != nil {
		t.Fatal(err)
	}
	if n := trCount(t, pg, tid, `SELECT count(*) FROM workspace_doc WHERE id = $1`, fi.DocID); n != 0 {
		t.Errorf("DocTranslationDelete left the document")
	}
	sv, err := pg.DocTranslationCreate(ctx, tid, DocTranslationNew{Source: src2, Lang: "sv", MadeBy: "human"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := pg.DocDelete(ctx, tid, sv.DocID, 0); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.DocTranslationGet(ctx, tid, src2, "sv"); !errors.Is(err, ErrDocTranslationNotFound) {
		t.Errorf("row after its document's delete: %v, want not found", err)
	}
}

// TestDocLocalesCheck: tenants.doc_locales holds only the 19 codes.
// Control: without the CHECK the same update goes through.
func TestDocLocalesCheck(t *testing.T) {
	pg, tid := wsDocPG(t)
	ctx := context.Background()
	if locs, err := pg.DocLocales(ctx, tid); err != nil || len(locs) != 0 {
		t.Fatalf("a new workspace has doc_locales %v (%v), want none", locs, err)
	}
	set := func(v string) func(pgx.Tx) error {
		return func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, `UPDATE tenants SET doc_locales = $2::text[] WHERE tenant_id = $1`, tid, v)
			return err
		}
	}
	for _, bad := range []string{"{fi,xx}", "{fi,NULL}", "{EN}"} {
		if err := trControl(t, pg, tid, "", set(bad)); trCode(err) != "23514" {
			t.Errorf("doc_locales %s: %v, want 23514", bad, err)
		}
	}
	if err := trControl(t, pg, tid, `ALTER TABLE tenants DROP CONSTRAINT IF EXISTS tenants_doc_locales_check`, set("{fi,xx}")); err != nil {
		t.Fatalf("CONTROL: without the CHECK the update must go through, got %v", err)
	}
	t.Log("CONTROL doc_locales CHECK: refused with it (23514), accepted without it")
	trExec(t, pg, tid, `UPDATE tenants SET doc_locales = '{bg,nl}' WHERE tenant_id = $1`, tid)
	if locs, err := pg.DocLocales(ctx, tid); err != nil || len(locs) != 2 || locs[0] != "bg" {
		t.Errorf("DocLocales %v %v", locs, err)
	}
	if _, err := pg.DocLocales(ctx, newTenant(t, pg)+"-gone"); !errors.Is(err, ErrNotFound) {
		t.Errorf("DocLocales of no workspace: %v, want not found", err)
	}
}

// TestDocTranslationStateCheckConfirm: publish needs a check of the current
// text, an edit makes the check stale, confirm needs a person.
func TestDocTranslationStateCheckConfirm(t *testing.T) {
	pg, tid := wsDocPG(t)
	ctx := context.Background()
	src := trSource(t, pg, tid)
	tr, err := pg.DocTranslationCreate(ctx, tid, DocTranslationNew{Source: src, Lang: "fi", MadeBy: "gct", Actor: "t"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := pg.DocTranslationSetState(ctx, tid, src, "fi", "published"); !errors.Is(err, ErrDocTranslationCheckStale) {
		t.Fatalf("publish with no check: %v, want check stale", err)
	}
	revs := func() (int64, int64) {
		var r, ir int64
		if err := pg.queryRowTenant(ctx, tid, trItemRevs, []any{tr.DocID}, &r, &ir); err != nil {
			t.Fatal(err)
		}
		return r, ir
	}
	r, ir := revs()
	if _, err := pg.DocTranslationRecordCheck(ctx, tid, src, "fi", "run-1", r, ir-1); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.DocTranslationSetState(ctx, tid, src, "fi", "published"); !errors.Is(err, ErrDocTranslationCheckStale) {
		t.Errorf("publish after a check of an older item rev: %v, want check stale", err)
	}
	got, err := pg.DocTranslationRecordCheck(ctx, tid, src, "fi", "run-2", r, ir)
	if err != nil || got.CheckRun != "run-2" || got.CheckRev != r || got.CheckItemRev != ir {
		t.Fatalf("record check %+v %v", got, err)
	}
	if got, err = pg.DocTranslationSetState(ctx, tid, src, "fi", "published"); err != nil || got.State != "published" {
		t.Fatalf("publish after a current check: %+v %v", got, err)
	}
	// An edit keeps it published but stales the check for the next publish.
	items, err := pg.DocSubtree(ctx, tid, tr.DocID, "")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := pg.DocItemUpdateField(ctx, tid, tr.DocID, items[1].ID, "title", "Aloitus", items[1].Rev); err != nil {
		t.Fatal(err)
	}
	if got, err = pg.DocTranslationSetState(ctx, tid, src, "fi", "draft"); err != nil || got.State != "draft" {
		t.Fatalf("unpublish %+v %v", got, err)
	}
	if _, err := pg.DocTranslationSetState(ctx, tid, src, "fi", "published"); !errors.Is(err, ErrDocTranslationCheckStale) {
		t.Errorf("publish after an edit since the check: %v, want check stale", err)
	}
	if _, err := pg.DocTranslationSetState(ctx, tid, src, "fi", "gone"); !errors.Is(err, ErrDocTranslationField) {
		t.Errorf("state gone: %v, want field", err)
	}
	if _, err := pg.DocTranslationRecordCheck(ctx, tid, src, "fi", " ", 1, 1); !errors.Is(err, ErrDocTranslationField) {
		t.Errorf("empty run id: %v, want field", err)
	}
	if _, err := pg.DocTranslationSetState(ctx, tid, src, "bg", "draft"); !errors.Is(err, ErrDocTranslationNotFound) {
		t.Errorf("state of no translation: %v, want not found", err)
	}

	// Confirm: an agent (no person on ctx) is refused; a person sets it; off clears it.
	if _, err := pg.DocTranslationConfirm(ctx, tid, src, "fi", true); !errors.Is(err, ErrDocTranslationNeedsHuman) {
		t.Errorf("confirm without a person: %v, want needs human", err)
	}
	got, err = pg.DocTranslationConfirm(WithHuman(ctx, "HUM-7"), tid, src, "fi", true)
	if err != nil || got.ConfirmedBy != "HUM-7" || got.ConfirmedAt == nil {
		t.Fatalf("confirm by HUM-7: %+v %v", got, err)
	}
	got, err = pg.DocTranslationConfirm(ctx, tid, src, "fi", false)
	if err != nil || got.ConfirmedBy != "" || got.ConfirmedAt != nil {
		t.Fatalf("clear confirm: %+v %v", got, err)
	}
}

// trItemRevs is the item number a check sends: the sum of the document's
// item revs, as spl-lang-review-gct.func.sh computes it.
const trItemRevs = `SELECT d.rev, (SELECT sum(rev)::bigint FROM workspace_doc_item WHERE doc_id = d.id) FROM workspace_doc d WHERE d.id = $1`

// TestDocTranslationSeesEveryEdit (SPL-7156): with items at revs 9, 2, 1, 1
// (Start, End, the root, Child), each change of the source marks its
// translation stale, and each change of the translation after its check
// refuses the publish. Before each change, with nothing edited, neither does.
func TestDocTranslationSeesEveryEdit(t *testing.T) {
	pg, tid := wsDocPG(t)
	ctx := context.Background()
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	edit := func(doc string, it DocItem, value string, rev int64) {
		t.Helper()
		_, err := pg.DocItemUpdateField(ctx, tid, doc, it.ID, "body", value, rev)
		must(err)
	}
	del := func(doc string, it DocItem) {
		t.Helper()
		_, err := pg.DocItemDeleteSubtree(ctx, tid, doc, 0, it.ID, "t")
		must(err)
	}
	// it: the root, Start (rev 9), Child, End (rev 2).
	for _, c := range []struct {
		name   string
		change func(doc string, it []DocItem)
	}{
		{"edit of a low rev", func(doc string, it []DocItem) { edit(doc, it[3], "x", 2) }},
		{"edit of the highest rev", func(doc string, it []DocItem) { edit(doc, it[1], "x", 9) }},
		{"edit and its undo", func(doc string, it []DocItem) { edit(doc, it[3], "x", 2); edit(doc, it[3], it[3].Body, 3) }},
		{"delete, then edits that restore the sum", func(doc string, it []DocItem) { del(doc, it[3]); edit(doc, it[2], "x", 1); edit(doc, it[2], "y", 2) }},
		{"add", func(doc string, it []DocItem) {
			_, err := pg.DocItemAdd(ctx, tid, DocItemAddReq{DocID: doc, Anchor: it[0].ID, Where: DocChild, Title: "New", Actor: "t"})
			must(err)
		}},
		{"move", func(doc string, it []DocItem) {
			_, err := pg.DocItemMove(ctx, tid, DocItemMoveReq{DocID: doc, ItemID: it[3].ID, Parent: it[0].ID, Ord: 1, Actor: "t"})
			must(err)
		}},
		// Rows written before SPL-7156 hold the highest item rev.
		{"a row that holds the highest rev", func(string, []DocItem) {
			trExec(t, pg, tid, `UPDATE workspace_doc_translation SET source_item_rev = 9, check_item_rev = 9`)
		}},
	} {
		t.Run(c.name, func(t *testing.T) {
			src := trSource(t, pg, tid)
			revs := func(doc string) []DocItem {
				trExec(t, pg, tid, `UPDATE workspace_doc_item SET rev = CASE WHEN ord = 1 THEN 9 ELSE 2 END WHERE doc_id = $1
					AND parent_id = (SELECT id FROM workspace_doc_item WHERE doc_id = $1 AND parent_id IS NULL)`, doc)
				it, err := pg.DocSubtree(ctx, tid, doc, "")
				must(err)
				if len(it) != 4 || it[1].Rev != 9 || it[3].Rev != 2 {
					t.Fatalf("items %+v, want 4 with revs 1, 9, 1, 2", it)
				}
				return it
			}
			srcItems := revs(src)
			tr, err := pg.DocTranslationCreate(ctx, tid, DocTranslationNew{Source: src, Lang: "fi", MadeBy: "gct", Actor: "t"})
			must(err)
			items := revs(tr.DocID)
			stale := func() bool {
				l, err := pg.DocLangsOf(ctx, tid, src, "en", nil)
				if err != nil || len(l.Rows) != 1 {
					t.Fatalf("langs %+v %v", l, err)
				}
				return l.Rows[0].Stale
			}
			var r, ir int64
			must(pg.queryRowTenant(ctx, tid, trItemRevs, []any{tr.DocID}, &r, &ir))
			_, err = pg.DocTranslationRecordCheck(ctx, tid, src, "fi", "run", r, ir)
			must(err)
			if _, err := pg.DocTranslationSetState(ctx, tid, src, "fi", "published"); err != nil || stale() {
				t.Fatalf("nothing edited: publish %v, stale %v; want published, not stale", err, stale())
			}
			c.change(src, srcItems)
			if !stale() {
				t.Error("SOURCE changed: stale false, want true")
			}
			c.change(tr.DocID, items)
			if _, err := pg.DocTranslationSetState(ctx, tid, src, "fi", "published"); !errors.Is(err, ErrDocTranslationCheckStale) {
				t.Errorf("TRANSLATION changed since its check: publish %v, want check stale", err)
			}
		})
	}
}
