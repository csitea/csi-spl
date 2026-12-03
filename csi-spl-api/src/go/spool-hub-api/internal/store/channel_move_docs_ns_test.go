// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"fmt"
	"testing"

	"github.com/jackc/pgx/v5"
)

// Spec 137 namespaces.md, build row NS-2 (SPL-7207), the channel move and
// copy of a Qto doc per namespace (5.4). Postgres only. W1..W3 of the R7
// review of NS-2 part 1:
//   - the move locks <SRC>'s namespace roots before it reads the doc nodes'
//     bounds (n=1): after srcDocNodes another transaction's FOR UPDATE NOWAIT
//     on the root is 55P03. CONTROL: the same NOWAIT before it gets the lock.
//   - a move from a <SRC> whose docs sit in two namespaces (n=1 doc of B
//     moved, A and the rest of B staying), on the schema NS-1b leaves (no
//     compat trigger): A's bounds unchanged, B's gap closed, the doc and its
//     node in <DST>'s default namespace, every tree passes the deferred check.
//   - a copy on that schema (n=1): the copy and its node in <DST>'s default
//     namespace.

// ns2RunInTx runs fn in a rolled-back transaction on the NS-1b schema, in
// operator scope, as the move and the copy run.
func ns2RunInTx(ctx context.Context, t *testing.T, pg *Postgres, fn func(pgx.Tx) error) {
	t.Helper()
	err := ns1aRolledBack(ctx, t, pg, "", func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, ns2PostNS1b); err != nil {
			return fmt.Errorf("NS-1b schema: %w", err)
		}
		return fn(tx)
	})
	if err != nil {
		t.Fatal(err)
	}
}

// ns2DocNS is the namespace of tenant's doc and of its node, "doc node".
func ns2DocNS(ctx context.Context, tx pgx.Tx, tenant, doc string) (string, error) {
	var out string
	err := tx.QueryRow(ctx, `SELECT d.namespace_id::text || ' ' || n.namespace_id::text FROM workspace_doc d
		JOIN workspace_doc_node n ON n.tenant_id = d.tenant_id AND n.doc_id = d.id
		WHERE d.tenant_id = $1 AND d.id = $2::uuid`, tenant, doc).Scan(&out)
	return out, err
}

