package store

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math/rand" // nosemgrep: go.lang.security.audit.crypto.math_random.math-random-used -- a seeded, replayable op sequence for a test (SPOOL_TEST_WSDOC_SEED), never a secret
	"os"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// Spec 205 row V2 (SPL-7671, section 7 T2): the version store on testkit
// Postgres. Controls (row V2 Done): SPOOL_TEST_WSDOC_VERSION_PLANT=<name>
// plants one bug; the named test must then go red.
//
//	record       a text edit records no version      TestWorkspaceDocVersionTextEditRecorded (1)
//	headtoken    head_token checks doc.rev only       TestWorkspaceDocVersionHeadToken (2)
//	goal         goal left off the operational list   TestWorkspaceDocVersionOperationalAttrs (3)
//	nolock205    versions written without lock 205    TestWorkspaceDocVersionConcurrent (4)
//	restorepark  a whole-doc restore without parking  TestWorkspaceDocVersionRestore (5)
//	sha          the seal hashes the operational keys TestWorkspaceDocVersionSha (6)
//	keyshare     a text edit without FOR KEY SHARE    TestWorkspaceDocVersionDeleteRace (7)

// wsVerOps is the operational list as the tests know it, independent of
// the store's (a plant on the store's list must show).
var wsVerOps = []string{"topic_id", "assets", "goal"}

// The package's tests write many versions: the seal line goes nowhere
// unless a test captures it (wsVerSeals).
func init() { DocVersionSealLog = func(DocVersionSealEvent) {} }

// wsVerPG is wsDocPG plus the version plant, if any.
func wsVerPG(t *testing.T) (*Postgres, string) {
	t.Helper()
	pg, tid := wsDocPG(t)
	plants := map[string]*bool{
		"record": &wsDocVersionPlant.noRecordEdit, "headtoken": &wsDocVersionPlant.noEditCount,
		"goal": &wsDocVersionPlant.dropGoal, "nolock205": &wsDocVersionPlant.noLock205,
		"restorepark": &wsDocVersionPlant.restoreNoPark, "sha": &wsDocVersionPlant.shaNoStrip,
		"keyshare": &wsDocVersionPlant.noKeyShare,
	}
	if p := os.Getenv("SPOOL_TEST_WSDOC_VERSION_PLANT"); p != "" {
		on, ok := plants[p]
		if !ok {
			t.Fatalf("SPOOL_TEST_WSDOC_VERSION_PLANT=%q: unknown", p)
		}
		*on = true
		t.Logf("CONTROL version plant=%s is on: its test must go red", p)
		t.Cleanup(func() { wsDocVersionPlant = wsDocVersionPlants{} })
	}
	return pg, tid
}

// wsVerSeals captures the doc.version.seal lines of a test.
func wsVerSeals(t *testing.T) func() []DocVersionSealEvent {
	var mu sync.Mutex
	var got []DocVersionSealEvent
	prev := DocVersionSealLog
	DocVersionSealLog = func(e DocVersionSealEvent) {
		mu.Lock()
		got = append(got, e)
		mu.Unlock()
	}
	t.Cleanup(func() { DocVersionSealLog = prev })
	return func() []DocVersionSealEvent {
		mu.Lock()
		defer mu.Unlock()
		return append([]DocVersionSealEvent{}, got...)
	}
}

type wsVerRow struct {
	no        int64
	actor     string
	kind      string
	open      bool
	editCount int64
	closedAt  *time.Time
	lastEdit  time.Time
	label     string
	labelBy   string
	from      int64
}

