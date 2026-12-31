package store

import (
	"context"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/csitea/csi-spl/spool-hub-api/internal/i18n"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/search"
)

// The doc section of search (spec 100 section 14, SPL-3337; owner HUM-10 t1
// 4e06a219: "If the search does not include the QTO documents, it must start
// including them"): the sections of the workspace's own Qto documents (rdb
// 0157), matched on their index entries (rdb 0227, search_tsv). A hit is one
// section; the root section stands for the document itself, so it also
// carries the document's title. Who may see a hit is the hub's (the reader's
// docs.read, the open rule of the doctree routes); this statement is pinned
// to the tenant: never another workspace's rows, and never the system
// tenant's repository docs, which RLS lets every scope SELECT (rdb 0191)
// and the WUI has no address for.
//
// Translations (spec 202 section 8, row L3): a match in one is a hit on its
// source document and section, with the match's language. Matches of one
// source in several languages fold into one language: the reading language
// (WithDocSearchLang), else the source's, else the first by code. A
// translation is searched only when its language is turned on, its source is
// the viewer's to read (docReadableSQL, from the viewer's stored roles), and
// it is published or the viewer may edit the source.

// SearchDocRow is one matching document section.
type SearchDocRow struct {
	DocID     string // the source document's, for a match in a translation too
	ItemID    string // the source's section, as a permalink names it (spec 202 section 4.4)
	Lang      string // the language of the text that matched
	Top       bool   // the root section: the document itself
	DocTitle  string // the document's title
	Title     string // the section's heading ("" for the root)
	Body      string
	UpdatedAt time.Time
	// HasTranslation: the source has a translation this viewer may find
	// (docSearchSeenSQL); false = its one text is all there is to read.
	HasTranslation bool
}

// DocSearcher is the doc section's store. Postgres only: the memory store
// keeps no Qto documents, so a hub on it answers the section empty.
type DocSearcher interface {
	SearchDocs(ctx context.Context, tenant string, q SearchQuery) ([]SearchDocRow, error)
}

var _ DocSearcher = (*Postgres)(nil)