func TestChannelMoveDocsLockBeforeRead(t *testing.T) {
	f := seedMove(t)
	ctx := context.Background()
	doc := seedMoveDoc(t, f, "moves")
	nowait := func() error {
		return f.pg.asOperator(ctx, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, `SELECT 1 FROM workspace_doc_node WHERE tenant_id = $1 AND kind = 'root' FOR UPDATE NOWAIT`, f.src)
			return err
		})
	}
	err := ns1aRolledBack(ctx, t, f.pg, "", func(tx pgx.Tx) error {
		if err := nowait(); err != nil {
			return fmt.Errorf("CONTROL: the root is free before the read: %w", err)
		}
		m := &pgMove{ctx: ctx, tx: tx, req: f.req(), res: &ChannelMoveResult{}, cols: map[string][]string{}, b: ChannelMoveBinds{Docs: []string{doc}}}
		nodes, err := m.srcDocNodes()
		if err != nil {
			return err
		}
		if len(nodes) != 1 {
			return fmt.Errorf("srcDocNodes read %d nodes, want 1", len(nodes))
		}
		if code, _ := ns1aErr(t, nowait()); code != "55P03" {
			t.Errorf("after srcDocNodes another transaction locks <SRC>'s root (%q), want 55P03: the bounds are read unlocked", code)
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
}

func TestChannelMoveDocsTwoNamespaces(t *testing.T) {
	f := seedMove(t)
	ctx := context.Background()
	seedMoveDoc(t, f, "stays in A, left")
	seedMoveDoc(t, f, "stays in A, right")
	defSrc := ns1aDefault(ctx, t, f.pg, f.src)
	ns2RunInTx(ctx, t, f.pg, func(tx pgx.Tx) error {
		var nsB string
		if err := tx.QueryRow(ctx, `INSERT INTO workspace_doc_namespace (tenant_id, slug, title)
			VALUES ($1, 'team', 'Team') RETURNING id::text`, f.src).Scan(&nsB); err != nil {
			return err
		}
		rootB, err := docNodeLockRoot(ctx, tx, f.src, nsB)
		if err != nil {
			return fmt.Errorf("root of B: %w", err)
		}
		folderB, err := docFolderCreateTx(ctx, tx, f.src, DocFolder{Parent: rootB, Name: "b"})
		if err != nil {
			return fmt.Errorf("folder in B: %w", err)
		}
		moved, _, err := docCreateTx(ctx, tx, f.src, docNew{folder: folderB, title: "moves, from B", actor: f.both})
		if err != nil {
			return fmt.Errorf("doc in B: %w", err)
		}
		if _, _, err := docCreateTx(ctx, tx, f.src, docNew{folder: folderB, title: "stays in B", actor: f.both}); err != nil {
			return fmt.Errorf("2nd doc in B: %w", err)
		}
		boundsA := ns2Bounds(ctx, t, tx, f.src, defSrc)
		req := f.req()
		req.RuleDoc = moved
		res := ChannelMoveResult{Copied: map[string]int{}, Deleted: map[string]int{}, NewKeys: map[string]string{}}
		if err := (&pgMove{ctx: ctx, tx: tx, req: req, res: &res, cols: map[string][]string{}}).mvRun(); err != nil {
			return fmt.Errorf("move of B's doc: %w", err)
		}
		if len(res.Binds.Docs) != 1 || res.Binds.Docs[0] != moved {
			return fmt.Errorf("the set's docs %v, want B's doc", res.Binds.Docs)
		}
		if _, err := tx.Exec(ctx, `SET CONSTRAINTS ALL IMMEDIATE`); err != nil {
			return fmt.Errorf("nested-set check after the move: %w", err)
		}
		if after := ns2Bounds(ctx, t, tx, f.src, defSrc); fmt.Sprint(after) != fmt.Sprint(boundsA) {
			t.Errorf("namespace A changed by the move of B's doc:\nbefore %v\nafter  %v", boundsA, after)
		}
		var rgtB, docsB int
		if err := tx.QueryRow(ctx, `SELECT rgt, doc_count FROM workspace_doc_node WHERE tenant_id = $1 AND id = $2::uuid`, f.src, rootB).Scan(&rgtB, &docsB); err != nil {
			return err
		}
		if rgtB != 6 || docsB != 1 {
			t.Errorf("B's root rgt %d docs %d; want 6, 1 (folder b and the staying doc)", rgtB, docsB)
		}
		defDst, err := docNamespaceDefaultRead(ctx, tx, f.dst)
		if err != nil {
			return err
		}
		got, err := ns2DocNS(ctx, tx, f.dst, moved)
		if err != nil {
			return fmt.Errorf("the doc in <DST>: %w", err)
		}
		if want := defDst + " " + defDst; got != want {
			t.Errorf("the moved doc and node in namespaces %q, want <DST>'s default %q", got, want)
		}
		return nil
	})
}

func TestChannelCopyDocsPostNS1b(t *testing.T) {
	f := seedCopy(t)
	ctx := context.Background()
	ns2RunInTx(ctx, t, f.pg, func(tx pgx.Tx) error {
		req := f.req()
		res := ChannelCopyResult{ChannelMoveResult: ChannelMoveResult{MoveID: req.MoveID, Copied: map[string]int{}, Deleted: map[string]int{}, NewKeys: map[string]string{}},
			IDs: map[string]string{}}
		mv := ChannelMoveApplyRequest{ChannelMovePlanRequest: req.ChannelMovePlanRequest, MoveID: req.MoveID, GoMsgID: req.GoMsgID, StartedBy: req.StartedBy}
		c := &pgCopy{pgMove: &pgMove{ctx: ctx, tx: tx, req: mv, res: &res.ChannelMoveResult, cols: map[string][]string{}}, creq: req, out: &res}
		if err := c.cpRun(); err != nil {
			return fmt.Errorf("copy: %w", err)
		}
		if _, err := tx.Exec(ctx, `SET CONSTRAINTS ALL IMMEDIATE`); err != nil {
			return fmt.Errorf("nested-set check after the copy: %w", err)
		}
		doc, ok := res.IDs[f.doc]
		if !ok {
			return fmt.Errorf("the doc is not in the map: %v", res.Binds.Docs)
		}
		defDst, err := docNamespaceDefaultRead(ctx, tx, f.dst)
		if err != nil {
			return err
		}
		got, err := ns2DocNS(ctx, tx, f.dst, doc)
		if err != nil {
			return fmt.Errorf("the copy in <DST>: %w", err)
		}
		if want := defDst + " " + defDst; got != want {
			t.Errorf("the copied doc and node in namespaces %q, want <DST>'s default %q", got, want)
		}
		return nil
	})
}
