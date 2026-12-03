package store

import (
	"context"
	"errors"
	"fmt"

	"github.com/jackc/pgx/v5"
)

// The Qto document namespaces in the store (spec 137 namespaces.md, row
// NS-2). rdb 0349 gave every workspace_doc and workspace_doc_node a
// namespace_id and made the nested set one per (workspace, namespace), each
// under its own hidden root. The store names the namespace on every write,
// so nothing leans on 0349's old-pod fill (workspace_doc_ns_compat, retired
// by NS-1b), and every structural op locks the root of ITS namespace only.
//
// A request that names no namespace works in the workspace's default one
// (spec 6.2); a node- or document-addressed op works in the namespace of
// that node or document, which never changes (Q4 = A).

// ErrDocNodeCrossNamespace: a move whose new parent sits in another
// namespace of the workspace (Q4 = A: not in v1).
var ErrDocNodeCrossNamespace = fmt.Errorf("%w: cross_namespace_move_unsupported", ErrDocRefused)

// docNamespaceDefault is the workspace's default namespace, made on first
// use for a workspace signed up after rdb 0349 (the INSERT is a no-op, and
// takes no row lock, once it exists).
func docNamespaceDefault(ctx context.Context, tx pgx.Tx, tenant string) (string, error) {
	if _, err := tx.Exec(ctx, `INSERT INTO workspace_doc_namespace (tenant_id, slug, title, description, is_default)
		VALUES ($1, 'default', CASE WHEN $1 = 'system' THEN 'Repository docs' ELSE 'Default' END, '', true)
		ON CONFLICT (tenant_id) WHERE is_default DO NOTHING`, tenant); err != nil {
		return "", err
	}
	var ns string
	err := tx.QueryRow(ctx, `SELECT id::text FROM workspace_doc_namespace
		WHERE tenant_id = $1 AND is_default`, tenant).Scan(&ns)
	return ns, err
}

// docNamespaceDefaultRead is docNamespaceDefault for a read: "" while the
// workspace has none yet, nothing written.
func docNamespaceDefaultRead(ctx context.Context, tx pgx.Tx, tenant string) (string, error) {
	var ns string
	err := tx.QueryRow(ctx, `SELECT id::text FROM workspace_doc_namespace
		WHERE tenant_id = $1 AND is_default`, tenant).Scan(&ns)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", nil
	}
	return ns, err
}

// docNodeNamespace is the namespace of node, a node of this workspace:
// ErrDocNodeNotFound for no such node (or another workspace's).
func docNodeNamespace(ctx context.Context, tx pgx.Tx, tenant, node string) (string, error) {
	if !isUUID(node) {
		return "", ErrDocNodeNotFound
	}
	var ns string
	err := tx.QueryRow(ctx, `SELECT namespace_id::text FROM workspace_doc_node
		WHERE tenant_id = $1 AND id = $2`, tenant, node).Scan(&ns)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrDocNodeNotFound
	}
	return ns, err
}

// docNodePlaceNamespace is the namespace a new node goes to: parent's, or
// the default one for parent "" (the root).
func docNodePlaceNamespace(ctx context.Context, tx pgx.Tx, tenant, parent string) (string, error) {
	if parent == "" {
		return docNamespaceDefault(ctx, tx, tenant)
	}
	return docNodeNamespace(ctx, tx, tenant, parent)
}
