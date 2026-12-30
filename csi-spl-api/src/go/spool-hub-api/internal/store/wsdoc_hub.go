package store

import (
	"context"
	"encoding/json"
	"time"

	"github.com/jackc/pgx/v5"
)

// The reads the hub API of spec 113 (T004) needs beside T002's ops: the
// document list, one document's head (its rev, item count and root, the
// grid's 20,000-item gate), the item search (spec 100) and the topic link,
// which lives in the hidden root item's attrs.topic_id, written through
// T002's DocItemUpdateField. Read-only, under RLS, one tenant batch each;
// T002's ops in workspace_docs*.go stay unchanged.

// DocHead is one document as the list and the head read return it.
type DocHead struct {
	ID        string
	Title     string
	Desc      string // the meta description (rdb 0164), "" = none
	Rev       int64
	TopicID   string // the linked topic, "" = none
	UpdatedAt time.Time
	Items     int // the item count, the hidden root included
	RootID    string
	RootRev   int64
	RootAttrs json.RawMessage
	// Restricted is the one human who may read it (rdb 0256,
	// workspace_doc_lock.go), "" = the workspace's.
	Restricted  string
	TenantID    string // the owning workspace (spec 114 section 4.4 label)
	NamespaceID string // its namespace (rdb 0349, spec 137 namespaces.md)
}

// DocHit is one search match.
type DocHit struct {
	DocID    string
	ItemID   string
	Title    string
	Rank     float32
	TenantID string // the owning workspace (spec 114 section 4.4 label)
}

// wsDocHeadSQL reads document heads; $1 = one doc id or NULL, $2 = a topic
// id or NULL, $3 = the limit, $4 = the tenant, $5 = namespace ids or NULL (RLS also lets every tenant
// read the system tenant's docs, rdb 0191, and spec 114's share_read will
// admit docs shared with it: a workspace lists only its own, by this filter).
// A list holds no translation, only its source (spec 202 section 3.1 rule 4);
// a read by id does: the hub checked the source first (wsdoc_translation.go).
const wsDocHeadSQL = `SELECT d.id::text, d.title, d.description, d.rev, coalesce(r.attrs->>'topic_id', ''), d.updated_at,
		(SELECT count(*) FROM workspace_doc_item i WHERE i.doc_id = d.id), r.id::text, r.rev, r.attrs,
		coalesce(d.restricted_to_human, ''), d.tenant_id, d.namespace_id::text
	FROM workspace_doc d JOIN workspace_doc_item r ON r.doc_id = d.id AND r.parent_id IS NULL
	WHERE d.tenant_id = $4 AND ($1::uuid IS NULL OR d.id = $1) AND ($2::text IS NULL OR r.attrs->>'topic_id' = $2)
	  AND ($5::uuid[] IS NULL OR d.namespace_id = ANY($5))
	  AND ($1::uuid IS NOT NULL OR NOT EXISTS (SELECT 1 FROM workspace_doc_translation t WHERE t.doc_id = d.id))
	ORDER BY d.updated_at DESC, d.id LIMIT $3`

func (s *Postgres) docHeads(ctx context.Context, tenant string, doc, topic any, limit int, ns []string) ([]DocHead, error) {
	var out []DocHead
	err := s.queryTenantBatch(ctx, tenant, tenantRead{sql: wsDocHeadSQL, args: []any{doc, topic, limit, tenant, ns},
		each: func(r pgx.Rows) error {
			var h DocHead
			err := r.Scan(&h.ID, &h.Title, &h.Desc, &h.Rev, &h.TopicID, &h.UpdatedAt, &h.Items, &h.RootID, &h.RootRev, &h.RootAttrs, &h.Restricted, &h.TenantID, &h.NamespaceID)
			out = append(out, h)
			return err
		}})
	return out, err
}

// DocList is the tenant's documents (topic "" = all, else those linked to
// topic), most recently changed first, at most limit.
func (s *Postgres) DocList(ctx context.Context, tenant, topic string, limit int) ([]DocHead, error) {
	return s.DocListIn(ctx, tenant, topic, limit, nil)
}

