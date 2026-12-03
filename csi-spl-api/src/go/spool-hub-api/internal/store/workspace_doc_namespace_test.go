package store

import (
	"context"
	"errors"
	"fmt"
	"testing"

	"github.com/jackc/pgx/v5"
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

		// Namespace B: a folder and a doc in it, under B's own root.
		rootB, err := docNodeLockRoot(ctx, tx, tenant, nsB)
		if err != nil {
			return fmt.Errorf("root of B: %w", err)
		}
		folderB, err := docFolderCreateTx(ctx, tx, tenant, DocFolder{Parent: rootB, Name: "b"})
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
