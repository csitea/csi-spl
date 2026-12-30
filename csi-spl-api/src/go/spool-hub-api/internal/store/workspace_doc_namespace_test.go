package store

import (
	"context"
	"errors"
	"fmt"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/csitea/csi-spl/spool-hub-api/internal/search"
)

// Spec 137 namespaces.md, build row NS-2 (SPL-7207): the store's nested-set
// ops work in ONE namespace's tree. Postgres only. The case runs in one
// rolled-back transaction on the schema NS-1b leaves (the legacy one-root
// index, the compat trigger and its function dropped), so a write that names
// no namespace_id fails 23502, and a second root per workspace is allowed:
//   - two trees (n=1 workspace, 2 namespaces, B's root rgt 10 past every
//     bound A shifts): folder create, doc create in a
//     folder, move, recursive folder delete and doc delete in namespace A
//     leave every bound and counter of namespace B as it was, both roots sit
//     at lft 1, and the deferred workspace_doc_node_ns check passes (SET
//     CONSTRAINTS ALL IMMEDIATE). CONTROLS: the pre-NS-2 append shift and
//     doc delete gap close (no namespace filter) are each refused, by that
//     check or by the leaf check on B's shifted docs.
//   - cross-namespace move (n=1): a node of B under a folder of A is
//     ErrDocNodeCrossNamespace (Q4 = A) and writes nothing.

// testDocNS is tenant's default namespace, made if missing: a fixture that
// writes workspace_doc or workspace_doc_node rows names it (NS-2; NS-1b drops
// the fill that named it for them).
func testDocNS(ctx context.Context, t *testing.T, tx pgx.Tx, tenant string) string {
	t.Helper()
	ns, err := docNamespaceDefault(ctx, tx, tenant)
	if err != nil {
		t.Fatal(err)
	}
	return ns
}

// ns2Bounds is one namespace's nodes as "id lft rgt" lines, in lft order,
// plus its root's counters.
func ns2Bounds(ctx context.Context, t *testing.T, tx pgx.Tx, tenant, ns string) []string {
	t.Helper()
	rows, err := tx.Query(ctx, `SELECT id::text || ' ' || lft || ' ' || rgt || ' ' || doc_count || ' ' || folder_count
		FROM workspace_doc_node WHERE tenant_id = $1 AND namespace_id = $2::uuid ORDER BY lft`, tenant, ns)
	if err != nil {
		t.Fatal(err)
	}
	out, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		t.Fatal(err)
	}
	return out
}

// ns2PostNS1b drops what migration 2 (NS-1b) drops, in tx.
const ns2PostNS1b = `DROP INDEX workspace_doc_node_one_root;
	DROP TRIGGER workspace_doc_ns_compat ON workspace_doc;
	DROP TRIGGER workspace_doc_ns_compat ON workspace_doc_node;
	DROP FUNCTION workspace_doc_ns_compat_fill()`

// ns2RefusedInB: err is the refusal of a shift that broke namespace B's
// tree, by the deferred nested-set check or by the leaf check on its docs.
func ns2RefusedInB(t *testing.T, what string, err error) {
	t.Helper()
	if _, c := ns1aErr(t, err); c != "workspace_doc_node_ns" && c != "workspace_doc_node_leaf" {
		t.Errorf("CONTROL: %s gave %v (constraint %q), want workspace_doc_node_ns or _leaf", what, err, c)
	}
}