// DocListIn is DocList over the documents of namespaces ns only (nil =
// every namespace; an empty non-nil list lists nothing).
func (s *Postgres) DocListIn(ctx context.Context, tenant, topic string, limit int, ns []string) ([]DocHead, error) {
	if ns != nil && len(ns) == 0 {
		return nil, nil
	}
	var t any
	if topic != "" {
		t = topic
	}
	return s.docHeads(ctx, tenant, nil, t, limit, ns)
}

// DocHeadOf is one document's head. Read it BEFORE a children or subtree
// read: a write in between then makes the caller's next op a 412, never an
// op on a tree it did not see. ErrDocNotFound when gone or another tenant's.
func (s *Postgres) DocHeadOf(ctx context.Context, tenant, doc string) (DocHead, error) {
	if !isUUID(doc) {
		return DocHead{}, ErrDocNotFound
	}
	hs, err := s.docHeads(ctx, tenant, doc, nil, 1, nil)
	if err == nil && len(hs) == 0 {
		err = ErrDocNotFound
	}
	if err != nil {
		return DocHead{}, err
	}
	return hs[0], nil
}

// DocSearch matches q against the title and body of the items of doc ("" =
// every document of the tenant), best first, at most limit. It uses spec
// 100's spool_search configuration, so a word matches here as it does in a
// message search and reads the items' index entries (rdb 0227, search_tsv).
// Another tenant's items never match by its i.tenant_id filter, not by RLS
// alone: RLS admits the system tenant's items (rdb 0191) and, with spec 114,
// items of documents shared with this one, which are searched separately.
// A search over every document leaves the translations out (spec 202 section
// 3.1 rule 4): a draft is never a hit.
func (s *Postgres) DocSearch(ctx context.Context, tenant, doc, q string, limit int) ([]DocHit, error) {
	var d any
	if doc != "" {
		if !isUUID(doc) {
			return nil, ErrDocNotFound
		}
		d = doc
	}
	var out []DocHit
	tsv := docItemTSV(s.hasDocSearchTSV(ctx)) // the index entry of rdb 0227, computed before it
	err := s.queryTenantBatch(ctx, tenant, tenantRead{sql: `WITH q AS (SELECT plainto_tsquery('spool_search', $2) AS q)
		SELECT i.doc_id::text, i.id::text, i.title, ts_rank(` + tsv + `, q.q), i.tenant_id
		FROM workspace_doc_item i, q
		WHERE i.tenant_id = $4 AND ($1::uuid IS NULL OR i.doc_id = $1) AND i.parent_id IS NOT NULL
			AND ` + tsv + ` @@ q.q
			AND ($1::uuid IS NOT NULL OR NOT EXISTS (SELECT 1 FROM workspace_doc_translation t WHERE t.doc_id = i.doc_id))
		ORDER BY 4 DESC, 1, 2 LIMIT $3`, args: []any{d, q, limit, tenant},
		each: func(r pgx.Rows) error {
			var h DocHit
			err := r.Scan(&h.DocID, &h.ItemID, &h.Title, &h.Rank, &h.TenantID)
			out = append(out, h)
			return err
		}})
	return out, err
}

// DocTranslationRow is a translation with what the hub shows beside its row
// (spec 202 section 4.2).
type DocTranslationRow struct {
	DocTranslation
	Title string // the translation document's own title
	On    bool   // its language is turned on for the workspace
	Stale bool   // the source moved past the revs it was made from (section 6.3)
}

// DocLangs is a source document's language side.
type DocLangs struct {
	Source   string
	Lang     string // workspace_doc.lang, else the workspace's, else the hub default
	Readable bool   // the subjects may read the source: docReadableSQL
	Rows     []DocTranslationRow
}