// hasDocSearchTSV is the catalogue probe for rdb 0227. The hub may roll
// before the migration reaches its database, so until the column is there a
// doc match computes the entry from the text, the statement 0227 replaces.
func (s *Postgres) hasDocSearchTSV(ctx context.Context) bool {
	return s.docTSV.present(ctx, func(ctx context.Context) (ok bool, err error) {
		err = s.pool.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM pg_attribute
			WHERE attrelid = to_regclass('workspace_doc_item') AND attname = 'search_tsv' AND NOT attisdropped)`).Scan(&ok)
		return ok, err
	}, time.Now())
}

type docSearchLangKey struct{}

// WithDocSearchLang sets the reading language of a doc search on ctx; without
// it the source's own language is preferred.
func WithDocSearchLang(ctx context.Context, lang string) context.Context {
	return context.WithValue(ctx, docSearchLangKey{}, i18n.Normalize(lang))
}

// docItemTSV and docTitleTSV are the index entries of section alias i and
// document alias d: the stored column (rdb 0227), or the same expression
// computed per row before it.
func docItemTSV(stored bool) string {
	if stored {
		return "i.search_tsv"
	}
	return "to_tsvector(" + searchConfig + ", i.title || ' ' || i.body)"
}

func docTitleTSV(stored bool) string {
	if stored {
		return "d.search_tsv"
	}
	return "to_tsvector(" + searchConfig + ", d.title)"
}

// docLeaf is one term on section i of document d. Text: the section's entry;
// the root's also holds the document's title. title: the section heading,
// the document's title for the root. name: the document's title, a hit on
// its root only (one row per document). before: / after: / on: the last edit
// of the section. tag: the document's tags (spec 196 section 9, rdb 0383),
// a hit on its root only. Every other operator never reaches a doc section
// (the grammar narrows the types), so it matches nothing.
func (c *sqlc) docLeaf(stored bool) func(*search.Term) string {
	return func(t *search.Term) string {
		switch t.Op {
		case search.OpText:
			return "(CASE WHEN i.parent_id IS NULL THEN " + docItemTSV(stored) + " || " + docTitleTSV(stored) +
				" ELSE " + docItemTSV(stored) + " END) @@ " + c.tsq(t)
		case search.OpTitle:
			return "to_tsvector(" + searchConfig + ", CASE WHEN i.parent_id IS NULL THEN d.title ELSE i.title END) @@ " + c.tsq(t)
		case search.OpName:
			return "i.parent_id IS NULL AND strpos(" + folded("d.title") + ", " + folded(c.arg(t.Value)+"::text") + ") > 0"
		case search.OpBefore, search.OpAfter, search.OpOn:
			return c.timeRange("i.updated_at", t)
		case search.OpTag:
			return "i.parent_id IS NULL AND d.id IN (" + c.taggedObjects(t.Value, TagKindDoc) + ")"
		}
		return "false"
	}
}

// docSearchMeSQL is the workspace's document languages and the viewer (@v) in
// it: the subjects the doc ACL and the namespace readers name, and whether a
// role of theirs grants docs.write (@w), the workspace's own cells first
// (tenant_role_grants, as TenantRoles).
const docSearchMeSQL = `SELECT t.doc_locales AS locales, COALESCE(t.default_locale, @def) AS lang,
		ARRAY['workspace:*', 'user:' || @v::text] || ARRAY(SELECT 'role:' || m.role_id FROM tenant_member_roles m
			WHERE m.tenant_id = t.tenant_id AND m.human_id = @v) AS subjects,
		EXISTS (SELECT 1 FROM tenant_member_roles m LEFT JOIN tenant_role_grants o
				ON o.tenant_id = m.tenant_id AND o.role_id = m.role_id AND o.permission_id = @w
			WHERE m.tenant_id = t.tenant_id AND m.human_id = @v AND COALESCE(o.granted, EXISTS (
				SELECT 1 FROM rbac_role_permissions p WHERE p.role_id = m.role_id AND p.permission_id = @w))) AS editor
	FROM tenants t WHERE t.tenant_id = @t`

// docSearchPromptSQL: document d sits under /prompts/sys, which only the
// workspace's admins write (spec 200 section 6.3). Its drafts are left out
// for everyone: the search does not tell an admin from an act-as clone.
const docSearchPromptSQL = `EXISTS (SELECT 1 FROM workspace_doc_node n
		JOIN workspace_doc_node a ON a.tenant_id = n.tenant_id AND a.namespace_id = n.namespace_id AND a.kind = 'folder' AND a.lft < n.lft AND a.rgt > n.rgt
		JOIN workspace_doc_node b ON b.tenant_id = a.tenant_id AND b.id = a.parent_id AND b.parent_kind = 'root'
		WHERE n.tenant_id = d.tenant_id AND n.doc_id = d.id AND lower(a.name) = 'sys' AND lower(b.name) = 'prompts')`

// docSearchSeenSQL: the viewer (me) may find the translation x.
var docSearchSeenSQL = `x.lang = ANY(me.locales) AND (x.state = 'published' OR me.editor)
	AND EXISTS (SELECT 1 FROM workspace_doc d WHERE d.tenant_id = x.tenant_id AND d.id = x.source_doc_id
		AND (x.state = 'published' OR NOT ` + docSearchPromptSQL + `)
		AND ` + strings.ReplaceAll(docReadableSQL, "$3::text[]", "me.subjects") + `)`

// searchDocsSQL is SearchDocs' statement: the tenant's sections matching q,
// last edited first, keyset by (updated_at, item id); ns, when set, keeps
// the documents of those namespaces only (spec 137 namespaces.md 6.2). lang
// is the reading language, "" = none. The page is cut after the fold, so a
// match folded away on one page never comes back on the next.
func searchDocsSQL(tenant, lang string, q SearchQuery, stored bool, ns ...string) (string, []any) {
	c := &sqlc{}
	t := c.arg(tenant)
	c.tn = t
	where := c.cond(q.Q.Root, c.docLeaf(stored))
	if len(ns) > 0 {
		where += " AND d.namespace_id = ANY(" + c.arg(ns) + "::uuid[])"
	}
	page := ""
	if !q.AfterAt.IsZero() {
		page = " AND (updated_at, item) < (" + c.arg(q.AfterAt) + "::timestamptz, " + c.arg(q.AfterID) + "::text)"
	}
	me := strings.NewReplacer("@def", c.arg(i18n.DefaultLocale)+"::text", "@v", c.arg(q.Viewer), "@w", c.arg(rbac.DocsWrite), "@t", t).Replace(docSearchMeSQL)
	sql := `WITH me AS MATERIALIZED (` + me + `), hit AS (
		SELECT i.id, i.doc_id, i.updated_at, COALESCE(x.source_doc_id, i.doc_id) AS src, x.doc_id IS NOT NULL AS tr,
			COALESCE(x.lang, d.lang, me.lang) AS lang,
			COALESCE(CASE WHEN x.doc_id IS NOT NULL THEN i.attrs->>'translation_of' END, i.id::text) AS item
		FROM workspace_doc_item i
		JOIN workspace_doc d ON d.tenant_id = i.tenant_id AND d.id = i.doc_id
		CROSS JOIN me
		LEFT JOIN workspace_doc_translation x ON x.tenant_id = d.tenant_id AND x.doc_id = d.id
		WHERE i.tenant_id = ` + t + ` AND d.tenant_id = ` + t + ` AND ` + where + `
			AND (x.doc_id IS NULL OR (` + docSearchSeenSQL + `))
	), fold AS (
		SELECT id, doc_id, updated_at, src, lang, item, rank() OVER (PARTITION BY src ORDER BY (lang = ` + c.arg(lang) + `) DESC, tr, lang) AS nth FROM hit
	), page AS (
		SELECT id, doc_id, updated_at, src, lang, item FROM fold WHERE nth = 1` + page + `
		ORDER BY updated_at DESC, item DESC LIMIT ` + c.arg(pgLimit(q.Limit)) + `
	)
	SELECT p.src::text, p.item, p.lang, i.parent_id IS NULL, d.title, i.title, i.body, p.updated_at,
			EXISTS (SELECT 1 FROM workspace_doc_translation x WHERE x.tenant_id = ` + t + ` AND x.source_doc_id = p.src AND ` + docSearchSeenSQL + `)
		FROM page p JOIN workspace_doc_item i ON i.id = p.id JOIN workspace_doc d ON d.id = p.doc_id CROSS JOIN me
		ORDER BY p.updated_at DESC, p.item DESC`
	return sql, c.args
}

// SearchDocs is the doc section's page: one statement in the tenant scope
// under the search budget.
func (s *Postgres) SearchDocs(ctx context.Context, tenant string, q SearchQuery) ([]SearchDocRow, error) {
	return s.SearchDocsIn(ctx, tenant, q, nil)
}

// SearchDocsIn is SearchDocs over the documents of namespaces ns only (nil
// = every namespace; an empty non-nil list matches nothing): the hub passes
// the namespaces the caller may read (spec 6.2, Q2 = A).
func (s *Postgres) SearchDocsIn(ctx context.Context, tenant string, q SearchQuery, ns []string) ([]SearchDocRow, error) {
	if ns != nil && len(ns) == 0 {
		return []SearchDocRow{}, nil
	}
	lang, _ := ctx.Value(docSearchLangKey{}).(string)
	sql, args := searchDocsSQL(tenant, lang, q, s.hasDocSearchTSV(ctx), ns...)
	out := []SearchDocRow{}
	err := s.search(ctx, tenant, q, sql, args, func(rows pgx.Rows) error {
		var r SearchDocRow
		if err := rows.Scan(&r.DocID, &r.ItemID, &r.Lang, &r.Top, &r.DocTitle, &r.Title, &r.Body, &r.UpdatedAt, &r.HasTranslation); err != nil {
			return err
		}
		out = append(out, r)
		return nil
	})
	return out, err
}