func TestWorkspaceDocNamespaceTrees(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	tenant := newTenant(t, pg)
	def := ns1aSeedDefault(ctx, t, pg, tenant)

	err := ns1aRolledBack(ctx, t, pg, "", func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, ns2PostNS1b); err != nil {
			return fmt.Errorf("NS-1b schema: %w", err)
		}
		if _, err := tx.Exec(ctx, `SELECT set_config('app.rls_scope', '', true)`); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, pgScopeTenant, tenant); err != nil {
			return err
		}
		var nsB string
		if err := tx.QueryRow(ctx, `INSERT INTO workspace_doc_namespace (tenant_id, slug, title)
			VALUES ($1, 'team', 'Team') RETURNING id::text`, tenant).Scan(&nsB); err != nil {
			return err
		}

		// Namespace B: a folder at its root (made on first use) and a doc in it.
		folderB, err := docFolderCreateTx(ctx, tx, tenant, DocFolder{Namespace: nsB, Name: "b"})
		if err != nil {
			return fmt.Errorf("folder in B: %w", err)
		}
		docB, _, err := docCreateTx(ctx, tx, tenant, docNew{folder: folderB, title: "in B", actor: "t"})
		if err != nil {
			return fmt.Errorf("doc in B: %w", err)
		}
		// Two more docs, so B's bounds (root rgt 10) reach past every gap A
		// closes: an unfiltered shift in A would move them.
		for _, title := range []string{"in B 2", "in B 3"} {
			if _, _, err := docCreateTx(ctx, tx, tenant, docNew{folder: folderB, title: title, actor: "t"}); err != nil {
				return fmt.Errorf("doc %q in B: %w", title, err)
			}
		}
		before := ns2Bounds(ctx, t, tx, tenant, nsB)

		// Namespace A (the default, parent ""): every structural op.
		folderA, err := docFolderCreateTx(ctx, tx, tenant, DocFolder{Name: "a"})
		if err != nil {
			return fmt.Errorf("folder in A: %w", err)
		}
		folderA2, err := docFolderCreateTx(ctx, tx, tenant, DocFolder{Name: "a2"})
		if err != nil {
			return fmt.Errorf("2nd folder in A: %w", err)
		}
		doc1, _, err := docCreateTx(ctx, tx, tenant, docNew{folder: folderA, title: "one", actor: "t"})
		if err != nil {
			return fmt.Errorf("doc in A: %w", err)
		}
		doc2, _, err := docCreateTx(ctx, tx, tenant, docNew{title: "two", actor: "t"})
		if err != nil {
			return fmt.Errorf("doc at A's root: %w", err)
		}
		var node1 string
		if err := tx.QueryRow(ctx, `SELECT id::text FROM workspace_doc_node WHERE doc_id = $1`, doc1).Scan(&node1); err != nil {
			return err
		}
		if err := docNodeMoveTx(ctx, tx, tenant, DocNodeMoveReq{Node: node1, Parent: folderA2}); err != nil {
			return fmt.Errorf("move in A: %w", err)
		}
		if _, err := docFolderCreateTx(ctx, tx, tenant, DocFolder{Parent: folderA, Name: "inner"}); err != nil {
			return fmt.Errorf("sub-folder in A: %w", err)
		}
		if _, err := docFolderDeleteTx(ctx, tx, tenant, folderA, true); err != nil {
			return fmt.Errorf("recursive folder delete in A: %w", err)
		}
		gap, err := docNodeGapOpen(ctx, tx, tenant, doc2)
		if err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `DELETE FROM workspace_doc WHERE id = $1`, doc2); err != nil {
			return err
		}
		if err := gap.close(ctx, tx); err != nil {
			return fmt.Errorf("doc delete gap in A: %w", err)
		}
		if _, err := tx.Exec(ctx, `SET CONSTRAINTS ALL IMMEDIATE`); err != nil {
			return fmt.Errorf("nested-set check after the ops in A: %w", err)
		}
		if after := ns2Bounds(ctx, t, tx, tenant, nsB); fmt.Sprint(after) != fmt.Sprint(before) {
			t.Errorf("namespace B changed by ops in A:\nbefore %v\nafter  %v", before, after)
		}
		var roots, lft1 int
		if err := tx.QueryRow(ctx, `SELECT count(*), count(*) FILTER (WHERE lft = 1) FROM workspace_doc_node
			WHERE tenant_id = $1 AND kind = 'root'`, tenant).Scan(&roots, &lft1); err != nil {
			return err
		}
		if roots != 2 || lft1 != 2 {
			t.Errorf("roots = %d, at lft 1 = %d; want 2, 2", roots, lft1)
		}
		var docsA, foldersA int
		if err := tx.QueryRow(ctx, `SELECT doc_count, folder_count FROM workspace_doc_node
			WHERE tenant_id = $1 AND namespace_id = $2::uuid AND kind = 'root'`, tenant, def).Scan(&docsA, &foldersA); err != nil {
			return err
		}
		if docsA != 1 || foldersA != 1 {
			t.Errorf("A's root counts docs %d folders %d; want 1, 1 (doc one in a2)", docsA, foldersA)
		}

		// Cross-namespace move (Q4 = A).
		var nodeB string
		if err := tx.QueryRow(ctx, `SELECT id::text FROM workspace_doc_node WHERE doc_id = $1`, docB).Scan(&nodeB); err != nil {
			return err
		}
		if err := docNodeMoveTx(ctx, tx, tenant, DocNodeMoveReq{Node: nodeB, Parent: folderA2}); !errors.Is(err, ErrDocNodeCrossNamespace) {
			t.Errorf("move of B's doc under A's folder: %v, want ErrDocNodeCrossNamespace", err)
		}
		if after := ns2Bounds(ctx, t, tx, tenant, nsB); fmt.Sprint(after) != fmt.Sprint(before) {
			t.Errorf("namespace B changed by the refused move:\nbefore %v\nafter  %v", before, after)
		}

		// A named namespace: a folder of another one, or none at all.
		if _, _, err := docCreateTx(ctx, tx, tenant, docNew{namespace: nsB, folder: folderA2, title: "x", actor: "t"}); !errors.Is(err, ErrDocNodeCrossNamespace) {
			t.Errorf("doc in B under A's folder: %v, want ErrDocNodeCrossNamespace", err)
		}
		if _, err := docFolderCreateTx(ctx, tx, tenant, DocFolder{Namespace: "00000000-0000-4000-8000-000000000000", Name: "x"}); !errors.Is(err, ErrDocNamespaceNotFound) {
			t.Errorf("folder in an unknown namespace: %v, want ErrDocNamespaceNotFound", err)
		}

		// CONTROL: today's append shift, no namespace filter, in A.
		if _, err := tx.Exec(ctx, `SAVEPOINT ctl`); err != nil {
			return err
		}
		var rgtA int
		if err := tx.QueryRow(ctx, `SELECT rgt FROM workspace_doc_node WHERE id = $1`, folderA2).Scan(&rgtA); err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `UPDATE workspace_doc_node
			SET lft = lft + CASE WHEN lft > $2 THEN 2 ELSE 0 END, rgt = rgt + 2
			WHERE tenant_id = $1 AND rgt >= $2`, tenant, rgtA)
		if err == nil {
			_, err = tx.Exec(ctx, `INSERT INTO workspace_doc_node
				(tenant_id, namespace_id, lft, rgt, parent_id, parent_kind, kind, name)
				VALUES ($1, $2::uuid, $3, $3 + 1, $4::uuid, 'folder', 'folder', 'ctl')`, tenant, def, rgtA, folderA2)
		}
		if err == nil {
			_, err = tx.Exec(ctx, `SET CONSTRAINTS ALL IMMEDIATE`)
		}
		ns2RefusedInB(t, "the unfiltered append shift", err)
		if _, err := tx.Exec(ctx, `ROLLBACK TO SAVEPOINT ctl`); err != nil {
			return err
		}

		// CONTROL: a doc delete gap close in A with no namespace filter
		// (docNodeGap.close before NS-2) reaches B, whose bounds pass A's.
		var rgtA2 int
		if err := tx.QueryRow(ctx, `SELECT rgt FROM workspace_doc_node WHERE id = $1`, node1).Scan(&rgtA2); err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `DELETE FROM workspace_doc WHERE id = $1`, doc1)
		if err == nil {
			_, err = tx.Exec(ctx, `UPDATE workspace_doc_node
				SET lft = lft - CASE WHEN lft > $2 THEN 2 ELSE 0 END, rgt = rgt - 2
				WHERE tenant_id = $1 AND rgt > $2`, tenant, rgtA2)
		}
		if err == nil {
			_, err = tx.Exec(ctx, `SET CONSTRAINTS ALL IMMEDIATE`)
		}
		ns2RefusedInB(t, "the unfiltered gap close", err)
		_, err = tx.Exec(ctx, `ROLLBACK TO SAVEPOINT ctl`)
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
}