// wsVerRows is the doc's versions in order.
func wsVerRows(t *testing.T, pg *Postgres, tid, doc string) []wsVerRow {
	t.Helper()
	var out []wsVerRow
	err := pg.queryTenant(context.Background(), tid, `SELECT version_no, actor, kind, closed_at IS NULL, edit_count,
			closed_at, last_edit_at, label, label_by, coalesce(restored_from_version, 0)
		FROM workspace_doc_version WHERE doc_id = $1 ORDER BY version_no`, []any{doc}, func(r pgx.Rows) error {
		var v wsVerRow
		err := r.Scan(&v.no, &v.actor, &v.kind, &v.open, &v.editCount, &v.closedAt, &v.lastEdit, &v.label, &v.labelBy, &v.from)
		out = append(out, v)
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	return out
}

func wsVerLast(t *testing.T, pg *Postgres, tid, doc string) wsVerRow {
	t.Helper()
	rows := wsVerRows(t, pg, tid, doc)
	if len(rows) == 0 {
		t.Fatalf("doc %s has no version", doc)
	}
	return rows[len(rows)-1]
}

// wsVerTree is version no's tree.
func wsVerTree(t *testing.T, pg *Postgres, tid, doc string, no int64) map[string]docVerTreeNode {
	t.Helper()
	var raw []byte
	if err := pg.queryRowTenant(context.Background(), tid, `SELECT tree FROM workspace_doc_version
		WHERE doc_id = $1 AND version_no = $2`, []any{doc, no}, &raw); err != nil {
		t.Fatal(err)
	}
	if raw == nil {
		t.Fatalf("version %d is open (no tree)", no)
	}
	var tree map[string]docVerTreeNode
	if err := json.Unmarshal(raw, &tree); err != nil {
		t.Fatal(err)
	}
	return tree
}

// wsVerLiveTree is the live doc as a tree, hashed here by the test with its
// own operational list: what the latest sealed version must equal.
func wsVerLiveTree(t *testing.T, pg *Postgres, tid, doc string) map[string]docVerTreeNode {
	t.Helper()
	out := map[string]docVerTreeNode{}
	err := pg.queryTenant(context.Background(), tid, `SELECT id::text, coalesce(parent_id::text, ''), ord,
			workspace_doc_content_sha(title, body, CASE WHEN parent_id IS NULL THEN attrs - $2::text[] ELSE attrs END)
		FROM workspace_doc_item WHERE doc_id = $1`, []any{doc, wsVerOps}, func(r pgx.Rows) error {
		var id string
		var n docVerTreeNode
		err := r.Scan(&id, &n.P, &n.O, &n.S)
		out[id] = n
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	return out
}

func wsVerSameTree(a, b map[string]docVerTreeNode) string {
	if len(a) != len(b) {
		return fmt.Sprintf("%d items != %d items", len(a), len(b))
	}
	for id, x := range a {
		if y, ok := b[id]; !ok || x != y {
			return fmt.Sprintf("item %s: %+v != %+v", id, x, b[id])
		}
	}
	return ""
}

// wsVerDoc is a doc made by actor with n sections under the root.
func wsVerDoc(t *testing.T, pg *Postgres, tid, actor string, n int) (doc, root string, secs []string) {
	t.Helper()
	ctx := context.Background()
	doc, root, err := pg.DocCreate(ctx, tid, "versions", "", actor)
	if err != nil {
		t.Fatal(err)
	}
	for i := 0; i < n; i++ {
		res, err := pg.DocItemAdd(ctx, tid, DocItemAddReq{DocID: doc, Anchor: root, Where: DocChild,
			Title: fmt.Sprintf("S%d", i+1), Body: fmt.Sprintf("body %d", i+1), Actor: actor})
		if err != nil {
			t.Fatal(err)
		}
		secs = append(secs, res.ItemID)
	}
	return doc, root, secs
}

// wsVerEdit is a text edit by actor of item's field.
func wsVerEdit(t *testing.T, pg *Postgres, tid, doc, actor, item, field, value string) {
	t.Helper()
	if err := wsVerEditErr(pg, tid, doc, actor, item, field, value); err != nil {
		t.Fatalf("edit %s %s by %s: %v", item, field, actor, err)
	}
}

func wsVerEditErr(pg *Postgres, tid, doc, actor, item, field, value string) error {
	ctx := WithDocActor(context.Background(), actor)
	var rev int64
	if err := pg.queryRowTenant(ctx, tid, `SELECT rev FROM workspace_doc_item WHERE doc_id = $1 AND id = $2`,
		[]any{doc, item}, &rev); err != nil {
		return err
	}
	_, err := pg.DocItemUpdateField(ctx, tid, doc, item, field, value, rev)
	return err
}

// wsVerBackdate moves the open version's last edit an hour back (past the
// idle gap): the next write is a new session.
func wsVerBackdate(t *testing.T, pg *Postgres, tid, doc string) {
	t.Helper()
	wsExec(t, pg, tid, `UPDATE workspace_doc_version SET started_at = started_at - interval '1 hour',
		last_edit_at = last_edit_at - interval '1 hour' WHERE doc_id = $1 AND closed_at IS NULL`, doc)
}

func wsVerLabel(t *testing.T, pg *Postgres, tid, doc string, no int64, label, actor string) DocVersionLabelResult {
	t.Helper()
	res, err := pg.DocVersionSetLabel(context.Background(), tid, DocVersionLabelReq{DocID: doc, Version: no, Label: label, Actor: actor})
	if err != nil {
		t.Fatalf("label v%d %q: %v", no, label, err)
	}
	return res
}

// TestWorkspaceDocVersionSessions: same actor within the idle gap folds
// (tree NULL, edit_count up), idle seals and opens, another actor seals and
// opens; DocLock and root writes of only the operational keys open nothing;
// every seal's tree is the doc just before the write that sealed it.
func TestWorkspaceDocVersionSessions(t *testing.T) {
	pg, tid := wsVerPG(t)
	seals := wsVerSeals(t)
	ctx := context.Background()
	doc, root, secs := wsVerDoc(t, pg, tid, "HUM-1", 2)
	if v := wsVerRows(t, pg, tid, doc); len(v) != 1 || v[0].kind != "create" || !v[0].open || v[0].editCount != 3 || v[0].actor != "HUM-1" {
		t.Fatalf("after create + 2 adds by one actor: %+v, want one open create version with 3 edits", v)
	}
	wsVerEdit(t, pg, tid, doc, "HUM-1", secs[0], "body", "edited")
	if v := wsVerLast(t, pg, tid, doc); v.no != 1 || v.editCount != 4 {
		t.Fatalf("same-actor text edit: %+v, want v1 with 4 edits (a fold)", v)
	}
	wsVerBackdate(t, pg, tid, doc)
	before := wsVerLiveTree(t, pg, tid, doc)
	wsVerEdit(t, pg, tid, doc, "HUM-1", secs[1], "title", "after idle")
	v := wsVerRows(t, pg, tid, doc)
	if len(v) != 2 || v[0].open || !v[1].open || v[1].kind != "edit" || !v[0].closedAt.Equal(v[0].lastEdit) {
		t.Fatalf("after the idle gap: %+v, want v1 sealed at its last edit and v2 open", v)
	}
	if msg := wsVerSameTree(wsVerTree(t, pg, tid, doc, 1), before); msg != "" {
		t.Fatalf("v1 sealed by the idle edit != the doc before it: %s", msg)
	}
	before = wsVerLiveTree(t, pg, tid, doc)
	wsVerEdit(t, pg, tid, doc, "HUM-2", secs[0], "title", "other editor")
	if v := wsVerLast(t, pg, tid, doc); v.no != 3 || v.actor != "HUM-2" || !v.open {
		t.Fatalf("another actor: %+v, want v3 open by HUM-2", v)
	}
	if msg := wsVerSameTree(wsVerTree(t, pg, tid, doc, 2), before); msg != "" {
		t.Fatalf("v2 sealed by another actor != the doc before the edit: %s", msg)
	}
	var trig []string
	for _, e := range seals() {
		trig = append(trig, e.Trigger)
		if e.DocID != doc || e.Items != 3 || e.SealMs <= 0 {
			t.Fatalf("seal line %+v: want doc %s, 3 items, seal_ms > 0", e, doc)
		}
	}
	if strings.Join(trig, ",") != "idle,actor_switch" {
		t.Fatalf("seal triggers %v, want idle then actor_switch", trig)
	}
	n := wsVerLast(t, pg, tid, doc).editCount
	hctx := WithHuman(ctx, "HUM-2")
	for _, on := range []bool{true, false} {
		if _, err := pg.DocLock(hctx, tid, doc, 0, on, "HUM-2"); err != nil {
			t.Fatal(err)
		}
	}
	wsVerRootAttrs(t, pg, tid, doc, root, "HUM-2", `{"topic_id": "t-1", "goal": "g-1"}`)
	if v := wsVerLast(t, pg, tid, doc); v.no != 3 || v.editCount != n {
		t.Fatalf("DocLock and an operational root write: %+v, want v3 with %d edits (no version)", v, n)
	}
	wsVerRootAttrs(t, pg, tid, doc, root, "HUM-2", `{"topic_id": "t-1", "goal": "g-1", "note": "x"}`)
	if v := wsVerLast(t, pg, tid, doc); v.no != 3 || v.editCount != n+1 {
		t.Fatalf("a content root attrs write: %+v, want v3 with %d edits", v, n+1)
	}
}

func wsVerRootAttrs(t *testing.T, pg *Postgres, tid, doc, root, actor, attrs string) {
	t.Helper()
	wsVerEdit(t, pg, tid, doc, actor, root, "attrs", attrs)
}

// TestWorkspaceDocVersionTextEditRecorded is control 1: a text edit by
// another actor seals the session before it from the pre-edit content and
// opens its own; the latest version, sealed, equals the live doc.
func TestWorkspaceDocVersionTextEditRecorded(t *testing.T) {
	pg, tid := wsVerPG(t)
	doc, _, secs := wsVerDoc(t, pg, tid, "HUM-1", 3)
	before := wsVerLiveTree(t, pg, tid, doc)
	wsVerEdit(t, pg, tid, doc, "HUM-2", secs[1], "body", "the text edit")
	last := wsVerLast(t, pg, tid, doc)
	if last.no != 2 || last.actor != "HUM-2" {
		t.Fatalf("after another actor's text edit the latest version is %+v, want v2 by HUM-2 (DocItemUpdateField records)", last)
	}
	if msg := wsVerSameTree(wsVerTree(t, pg, tid, doc, 1), before); msg != "" {
		t.Fatalf("v1 != the doc before the text edit: %s", msg)
	}
	wsVerLabel(t, pg, tid, doc, 2, "after the edit", "HUM-2")
	if msg := wsVerSameTree(wsVerTree(t, pg, tid, doc, 2), wsVerLiveTree(t, pg, tid, doc)); msg != "" {
		t.Fatalf("latest version sealed != live after a text edit: %s", msg)
	}
}

// TestWorkspaceDocVersionBaseline: a doc with no version (made before V2)
// gets a sealed baseline from its pre-write state at its first write, at
// greatest(doc.updated_at, max(item.updated_at)) with the edited item's
// pre-edit time; a structural first write too.
func TestWorkspaceDocVersionBaseline(t *testing.T) {
	pg, tid := wsVerPG(t)
	ctx := context.Background()
	for _, structural := range []bool{false, true} {
		doc, root, secs := wsVerDoc(t, pg, tid, "HUM-1", 2)
		wsExec(t, pg, tid, `DELETE FROM workspace_doc_version WHERE doc_id = $1`, doc)
		wsExec(t, pg, tid, `UPDATE workspace_doc SET updated_at = '2026-01-01T00:00:00Z' WHERE id = $1`, doc)
		wsExec(t, pg, tid, `UPDATE workspace_doc_item SET updated_at = CASE WHEN id = $2 THEN '2026-02-02T00:00:00Z'::timestamptz
			ELSE '2026-01-15T00:00:00Z'::timestamptz END WHERE doc_id = $1`, doc, secs[0])
		before := wsVerLiveTree(t, pg, tid, doc)
		if structural {
			if _, err := pg.DocItemAdd(ctx, tid, DocItemAddReq{DocID: doc, Anchor: root, Where: DocChild, Title: "new", Actor: "HUM-3"}); err != nil {
				t.Fatal(err)
			}
		} else {
			wsVerEdit(t, pg, tid, doc, "HUM-3", secs[0], "title", "first write")
		}
		v := wsVerRows(t, pg, tid, doc)
		want := time.Date(2026, 2, 2, 0, 0, 0, 0, time.UTC)
		if len(v) != 2 || v[0].kind != "baseline" || v[0].open || v[0].editCount != 0 || v[0].actor != "HUM-1" ||
			!v[0].closedAt.Equal(want) || !v[1].open || v[1].actor != "HUM-3" {
			t.Fatalf("structural=%v: %+v, want a sealed baseline by HUM-1 at %s and v2 open by HUM-3", structural, v, want)
		}
		if msg := wsVerSameTree(wsVerTree(t, pg, tid, doc, 1), before); msg != "" {
			t.Fatalf("structural=%v: baseline != the doc before the first write: %s", structural, msg)
		}
	}
}

// wsVerHead is the doc's head_token from the list.
func wsVerHead(t *testing.T, pg *Postgres, tid, doc string) string {
	t.Helper()
	l, err := pg.DocVersionsList(context.Background(), tid, DocVersionListReq{DocID: doc})
	if err != nil {
		t.Fatal(err)
	}
	return l.HeadToken
}

// TestWorkspaceDocVersionHeadToken is control 2: a same-actor text edit
// moves no doc rev and no version number, only the edit count; a restore
// on the token read before it is a 412, never a silent overwrite.
func TestWorkspaceDocVersionHeadToken(t *testing.T) {
	pg, tid := wsVerPG(t)
	ctx := context.Background()
	doc, _, secs := wsVerDoc(t, pg, tid, "HUM-1", 2)
	wsVerLabel(t, pg, tid, doc, 1, "base", "HUM-1")
	wsVerEdit(t, pg, tid, doc, "HUM-1", secs[0], "body", "first")
	tok := wsVerHead(t, pg, tid, doc)
	wsVerEdit(t, pg, tid, doc, "HUM-1", secs[0], "body", "concurrent text-only edit")
	_, err := pg.DocVersionRestore(ctx, tid, DocVersionRestoreReq{DocID: doc, Version: 1, Scope: DocRestoreDoc, HeadToken: tok, Actor: "HUM-2"})
	if !errors.Is(err, ErrDocStale) {
		t.Fatalf("restore on a head_token from before a text edit: %v, want ErrDocStale (412)", err)
	}
	items, err := pg.DocSubtree(ctx, tid, doc, secs[0])
	if err != nil || items[0].Body != "concurrent text-only edit" {
		t.Fatalf("the concurrent edit was overwritten: %v %+v", err, items)
	}
	res, err := pg.DocVersionRestore(ctx, tid, DocVersionRestoreReq{DocID: doc, Version: 1, Scope: DocRestoreDoc,
		HeadToken: wsVerHead(t, pg, tid, doc), Actor: "HUM-2"})
	if err != nil || res.HeadToken != wsVerHead(t, pg, tid, doc) {
		t.Fatalf("restore on the fresh token: %+v %v, want ok with the new token", res, err)
	}
}

// TestWorkspaceDocVersionOperationalAttrs is control 3: a root write that
// changes only topic_id / assets / goal opens no version, and a restore
// keeps their live values.
func TestWorkspaceDocVersionOperationalAttrs(t *testing.T) {
	pg, tid := wsVerPG(t)
	ctx := context.Background()
	doc, root, _ := wsVerDoc(t, pg, tid, "HUM-1", 1)
	wsVerRootAttrs(t, pg, tid, doc, root, "HUM-1", `{"topic_id": "t-1", "goal": "g-1", "note": "n-1"}`)
	wsVerLabel(t, pg, tid, doc, 1, "base", "HUM-1")
	wsVerRootAttrs(t, pg, tid, doc, root, "HUM-1", `{"topic_id": "t-1", "goal": "g-2", "note": "n-1"}`)
	if v := wsVerRows(t, pg, tid, doc); len(v) != 1 {
		t.Fatalf("a goal-only root write opened a version: %+v", v)
	}
	wsVerRootAttrs(t, pg, tid, doc, root, "HUM-1", `{"topic_id": "t-2", "goal": "g-3", "note": "n-2"}`)
	if _, err := pg.DocVersionRestore(ctx, tid, DocVersionRestoreReq{DocID: doc, Version: 1, Scope: DocRestoreDoc, Actor: "HUM-1"}); err != nil {
		t.Fatal(err)
	}
	h, err := pg.DocHeadOf(ctx, tid, doc)
	if err != nil {
		t.Fatal(err)
	}
	var got map[string]any
	if err := json.Unmarshal(h.RootAttrs, &got); err != nil {
		t.Fatal(err)
	}
	if got["topic_id"] != "t-2" || got["goal"] != "g-3" || got["note"] != "n-1" {
		t.Fatalf("root attrs after a restore to v1: %v, want topic_id t-2 and goal g-3 kept, note n-1 restored", got)
	}
}

// TestWorkspaceDocVersionRestore is control 5: whole-doc and the four
// section cases, each leaving spec 113's invariants whole and a sealed
// restore version; a whole-doc restore keeps the doc's lock.
func TestWorkspaceDocVersionRestore(t *testing.T) {
	pg, tid := wsVerPG(t)
	ctx := context.Background()
	doc, root, secs := wsVerDoc(t, pg, tid, "HUM-1", 3)
	sub, err := pg.DocItemAdd(ctx, tid, DocItemAddReq{DocID: doc, Anchor: secs[1], Where: DocChild, Title: "S2.1", Body: "child", Actor: "HUM-1"})
	if err != nil {
		t.Fatal(err)
	}
	wsVerEdit(t, pg, tid, doc, "HUM-1", root, "body", "preamble v1")
	base := wsVerLabel(t, pg, tid, doc, 1, "base", "HUM-1").VersionNo
	baseTree := wsVerTree(t, pg, tid, doc, base)
	wsVerScramble(t, pg, ctx, tid, doc, root, secs)
	res, err := pg.DocVersionRestore(ctx, tid, DocVersionRestoreReq{DocID: doc, Version: base, Scope: DocRestoreDoc,
		HeadToken: wsVerHead(t, pg, tid, doc), Actor: "HUM-1"})
	if err != nil {
		t.Fatalf("whole-doc restore: %v", err)
	}
	wsVerRestored(t, pg, ctx, tid, doc, res, "restore_doc")
	if msg := wsVerSameTree(wsVerLiveTree(t, pg, tid, doc), baseTree); msg != "" {
		t.Fatalf("live after a whole-doc restore != v%d: %s", base, msg)
	}
	if h, err := pg.DocHeadOf(ctx, tid, doc); err != nil || h.Title != "versions" {
		t.Fatalf("head after the restore: %+v %v, want the old title back", h, err)
	}
	wsVerSectionCases(t, pg, ctx, tid, doc, root, base, secs, sub.ItemID)
	hctx := WithHuman(ctx, "HUM-1")
	if _, err := pg.DocLock(hctx, tid, doc, 0, true, "HUM-1"); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.DocVersionRestore(hctx, tid, DocVersionRestoreReq{DocID: doc, Version: 1, Scope: DocRestoreDoc, Actor: "HUM-1"}); err != nil {
		t.Fatalf("restore of a locked doc by its human: %v", err)
	}
	if h, err := pg.DocHeadOf(hctx, tid, doc); err != nil || h.Restricted != "HUM-1" {
		t.Fatalf("head after a restore of a locked doc: %+v %v, want still locked to HUM-1", h, err)
	}
	if _, err := pg.DocHeadOf(ctx, tid, doc); !errors.Is(err, ErrDocNotFound) {
		t.Fatalf("the locked doc read without its human: %v, want 404", err)
	}
}

// wsVerScramble changes everything after the base: an edit, a rename, a
// subtree delete, an add, a move of a kept section under the added one (a
// restore must park it before it deletes its new parent), the preamble.
func wsVerScramble(t *testing.T, pg *Postgres, ctx context.Context, tid, doc, root string, secs []string) {
	t.Helper()
	wsVerEdit(t, pg, tid, doc, "HUM-1", secs[0], "title", "S1 changed")
	wsVerEdit(t, pg, tid, doc, "HUM-1", root, "body", "preamble v2")
	var s4 string
	steps := []func() error{
		func() error { _, err := pg.DocRename(ctx, tid, doc, 0, "renamed", "HUM-1"); return err },
		func() error { _, err := pg.DocItemDeleteSubtree(ctx, tid, doc, 0, secs[1], "HUM-1"); return err },
		func() error {
			res, err := pg.DocItemAdd(ctx, tid, DocItemAddReq{DocID: doc, Anchor: root, Where: DocChild, Title: "S4", Actor: "HUM-1"})
			s4 = res.ItemID
			return err
		},
		func() error {
			_, err := pg.DocItemMove(ctx, tid, DocItemMoveReq{DocID: doc, ItemID: secs[2], Parent: s4, Ord: 1, Actor: "HUM-1"})
			return err
		},
	}
	for i, f := range steps {
		if err := f(); err != nil {
			t.Fatalf("scramble step %d: %v", i, err)
		}
	}
}

// wsVerRestored checks a committed restore: invariants, a sealed restore
// version from the right version, and a token that matches the head.
func wsVerRestored(t *testing.T, pg *Postgres, ctx context.Context, tid, doc string, res DocVersionRestoreResult, kind string) {
	t.Helper()
	if msg := wsCheck(ctx, pg, tid, doc); msg != "" {
		t.Fatalf("%s: invariants after the restore: %s", kind, msg)
	}
	last := wsVerLast(t, pg, tid, doc)
	if last.no != res.VersionNo || last.kind != kind || last.open || last.from != res.RestoredFromVersion {
		t.Fatalf("%s: latest version %+v, result %+v: want a sealed %s version", kind, last, res, kind)
	}
	if msg := wsVerSameTree(wsVerTree(t, pg, tid, doc, last.no), wsVerLiveTree(t, pg, tid, doc)); msg != "" {
		t.Fatalf("%s: the restore version's tree != live: %s", kind, msg)
	}
	l, err := pg.DocVersionsList(ctx, tid, DocVersionListReq{DocID: doc})
	if err != nil || l.HeadToken != res.HeadToken || l.Rev != res.Rev {
		t.Fatalf("%s: list %+v %v, result token %s rev %d", kind, l.HeadToken, err, res.HeadToken, res.Rev)
	}
}

func wsVerSectionCases(t *testing.T, pg *Postgres, ctx context.Context, tid, doc, root string, base int64, secs []string, child string) {
	t.Helper()
	restore := func(item string) (DocVersionRestoreResult, error) {
		return pg.DocVersionRestore(ctx, tid, DocVersionRestoreReq{DocID: doc, Version: base, Scope: DocRestoreSection,
			ItemID: item, HeadToken: wsVerHeadCtx(t, pg, ctx, tid, doc), Actor: "HUM-1"})
	}
	wsVerEdit(t, pg, tid, doc, "HUM-1", secs[0], "title", "S1 again")
	wsVerEdit(t, pg, tid, doc, "HUM-1", root, "body", "preamble v3")
	for _, item := range []string{secs[0], root} {
		res, err := restore(item)
		if err != nil || res.ReattachedUnder != "" {
			t.Fatalf("restore live section %s: %+v %v", item, res, err)
		}
		wsVerRestored(t, pg, ctx, tid, doc, res, "restore_section")
	}
	items, _ := pg.DocSubtree(ctx, tid, doc, "")
	if items[0].Body != "preamble v1" || items[1].Title != "S1" {
		t.Fatalf("after section restores: preamble %q, first section %q", items[0].Body, items[1].Title)
	}
	if _, err := pg.DocItemDeleteSubtree(ctx, tid, doc, 0, child, "HUM-1"); err != nil {
		t.Fatal(err)
	}
	res, err := restore(child)
	if err != nil || res.ReattachedUnder != "" {
		t.Fatalf("restore a deleted section whose parent lives: %+v %v", res, err)
	}
	wsVerRestored(t, pg, ctx, tid, doc, res, "restore_section")
	if _, err := pg.DocItemDeleteSubtree(ctx, tid, doc, 0, secs[1], "HUM-1"); err != nil {
		t.Fatal(err)
	}
	if res, err = restore(child); err != nil || res.ReattachedUnder != root {
		t.Fatalf("restore a deleted section whose parent is gone: %+v %v, want reattached under the root %s", res, err, root)
	}
	wsVerRestored(t, pg, ctx, tid, doc, res, "restore_section")
	add, err := pg.DocItemAdd(ctx, tid, DocItemAddReq{DocID: doc, Anchor: root, Where: DocChild, Title: "late", Actor: "HUM-1"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := restore(add.ItemID); !errors.Is(err, ErrDocItemNotInVersion) {
		t.Fatalf("restore a section added after the version: %v, want ErrDocItemNotInVersion (422)", err)
	}
}

func wsVerHeadCtx(t *testing.T, pg *Postgres, ctx context.Context, tid, doc string) string {
	t.Helper()
	l, err := pg.DocVersionsList(ctx, tid, DocVersionListReq{DocID: doc})
	if err != nil {
		t.Fatal(err)
	}
	return l.HeadToken
}

// TestWorkspaceDocVersionSha is control 6: every sealed tree sha is the SQL
// hash of its snapshot and of the live content with the operational keys
// stripped; attrs that differ only in key order hash the same.
func TestWorkspaceDocVersionSha(t *testing.T) {
	pg, tid := wsVerPG(t)
	doc, root, secs := wsVerDoc(t, pg, tid, "HUM-1", 2)
	wsVerRootAttrs(t, pg, tid, doc, root, "HUM-1", `{"z": {"b": [1, "ä"], "a": "日本 ü"}, "topic_id": "t", "goal": "g"}`)
	wsVerEdit(t, pg, tid, doc, "HUM-1", secs[0], "attrs", `{"x": {"b": 1, "a": "ß"}, "kind": "code", "src": "ok"}`)
	wsVerEdit(t, pg, tid, doc, "HUM-1", secs[1], "attrs", `{"kind": "code", "src": "ok", "x": {"a": "ß", "b": 1}}`)
	wsVerEdit(t, pg, tid, doc, "HUM-1", secs[1], "title", "S1")
	wsVerEdit(t, pg, tid, doc, "HUM-1", secs[1], "body", "body 1")
	wsVerLabel(t, pg, tid, doc, 1, "sha", "HUM-1")
	tree := wsVerTree(t, pg, tid, doc, 1)
	if msg := wsVerSameTree(tree, wsVerLiveTree(t, pg, tid, doc)); msg != "" {
		t.Fatalf("the sealed shas != the SQL hash of the live content: %s", msg)
	}
	if tree[secs[0]].S != tree[secs[1]].S {
		t.Fatalf("same content, attrs keys in another order: %s != %s", tree[secs[0]].S, tree[secs[1]].S)
	}
	var bad, snaps int
	if err := pg.queryRowTenant(context.Background(), tid, `SELECT count(*) FILTER (WHERE content_sha <> workspace_doc_content_sha(title, body, attrs)),
		count(*) FROM workspace_doc_item_snap WHERE doc_id = $1`, []any{doc}, &bad, &snaps); err != nil {
		t.Fatal(err)
	}
	if bad != 0 || snaps != 2 {
		t.Fatalf("snapshots: %d of %d whose sha is not the SQL hash of their content (want 0 of 2)", bad, snaps)
	}
}

// TestWorkspaceDocVersionListLabelCompare: the list (paging, Named only,
// head_token, a live summary for the open version), naming (set, rename,
// clear, each stamped; naming the open version seals it and the next edit
// opens v+1), get and the six compare states.
func TestWorkspaceDocVersionListLabelCompare(t *testing.T) {
	pg, tid := wsVerPG(t)
	ctx := context.Background()
	doc, root, secs := wsVerDoc(t, pg, tid, "HUM-1", 4)
	if r := wsVerLabel(t, pg, tid, doc, 1, "  first  ", "HUM-2"); r.Label != "first" || r.LabelBy != "HUM-2" || r.LabelAt == nil || r.ClosedAt == nil {
		t.Fatalf("naming the open version: %+v, want sealed, named first by HUM-2", r)
	}
	wsVerEdit(t, pg, tid, doc, "HUM-1", secs[0], "body", "modified")
	if v := wsVerLast(t, pg, tid, doc); v.no != 2 || !v.open {
		t.Fatalf("the edit after a name: %+v, want v2 open", v)
	}
	wsVerCompareEdits(t, pg, ctx, tid, doc, root, secs)
	l, err := pg.DocVersionsList(ctx, tid, DocVersionListReq{DocID: doc})
	if err != nil || l.Total != 2 || l.HasMore || !l.HasBaseline || len(l.Versions) != 2 || !l.Versions[0].IsOpen {
		t.Fatalf("list: %+v %v", l, err)
	}
	var sum DocVersionSummary
	if err := json.Unmarshal(l.Versions[0].Summary, &sum); err != nil || sum.Added != 1 || sum.Deleted != 1 || sum.Modified != 2 || sum.Moved != 2 {
		t.Fatalf("live summary of the open version: %s %v", l.Versions[0].Summary, err)
	}
	if want := fmt.Sprintf("%d:2:%d", l.Rev, l.Versions[0].EditCount); l.HeadToken != want {
		t.Fatalf("head_token %s, want %s", l.HeadToken, want)
	}
	wsVerCompareCheck(t, pg, ctx, tid, doc, secs)
	wsVerLabelCycle(t, pg, ctx, tid, doc)
	page, err := pg.DocVersionsList(ctx, tid, DocVersionListReq{DocID: doc, Limit: 1})
	if err != nil || !page.HasMore || len(page.Versions) != 1 || page.Versions[0].VersionNo != 3 {
		t.Fatalf("page of 1: %+v %v", page, err)
	}
	named, err := pg.DocVersionsList(ctx, tid, DocVersionListReq{DocID: doc, NamedOnly: true})
	if err != nil || named.Total != 1 || len(named.Versions) != 1 || named.Versions[0].Label != "renamed" {
		t.Fatalf("Named only: %+v %v", named, err)
	}
	g, err := pg.DocVersionGet(ctx, tid, doc, 1)
	if err != nil || len(g.Items) != 5 || g.Items[1].Outline != "1" || g.Items[4].Title != "S4" || g.Items[1].Body != "body 1" {
		t.Fatalf("get v1: %+v %v", g, err)
	}
}

// wsVerCompareEdits makes one section of each state in v2: modified (S1),
// moved (S2 behind S3, S3 then moved too), moved_and_modified (S3),
// deleted (S4), added (S5); S0 none: the preamble changes.
func wsVerCompareEdits(t *testing.T, pg *Postgres, ctx context.Context, tid, doc, root string, secs []string) {
	t.Helper()
	wsVerEdit(t, pg, tid, doc, "HUM-1", root, "body", "new preamble")
	wsVerEdit(t, pg, tid, doc, "HUM-1", secs[2], "title", "S3 edited")
	steps := []func() error{
		func() error {
			_, err := pg.DocItemMove(ctx, tid, DocItemMoveReq{DocID: doc, ItemID: secs[2], Parent: root, Ord: 2, Actor: "HUM-1"})
			return err
		},
		func() error { _, err := pg.DocItemDeleteSubtree(ctx, tid, doc, 0, secs[3], "HUM-1"); return err },
		func() error {
			_, err := pg.DocItemAdd(ctx, tid, DocItemAddReq{DocID: doc, Anchor: root, Where: DocChild, Title: "S5", Actor: "HUM-1"})
			return err
		},
	}
	for i, f := range steps {
		if err := f(); err != nil {
			t.Fatalf("compare step %d: %v", i, err)
		}
	}
}

func wsVerCompareCheck(t *testing.T, pg *Postgres, ctx context.Context, tid, doc string, secs []string) {
	t.Helper()
	c, err := pg.DocVersionCompare(ctx, tid, DocVersionCompareReq{DocID: doc, From: 2, To: 1})
	if err != nil {
		t.Fatal(err)
	}
	if c.From.VersionNo != 1 || c.To.VersionNo != 2 || !c.PreambleChanged || c.PreambleNew != "new preamble" {
		t.Fatalf("compare v1 -> open v2: from %d to %d preamble %v %q", c.From.VersionNo, c.To.VersionNo, c.PreambleChanged, c.PreambleNew)
	}
	var got []string
	for _, s := range c.Sections {
		got = append(got, s.Title+"="+s.Status)
		if (s.Status == DocSecUnchanged) != (s.Old == nil && s.New == nil) {
			t.Fatalf("section %+v: an unchanged section carries no text, any other does", s)
		}
	}
	want := "S1=modified,S3 edited=moved_and_modified,S4=deleted,S2=moved,S5=added"
	if strings.Join(got, ",") != want {
		t.Fatalf("compare sections:\n got %s\nwant %s", strings.Join(got, ","), want)
	}
	if s := c.Sections[0]; s.Old.Body != "body 1" || s.New.Body != "modified" || s.OldOutline != "1" {
		t.Fatalf("modified section %+v", s)
	}
	all, err := pg.DocVersionCompare(ctx, tid, DocVersionCompareReq{DocID: doc, From: 1, To: 2, Unchanged: true})
	if err != nil || all.Stats[DocSecModified] != 1 || all.Stats[DocSecMoved] != 1 || all.Stats[DocSecDeleted] != 1 {
		t.Fatalf("stats %v %v", all.Stats, err)
	}
	if _, err := pg.DocVersionCompare(ctx, tid, DocVersionCompareReq{DocID: doc, From: 1, To: 1}); !errors.Is(err, ErrDocRefused) {
		t.Fatalf("compare a version with itself: %v, want refused", err)
	}
}

// wsVerLabelCycle names the sealed v1 again, clears it, names v2 (the open
// one, sealing it), renames it: each write stamps label_by.
func wsVerLabelCycle(t *testing.T, pg *Postgres, ctx context.Context, tid, doc string) {
	t.Helper()
	wsVerLabel(t, pg, tid, doc, 1, "", "HUM-3")
	if v := wsVerRows(t, pg, tid, doc)[0]; v.label != "" || v.labelBy != "HUM-3" {
		t.Fatalf("clear: %+v, want no name, label_by HUM-3", v)
	}
	wsVerLabel(t, pg, tid, doc, 2, "second", "HUM-1")
	wsVerLabel(t, pg, tid, doc, 2, "renamed", "HUM-4")
	if v := wsVerRows(t, pg, tid, doc)[1]; v.open || v.label != "renamed" || v.labelBy != "HUM-4" {
		t.Fatalf("rename: %+v", v)
	}
	if _, err := pg.DocVersionSetLabel(ctx, tid, DocVersionLabelReq{DocID: doc, Version: 9, Label: "x"}); !errors.Is(err, ErrDocVersionNotFound) {
		t.Fatalf("name a missing version: %v", err)
	}
	if _, err := pg.DocVersionSetLabel(ctx, tid, DocVersionLabelReq{DocID: doc, Version: 1, Label: strings.Repeat("x", 121)}); !errors.Is(err, ErrDocRefused) {
		t.Fatalf("a 121-character name: %v", err)
	}
	wsVerEdit(t, pg, tid, doc, "HUM-1", wsVerFirstSection(t, pg, tid, doc), "body", "v3")
}

func wsVerFirstSection(t *testing.T, pg *Postgres, tid, doc string) string {
	t.Helper()
	items, err := pg.DocSubtree(context.Background(), tid, doc, "")
	if err != nil || len(items) < 2 {
		t.Fatalf("subtree: %v", err)
	}
	return items[1].ID
}

// TestWorkspaceDocVersionConcurrent is control 4: 8 writers on one doc,
// each its own actor, mixing text edits, adds, moves, deletes, restores and
// names: no deadlock, the locks contended, versions 1..n with one open at
// most and no dangling snapshot, and the latest version sealed == live.
func TestWorkspaceDocVersionConcurrent(t *testing.T) {
	_, tid := wsVerPG(t)
	ctx := context.Background()
	pg, err := OpenPostgres(ctx, os.Getenv("SPOOL_TEST_PG_DSN"), PoolLimits{MaxConns: 12})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pg.Close)
	doc, _, _ := wsVerDoc(t, pg, tid, "seed", 30)
	var waits atomic.Int64
	wsDocLockWaits = &waits
	t.Cleanup(func() { wsDocLockWaits = nil })
	c := &wsVerConc{pg: pg, tid: tid, doc: doc}
	writers, ops := wsEnvInt("SPOOL_TEST_WSDOC_WRITERS", 8), wsEnvInt("SPOOL_TEST_WSDOC_VERSION_OPS", 150)
	seed := wsSeeds([]int64{205})[0]
	var wg sync.WaitGroup
	for w := 0; w < writers; w++ {
		wg.Add(1)
		go func(w int) {
			defer wg.Done()
			rng := rand.New(rand.NewSource(seed*100 + int64(w)))
			for i := 0; i < ops && c.failed.Load() == nil; i++ {
				c.op(rng, fmt.Sprintf("HUM-%d", 10+w))
			}
		}(w)
	}
	wg.Wait()
	if f := c.failed.Load(); f != nil {
		t.Fatalf("SPOOL_TEST_WSDOC_SEED=%d: %s", seed, *f)
	}
	t.Logf("WSDOC versions concurrent: writers=%d ops=%d committed=%d 412=%d 404=%d other=%d lock_waits=%d deadlock_detected=%d",
		writers, writers*ops, c.n[0].Load(), c.n[1].Load(), c.n[2].Load(), c.n[3].Load(), waits.Load(), c.deadlocks.Load())
	if c.deadlocks.Load() != 0 || waits.Load() == 0 {
		t.Fatalf("SPOOL_TEST_WSDOC_SEED=%d: deadlocks %d (want 0), lock waits %d (want > 0)", seed, c.deadlocks.Load(), waits.Load())
	}
	wsVerHistoryWhole(t, pg, tid, doc)
}

// wsVerHistoryWhole: versions 1..n, at most one open, every tree sha has
// its snapshot, the doc's invariants hold, and the latest version sealed
// equals the live doc.
func wsVerHistoryWhole(t *testing.T, pg *Postgres, tid, doc string) {
	t.Helper()
	rows := wsVerRows(t, pg, tid, doc)
	open := 0
	for i, v := range rows {
		if v.no != int64(i+1) {
			t.Fatalf("version numbers have a hole at %d: %d", i+1, v.no)
		}
		if v.open {
			open++
		}
	}
	var dangling int
	if err := pg.queryRowTenant(context.Background(), tid, `SELECT count(*) FROM workspace_doc_version v,
			jsonb_each(v.tree) e WHERE v.doc_id = $1 AND NOT EXISTS (SELECT 1 FROM workspace_doc_item_snap s
			WHERE s.doc_id = v.doc_id AND s.content_sha = e.value->>'s')`, []any{doc}, &dangling); err != nil {
		t.Fatal(err)
	}
	if open > 1 || dangling != 0 {
		t.Fatalf("%d open versions (want <= 1), %d tree entries without a snapshot (want 0)", open, dangling)
	}
	if msg := wsCheck(context.Background(), pg, tid, doc); msg != "" {
		t.Fatalf("invariants: %s", msg)
	}
	last := rows[len(rows)-1]
	if last.open {
		wsVerLabel(t, pg, tid, doc, last.no, "final", "check")
	}
	if msg := wsVerSameTree(wsVerTree(t, pg, tid, doc, last.no), wsVerLiveTree(t, pg, tid, doc)); msg != "" {
		t.Fatalf("latest version v%d (of %d) != live: %s", last.no, len(rows), msg)
	}
	t.Logf("WSDOC versions history: %d versions, latest == live", len(rows))
}

type wsVerConc struct {
	pg        *Postgres
	tid, doc  string
	n         [4]atomic.Int64 // committed, 412, 404, refused / not in version
	deadlocks atomic.Int64
	failed    atomic.Pointer[string]
}

// op is one random write by actor on a fresh read of the doc.
func (c *wsVerConc) op(rng *rand.Rand, actor string) {
	ctx := WithDocActor(context.Background(), actor)
	items, err := c.pg.DocSubtree(ctx, c.tid, c.doc, "")
	if err != nil {
		c.fail("read: %v", err)
		return
	}
	it, to := items[rng.Intn(len(items))], items[rng.Intn(len(items))]
	switch k := rng.Intn(100); {
	case k < 45:
		_, err = c.pg.DocItemUpdateField(ctx, c.tid, c.doc, it.ID, "body", fmt.Sprintf("%s-%d", actor, rng.Int()), it.Rev)
	case k < 60:
		_, err = c.pg.DocItemAdd(ctx, c.tid, DocItemAddReq{DocID: c.doc, Anchor: to.ID, Where: DocChild, Title: actor, Actor: actor})
	case k < 75:
		_, err = c.pg.DocItemMove(ctx, c.tid, DocItemMoveReq{DocID: c.doc, ItemID: it.ID, Parent: to.ID, Ord: rng.Intn(3), Actor: actor})
	case k < 82:
		_, err = c.pg.DocItemDeleteSubtree(ctx, c.tid, c.doc, 0, it.ID, actor)
	case k < 92:
		err = c.restore(ctx, rng, actor, it.ID)
	default:
		_, err = c.pg.DocVersionSetLabel(ctx, c.tid, DocVersionLabelReq{DocID: c.doc, Version: c.someVersion(ctx, rng), Label: actor})
	}
	c.outcome(err)
}

func (c *wsVerConc) someVersion(ctx context.Context, rng *rand.Rand) int64 {
	l, err := c.pg.DocVersionsList(ctx, c.tid, DocVersionListReq{DocID: c.doc, Limit: 1})
	if err != nil || len(l.Versions) == 0 {
		return 1
	}
	return 1 + rng.Int63n(l.Versions[0].VersionNo)
}

func (c *wsVerConc) restore(ctx context.Context, rng *rand.Rand, actor, item string) error {
	q := DocVersionRestoreReq{DocID: c.doc, Version: c.someVersion(ctx, rng), Scope: DocRestoreDoc, Actor: actor}
	if rng.Intn(2) == 0 {
		q.Scope, q.ItemID = DocRestoreSection, item
	}
	_, err := c.pg.DocVersionRestore(ctx, c.tid, q)
	return err
}

func (c *wsVerConc) fail(format string, args ...any) {
	msg := fmt.Sprintf(format, args...)
	c.failed.CompareAndSwap(nil, &msg)
}

func (c *wsVerConc) outcome(err error) {
	switch {
	case err == nil:
		c.n[0].Add(1)
	case errors.Is(err, ErrDocStale):
		c.n[1].Add(1)
	case errors.Is(err, ErrNotFound):
		c.n[2].Add(1)
	case errors.Is(err, ErrDocRefused), errors.Is(err, ErrDocItemNotInVersion):
		c.n[3].Add(1)
	case sqlState(err) == "40P01":
		c.deadlocks.Add(1)
	default:
		c.fail("an outcome outside the expected: %v", err)
	}
}

// TestWorkspaceDocVersionDeleteRace is control 7: a sealing text edit
// (another actor, so it inserts under the doc FK) holds its item and waits
// for lock 205 while a plain DELETE FROM workspace_doc outside lock 113
// (the channel move's, the namespace's) waits too. With the doc FOR KEY
// SHARE first both commit; without it the delete holds the doc row, waits
// for the item, and the seal's FK check waits for the doc row: 40P01. A
// save racing a committed delete is a 404.
func TestWorkspaceDocVersionDeleteRace(t *testing.T) {
	pg, tid := wsVerPG(t)
	ctx := context.Background()
	doc, _, secs := wsVerDoc(t, pg, tid, "HUM-1", 2)
	hold, err := pg.Pool().Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer hold.Rollback(ctx) //nolint:errcheck // a missed wait below: pg.Close waits for every open transaction
	if _, err := hold.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended($1, 205))`, doc); err != nil {
		t.Fatal(err)
	}
	edit, del := make(chan error, 1), make(chan error, 1)
	go func() { edit <- wsVerEditErr(pg, tid, doc, "HUM-2", secs[0], "body", "racing the delete") }()
	wsVerWaitLock(t, pg, `%hashtextextended($1, 205)%`)
	go func() { del <- wsVerDeleteDoc(pg, tid, doc, nil, nil) }()
	wsVerWaitLock(t, pg, `DELETE FROM workspace_doc WHERE id = $1%`)
	if err := hold.Commit(ctx); err != nil {
		t.Fatal(err)
	}
	e, d := <-edit, <-del
	if sqlState(e) == "40P01" || sqlState(d) == "40P01" || e != nil || d != nil {
		t.Fatalf("a sealing save racing a doc delete: save %v, delete %v; want both committed, no 40P01", e, d)
	}
	if _, err := pg.DocItemUpdateField(WithDocActor(ctx, "HUM-2"), tid, doc, secs[1], "body", "after", 1); !errors.Is(err, ErrNotFound) {
		t.Fatalf("a save after the delete committed: %v, want 404", err)
	}
	doc2, _, secs2 := wsVerDoc(t, pg, tid, "HUM-1", 1)
	held, release := make(chan struct{}), make(chan struct{})
	letGo := sync.OnceFunc(func() { close(release) })
	defer letGo() // on every way out: pg.Close waits for the delete
	go func() { del <- wsVerDeleteDoc(pg, tid, doc2, held, release) }()
	select {
	case <-held:
	case d := <-del:
		t.Fatalf("the delete ended before it held the doc row: %v", d)
	case <-time.After(wsVerWaitCap):
		t.Fatalf("the delete did not hold the doc row within %s", wsVerWaitCap)
	}
	go func() { edit <- wsVerEditErr(pg, tid, doc2, "HUM-2", secs2[0], "body", "racing") }()
	wsVerWaitLock(t, pg, `SELECT 1 FROM workspace_doc WHERE id = $1 FOR KEY SHARE%`)
	letGo()
	if d, e := <-del, <-edit; d != nil || !errors.Is(e, ErrDocNotFound) {
		t.Fatalf("a save racing an uncommitted delete: delete %v, save %v; want the save ErrDocNotFound (404)", d, e)
	}
}

// wsVerDeleteDoc deletes doc as the four deleters outside lock 113 do (the
// doc row deleted with no doc lock, its rdb 0165 node gap closed); with
// release it closes held once the DELETE has run, and holds the transaction
// open until release closes. Only the caller of the DELETE knows that it ran:
// pgx prepares it first, and between the two pg_stat_activity already shows
// "idle in transaction" with its text, the doc row not locked yet.
func wsVerDeleteDoc(pg *Postgres, tid, doc string, held, release chan struct{}) error {
	ctx := context.Background()
	return pg.inTenant(ctx, tid, func(tx pgx.Tx) error {
		gap, err := docNodeGapOpen(ctx, tx, tid, doc)
		if err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `DELETE FROM workspace_doc WHERE id = $1`, doc); err != nil {
			return err
		}
		if release != nil {
			close(held)
			<-release
		}
		return gap.close(ctx, tx)
	})
}

// wsVerWaitCap bounds a wait of the delete race; it is a cap, not the wait.
const wsVerWaitCap = 30 * time.Second

// wsVerWaitLock waits until a backend of this database (the server holds the
// other suites' too) runs a statement like pattern and waits on a lock: the
// event, never a nap.
func wsVerWaitLock(t *testing.T, pg *Postgres, pattern string) {
	t.Helper()
	deadline := time.Now().Add(wsVerWaitCap)
	for time.Now().Before(deadline) {
		var n int
		if err := pg.Pool().QueryRow(context.Background(), `SELECT count(*) FROM pg_stat_activity
			WHERE datname = current_database() AND wait_event_type = 'Lock' AND query LIKE $1`, pattern).Scan(&n); err != nil {
			t.Fatal(err)
		}
		if n > 0 {
			return
		}
		wsVerPollPause()
	}
	t.Fatalf("no backend reached %q within %s", pattern, wsVerWaitCap)
}

// wsVerPollPause is the gap between two polls of pg_stat_activity: the
// wait is on the event (a backend waiting on its lock), bounded by
// wsVerWaitCap, as wait_event in the bash tests.
func wsVerPollPause() { time.Sleep(5 * time.Millisecond) }

// TestWorkspaceDocVersionSealTiming (spec 205 2.3.1, row V2 Done): a seal
// in the save path, timed by its doc.version.seal line: each save by the
// other actor seals the session before it. 500 items: the median seal_ms
// under 50 ms, enforced only with SPOOL_TEST_WSDOC_TIMING_GATE=1 (a loaded
// shared runner prints it; a red there is re-measured on a quiet box
// first, as spec 113's timing test). 11,111 items: printed only.
func TestWorkspaceDocVersionSealTiming(t *testing.T) {
	pg, tid := wsVerPG(t)
	seals := wsVerSeals(t)
	n := wsEnvInt("SPOOL_TEST_WSDOC_TIMING_N", 5)
	enforce := os.Getenv("SPOOL_TEST_WSDOC_TIMING_GATE") == "1"
	for _, c := range []struct {
		name  string
		build func() wsTimingDoc
		gate  time.Duration
	}{
		{"500", func() wsTimingDoc { return wsBuildWide(t, pg, tid, 500) }, 50 * time.Millisecond},
		{"11111-fanout10", func() wsTimingDoc { return wsBuildFanout(t, pg, tid) }, 0},
	} {
		d := c.build()
		items := wsLevel(t, pg, tid, d.doc, "1")
		var save, seal []time.Duration
		for i := 0; i <= n; i++ {
			start := time.Now()
			wsVerEdit(t, pg, tid, d.doc, fmt.Sprintf("timing-%d", i%2), items[i%len(items)], "body", fmt.Sprint(i))
			took := time.Since(start)
			all := seals()
			if i == 0 {
				continue // the create session's first edit by another actor: the warm-up
			}
			save, seal = append(save, took), append(seal, time.Duration(all[len(all)-1].SealMs*float64(time.Millisecond)))
		}
		ms, mx := wsMedMax(seal)
		ss, _ := wsMedMax(save)
		t.Logf("WSDOC version seal %-15s box load %s n=%d seal median=%6.2f ms max=%6.2f ms (save with seal median %6.2f ms) ceiling %s",
			c.name, wsLoad(), n, wsMs(ms), wsMs(mx), wsMs(ss), wsCeilingText(c.gate))
		if enforce && c.gate > 0 && ms > c.gate {
			t.Errorf("%s: seal median %.2f ms > %.0f ms", c.name, wsMs(ms), wsMs(c.gate))
		}
	}
}

func wsMedMax(d []time.Duration) (time.Duration, time.Duration) {
	sort.Slice(d, func(a, b int) bool { return d[a] < d[b] })
	return d[len(d)/2], d[len(d)-1]
}