// docReadableSQL: the subjects ($3, 'user:<id>', 'agent:<id>', 'role:<name>',
// 'workspace:*') may read document d. No deny of the doc ACL on its node or a
// folder above it (rdb 0192), and every readers allowlist of its namespace
// and the namespaces above names one of them (spec 137, Q2 = A). NULL
// subjects pass no allowlist. restricted_to_human is not here: RLS hides that
// document (rdb 0256).
const docReadableSQL = `(coalesce((SELECT workspace_doc_acl_effect(d.tenant_id, n.id, $3::text[], 'read')
		FROM workspace_doc_node n WHERE n.tenant_id = d.tenant_id AND n.doc_id = d.id), '') <> 'deny'
	AND NOT EXISTS (WITH RECURSIVE up AS (
			SELECT ns.parent_id, ns.rules FROM workspace_doc_namespace ns WHERE ns.tenant_id = d.tenant_id AND ns.id = d.namespace_id
			UNION ALL
			SELECT ns.parent_id, ns.rules FROM workspace_doc_namespace ns JOIN up ON ns.id = up.parent_id WHERE ns.tenant_id = d.tenant_id)
		SELECT 1 FROM up WHERE up.rules->'readers'->>'mode' = 'allowlist'
			AND NOT coalesce(up.rules->'readers'->'subjects' ?| $3::text[], false)))`

const docTranslationRowsSQL = `SELECT x.source_doc_id::text, x.lang, x.doc_id::text, x.source_rev, x.source_item_rev, x.made_by, x.state,
		x.check_run, x.check_rev, x.check_item_rev, x.confirmed_by, x.confirmed_at, x.created_at, x.updated_at,
		tr.title, x.lang = ANY(t.doc_locales),
		d.rev > x.source_rev OR (SELECT coalesce(max(i.rev), 0) FROM workspace_doc_item i WHERE i.doc_id = d.id) > x.source_item_rev
	FROM workspace_doc_translation x JOIN workspace_doc d ON d.id = x.source_doc_id
		JOIN workspace_doc tr ON tr.id = x.doc_id JOIN tenants t ON t.tenant_id = x.tenant_id
	WHERE x.tenant_id = $1 `

func scanDocTranslationRow(r pgx.Rows) (DocTranslationRow, error) {
	var t DocTranslationRow
	err := r.Scan(&t.SourceDocID, &t.Lang, &t.DocID, &t.SourceRev, &t.SourceItemRev, &t.MadeBy, &t.State,
		&t.CheckRun, &t.CheckRev, &t.CheckItemRev, &t.ConfirmedBy, &t.ConfirmedAt, &t.CreatedAt, &t.UpdatedAt,
		&t.Title, &t.On, &t.Stale)
	return t, err
}

// DocLangsOf is source's language, whether subjects may read it, and its
// translations in every state, by language; def is the hub's default locale.
// ErrDocNotFound when source is gone, another tenant's or locked to another
// human.
func (s *Postgres) DocLangsOf(ctx context.Context, tenant, source, def string, subjects []string) (DocLangs, error) {
	if !isUUID(source) {
		return DocLangs{}, ErrDocNotFound
	}
	out := DocLangs{}
	err := s.queryTenantBatch(ctx, tenant,
		tenantRead{sql: `SELECT d.id::text, coalesce(d.lang, t.default_locale, $4), ` + docReadableSQL + `
			FROM workspace_doc d JOIN tenants t ON t.tenant_id = d.tenant_id WHERE d.tenant_id = $1 AND d.id = $2`,
			args: []any{tenant, source, subjects, def},
			each: func(r pgx.Rows) error { return r.Scan(&out.Source, &out.Lang, &out.Readable) }},
		tenantRead{sql: docTranslationRowsSQL + `AND x.source_doc_id = $2 ORDER BY x.lang`, args: []any{tenant, source},
			each: func(r pgx.Rows) error {
				t, err := scanDocTranslationRow(r)
				out.Rows = append(out.Rows, t)
				return err
			}})
	if err == nil && out.Source == "" {
		err = ErrDocNotFound
	}
	return out, err
}

// DocTranslationsIn is the lang translations of those of sources that
// subjects may read, by source id: the titles of a list read in lang.
func (s *Postgres) DocTranslationsIn(ctx context.Context, tenant, lang string, sources, subjects []string) (map[string]DocTranslationRow, error) {
	out := map[string]DocTranslationRow{}
	err := s.queryTenantBatch(ctx, tenant, tenantRead{
		sql:  docTranslationRowsSQL + `AND x.lang = $2 AND x.source_doc_id = ANY($4::uuid[]) AND ` + docReadableSQL,
		args: []any{tenant, lang, subjects, sources},
		each: func(r pgx.Rows) error {
			t, err := scanDocTranslationRow(r)
			out[t.SourceDocID] = t
			return err
		}})
	return out, err
}