// NS-2's namespace ops (spec 7.1 item 1), on the store's API, n=1 workspace:
// create under a parent, sibling slug and reserved top slug refusals, the
// default's protection, move into its own subtree, depth 8, rules
// inheritance (Q2 = A, Q3 = B), and the permanent redirects (Q5 = B, R7 N2):
// a rename writes the subtree's old paths, a second rename still resolves
// them in one hop, another namespace cannot take a retired path (itself or
// as a descendant), taking one's own old path back drops it, and a
// recursive delete takes the subtree, its documents and its redirects.
func TestWorkspaceDocNamespaceOps(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	tenant := newTenant(t, pg)
	mk := func(parent, slug string, rules DocNamespaceRules) DocNamespace {
		t.Helper()
		n, err := pg.DocNamespaceCreate(ctx, tenant, DocNamespaceNew{Parent: parent, Slug: slug, Title: slug, Rules: rules, Actor: "t"})
		if err != nil {
			t.Fatalf("create %s: %v", slug, err)
		}
		return n
	}
	str := func(s string) *string { return &s }
	cust := mk("", "cust", DocNamespaceRules{
		Publish: &DocNamespacePublish{Mode: "none"},
		Readers: &DocNamespaceReaders{Mode: "allowlist", Subjects: []string{"role:admin", "role:developer"}},
	})
	team := mk(cust.ID, "team", DocNamespaceRules{Publish: &DocNamespacePublish{Mode: "wiki", Sync: "mirror"}})
	teamInt := mk(cust.ID, "team-int", DocNamespaceRules{Readers: &DocNamespaceReaders{Mode: "allowlist", Subjects: []string{"role:admin"}}})
	if team.Path != "cust/team" || team.Depth != 2 {
		t.Errorf("team path %q depth %d, want cust/team 2", team.Path, team.Depth)
	}

	// rules: publish overridden freely (Q3 = B), readers narrowed (Q2 = A)
	if e := team.Effective; e.Publish.Value.Mode != "wiki" || e.Publish.Source != team.ID || !e.Readable([]string{"role:developer"}) {
		t.Errorf("team effective %+v: want wiki from itself, readable by role:developer", e)
	}
	if e := teamInt.Effective; e.Publish.Value.Mode != "none" || e.Publish.Source != cust.ID ||
		e.Readable([]string{"role:developer"}) || !e.Readable([]string{"role:admin"}) {
		t.Errorf("team-int effective %+v: want none from cust, admin only", e)
	}

	// refusals
	for name, c := range map[string]struct {
		err  error
		want error
	}{
		"sibling slug": {func() error {
			_, err := pg.DocNamespaceCreate(ctx, tenant, DocNamespaceNew{Parent: cust.ID, Slug: "team", Title: "x"})
			return err
		}(), ErrDocNamespaceSlugTaken},
		"reserved top slug": {func() error {
			_, err := pg.DocNamespaceCreate(ctx, tenant, DocNamespaceNew{Slug: "repo", Title: "x"})
			return err
		}(), ErrDocNamespaceInvalidSlug},
		"bad rules": {func() error {
			_, err := pg.DocNamespaceCreate(ctx, tenant, DocNamespaceNew{Slug: "x", Title: "x",
				Rules: DocNamespaceRules{Naming: &DocNamespaceNaming{DocTitlePattern: "("}}})
			return err
		}(), ErrDocNamespaceBadRules},
		"into own subtree": {func() error {
			_, err := pg.DocNamespaceMove(ctx, tenant, cust.ID, team.ID)
			return err
		}(), ErrDocNamespaceIntoOwnTree},
		"default slug": {func() error {
			all, _ := pg.DocNamespaces(ctx, tenant)
			_, err := pg.DocNamespaceEdit(ctx, tenant, all[0].ID, DocNamespacePatch{Slug: str("other")})
			return err
		}(), ErrDocNamespaceDefaultFixed},
	} {
		if !errors.Is(c.err, c.want) {
			t.Errorf("%s: %v, want %v", name, c.err, c.want)
		}
	}
	deep := team
	for i := 3; i <= 7; i++ {
		deep = mk(deep.ID, fmt.Sprintf("l%d", i), DocNamespaceRules{})
	}
	if _, err := pg.DocNamespaceCreate(ctx, tenant, DocNamespaceNew{Parent: deep.ID, Slug: "l8", Title: "x"}); !errors.Is(err, ErrDocNamespaceDepth) {
		t.Errorf("level 8: %v, want ErrDocNamespaceDepth", err)
	}

	// redirects
	if _, err := pg.DocNamespaceEdit(ctx, tenant, cust.ID, DocNamespacePatch{Slug: str("cust-v2")}); err != nil {
		t.Fatalf("rename cust: %v", err)
	}
	if _, err := pg.DocNamespaceEdit(ctx, tenant, cust.ID, DocNamespacePatch{Slug: str("cust-v3")}); err != nil {
		t.Fatalf("rename cust-v2: %v", err)
	}
	got, from, err := pg.DocNamespaceByPath(ctx, tenant, "cust/team")
	if err != nil || got.ID != team.ID || got.Path != "cust-v3/team" || from != "cust/team" {
		t.Errorf("cust/team -> %q (%s) from %q, %v; want cust-v3/team in one hop", got.Path, got.ID, from, err)
	}
	if _, err := pg.DocNamespaceCreate(ctx, tenant, DocNamespaceNew{Slug: "cust", Title: "x"}); !errors.Is(err, ErrDocNamespaceSlugRedirect) {
		t.Errorf("another namespace taking cust: %v, want ErrDocNamespaceSlugRedirect", err)
	}
	other := mk("", "other", DocNamespaceRules{})
	mk(other.ID, "team", DocNamespaceRules{})
	if _, err := pg.DocNamespaceEdit(ctx, tenant, other.ID, DocNamespacePatch{Slug: str("cust")}); !errors.Is(err, ErrDocNamespaceSlugRedirect) {
		t.Errorf("a rename whose descendant lands on cust/team: %v, want ErrDocNamespaceSlugRedirect", err)
	}
	if _, err := pg.DocNamespaceEdit(ctx, tenant, cust.ID, DocNamespacePatch{Slug: str("cust")}); err != nil {
		t.Fatalf("cust-v3 back to cust: %v", err)
	}
	if got, from, err := pg.DocNamespaceByPath(ctx, tenant, "cust/team"); err != nil || from != "" || got.ID != team.ID {
		t.Errorf("cust/team after the rename back: %s from %q, %v; want live, no redirect", got.ID, from, err)
	}

	// only a descendant's new path is retired: a/q left a when q moved to b,
	// then a itself was deleted, so z -> a is free for z, not for z/q
	a := mk("", "a", DocNamespaceRules{})
	q := mk(a.ID, "q", DocNamespaceRules{})
	b := mk("", "b", DocNamespaceRules{})
	if _, err := pg.DocNamespaceMove(ctx, tenant, q.ID, b.ID); err != nil {
		t.Fatalf("move a/q under b: %v", err)
	}
	if _, err := pg.DocNamespaceDelete(ctx, tenant, a.ID, false); err != nil {
		t.Fatalf("delete the empty a: %v", err)
	}
	z := mk("", "z", DocNamespaceRules{})
	mk(z.ID, "q", DocNamespaceRules{})
	if _, err := pg.DocNamespaceEdit(ctx, tenant, z.ID, DocNamespacePatch{Slug: str("a")}); !errors.Is(err, ErrDocNamespaceSlugRedirect) {
		t.Errorf("z -> a with z/q landing on the retired a/q: %v, want ErrDocNamespaceSlugRedirect", err)
	}
	if got, from, err := pg.DocNamespaceByPath(ctx, tenant, "a/q"); err != nil || got.ID != q.ID || got.Path != "b/q" || from != "a/q" {
		t.Errorf("a/q -> %q from %q, %v; want b/q", got.Path, from, err)
	}

	// delete
	if _, err := pg.DocFolderCreate(ctx, tenant, DocFolder{Name: "f"}); err != nil {
		t.Fatal(err)
	}
	var docs int
	err = pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `WITH d AS (INSERT INTO workspace_doc (tenant_id, namespace_id, title) VALUES ($1, $2, 'in team-int') RETURNING id)
			INSERT INTO workspace_doc_item (tenant_id, doc_id, parent_id, ord) SELECT $1, id, NULL, 1 FROM d`, tenant, teamInt.ID)
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, _, err := pg.DocCreate(ctx, tenant, "in default", "", "t"); err != nil {
		t.Fatal(err)
	}
	if hs, err := pg.DocListIn(ctx, tenant, "", 50, []string{teamInt.ID}); err != nil || len(hs) != 1 || hs[0].NamespaceID != teamInt.ID {
		t.Errorf("DocListIn team-int: %+v, %v; want its 1 document", hs, err)
	}
	if hs, err := pg.DocListIn(ctx, tenant, "", 50, []string{}); err != nil || len(hs) != 0 {
		t.Errorf("DocListIn no namespace: %d documents, %v; want 0", len(hs), err)
	}
	if hs, err := pg.DocList(ctx, tenant, "", 50); err != nil || len(hs) != 2 {
		t.Errorf("DocList: %d documents, %v; want 2 (both namespaces)", len(hs), err)
	}
	if sql, args := searchDocsSQL(tenant, "", SearchQuery{Q: mustParse(t, "x"), Limit: 5}, false, teamInt.ID); !strings.Contains(sql, "d.namespace_id = ANY(") ||
		!slices.ContainsFunc(args, func(a any) bool { v, ok := a.([]string); return ok && slices.Equal(v, []string{teamInt.ID}) }) {
		t.Errorf("searchDocsSQL with a namespace: no namespace filter in %q", sql)
	}
	if sql, _ := searchDocsSQL(tenant, "", SearchQuery{Q: mustParse(t, "x"), Limit: 5}, false); strings.Contains(sql, "d.namespace_id = ANY(") {
		t.Errorf("searchDocsSQL without namespaces filters them: %q", sql)
	}

	var ne *DocNamespaceNotEmptyError
	if _, err := pg.DocNamespaceDelete(ctx, tenant, cust.ID, false); !errors.As(err, &ne) || ne.ChildNamespaces != 7 || ne.Documents != 1 {
		t.Errorf("delete non-empty cust: %v, want 7 namespaces, 1 document", err)
	}
	del, err := pg.DocNamespaceDelete(ctx, tenant, cust.ID, true)
	if err != nil || del.ChildNamespaces != 7 || del.Documents != 1 {
		t.Errorf("recursive delete: %+v, %v", del, err)
	}
	err = pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, `SELECT (SELECT count(*) FROM workspace_doc_namespace_alias WHERE tenant_id = $1 AND old_path LIKE 'cust%')
			+ (SELECT count(*) FROM workspace_doc WHERE tenant_id = $1 AND title = 'in team-int')`, tenant).Scan(&docs)
	})
	if err != nil || docs != 0 {
		t.Errorf("after the delete: %d redirects + documents left, %v; want 0", docs, err)
	}
	if _, err := pg.DocNamespaceCreate(ctx, tenant, DocNamespaceNew{Slug: "cust", Title: "x"}); err != nil {
		t.Errorf("cust after the delete freed it: %v", err)
	}
}

