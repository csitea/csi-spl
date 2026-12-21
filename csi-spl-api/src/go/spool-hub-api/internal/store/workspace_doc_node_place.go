package store

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
)

// DocPlace is where one node of the Qto tree sits (SPL-8920, spec 200
// section 6.3): Kind is folder, doc or root, Folders the names of the folders
// from the namespace's root down to it, the node's own name last when it is
// a folder. A document an older hub made without a node is {doc, []}: it
// lists at the top (workspace_doc_nodes.go), so it sits in no folder.
type DocPlace struct {
	Kind    string
	Folders []string
}

// docPlaceSQL reads a node ($2 = its id, or with $3 its document's id) and
// the names of its folder ancestors in nested-set order, in its own
// namespace (rdb 0349). The node's own name is appended by DocPlaceOf.
const docPlaceSQL = `SELECT n.kind, COALESCE(n.name, ''),
		COALESCE(ARRAY(SELECT a.name FROM workspace_doc_node a
		  WHERE a.tenant_id = n.tenant_id AND a.namespace_id = n.namespace_id
		    AND a.kind = 'folder' AND a.lft < n.lft AND a.rgt > n.rgt
		  ORDER BY a.lft), '{}')
	FROM workspace_doc_node n
	WHERE n.tenant_id = $1 AND (CASE WHEN $3 THEN n.doc_id = $2::uuid ELSE n.id = $2::uuid END)`

// DocPlaceOf is the place of ref in tenant: a node id, or with byDoc a
// document id. "" is the root. A ref that names no node is ErrDocNodeNotFound
// for a node, and {doc, []} for a document (no node: an older hub's, or none
// at all; the write it guards answers its own 404).
func (s *Postgres) DocPlaceOf(ctx context.Context, tenant, ref string, byDoc bool) (DocPlace, error) {
	if ref == "" {
		return DocPlace{Kind: "root", Folders: []string{}}, nil
	}
	if !isUUID(ref) {
		if byDoc {
			return DocPlace{Kind: "doc", Folders: []string{}}, nil
		}
		return DocPlace{}, ErrDocNodeNotFound
	}
	var p DocPlace
	var name string
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, docPlaceSQL, tenant, ref, byDoc).Scan(&p.Kind, &name, &p.Folders)
	})
	switch {
	case errors.Is(err, pgx.ErrNoRows) && byDoc:
		return DocPlace{Kind: "doc", Folders: []string{}}, nil
	case errors.Is(err, pgx.ErrNoRows):
		return DocPlace{}, ErrDocNodeNotFound
	case err != nil:
		return DocPlace{}, err
	}
	if p.Kind == "folder" {
		p.Folders = append(p.Folders, name)
	}
	return p, nil
}