// SearchDocsIn on Postgres (spec 137 namespaces.md 6.2): a word in a
// document of the default namespace and of namespace "ops" is found in both
// with no scope, only in "ops" with ops's id, in neither with an empty
// scope. CONTROL: searchDocsSQL without its namespace_id filter hands the
// default namespace's document back to the "ops" scope.
func TestSearchDocsInNamespaces(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	tenant := newTenant(t, pg)
	w := "zq" + strings.ReplaceAll(uuid4()[:8], "-", "")
	ops, err := pg.DocNamespaceCreate(ctx, tenant, DocNamespaceNew{Slug: "ops", Title: "ops", Actor: "t"})
	if err != nil {
		t.Fatal(err)
	}
	inDef, _, _ := docSeed(t, pg, tenant, "Default doc", "Part", "the "+w+" default text")
	var inOps string
	err = pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		err := tx.QueryRow(ctx, `INSERT INTO workspace_doc (tenant_id, namespace_id, title) VALUES ($1, $2, 'Ops doc') RETURNING id::text`,
			tenant, ops.ID).Scan(&inOps)
		if err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `INSERT INTO workspace_doc_item (tenant_id, doc_id, parent_id, ord, body) VALUES ($1, $2, NULL, 1, $3)`,
			tenant, inOps, "the "+w+" ops text")
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	pq, err := search.Parse(w, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	docsIn := func(ns []string) []string {
		t.Helper()
		rows, err := pg.SearchDocsIn(ctx, tenant, SearchQuery{Q: pq, Now: time.Now(), Viewer: "HUM-1", Limit: 10, Budget: 5 * time.Second}, ns)
		if err != nil {
			t.Fatal(err)
		}
		var out []string
		for _, r := range rows {
			if !slices.Contains(out, r.DocID) {
				out = append(out, r.DocID)
			}
		}
		slices.Sort(out)
		return out
	}
	both := []string{inDef, inOps}
	slices.Sort(both)
	if got := docsIn(nil); !slices.Equal(got, both) {
		t.Errorf("%s, no scope: %v; want both documents %v", w, got, both)
	}
	if got := docsIn([]string{ops.ID}); !slices.Equal(got, []string{inOps}) {
		t.Errorf("%s in ops: %v; want only %s (the default's %s never)", w, got, inOps, inDef)
	}
	if got := docsIn([]string{}); len(got) != 0 {
		t.Errorf("%s in no namespace: %v; want none", w, got)
	}
}
