package store

import (
	"context"
	"slices"
	"strings"

	"github.com/jackc/pgx/v5"
)

// StatusPromptDocTitle is the Qto document title read by the "Check report
// status" AI action (SPL-7082, SPL-7642). Fixed here so the operator-scope
// fallback can never read any other document from the operator workspace.
const StatusPromptDocTitle = "Status check prompt - spool-hub (generic)"

// StatusPromptMaxItems caps the items read for a status check prompt doc
// (matches hub.DocTreeMaxItems, spec 113 section 2.1).
const StatusPromptMaxItems = 20000

// StatusPromptStore reads the status check prompt document for one workspace
// (SPL-7642): DocPromptByTitle runs inside the caller's tenant scope (RLS and
// human_lock respected); OperatorStatusPromptDoc reads only the single
// unlocked document titled StatusPromptDocTitle from the operator workspace
// under operator scope when the caller's workspace has none.
// Returned count is 0 (none), 1 (the single match with its subtree items), or
// 2 (ambiguous: two or more documents with that title, refused by the hub).
type StatusPromptStore interface {
	DocPromptByTitle(ctx context.Context, tenant, title string) (DocHead, []DocItem, int, error)
	OperatorStatusPromptDoc(ctx context.Context, operatorTenant string) (DocHead, []DocItem, int, error)
}

var (
	_ StatusPromptStore = (*Postgres)(nil)
	_ StatusPromptStore = (*Memory)(nil)
)

// A translation starts with its source's title (spec 202): it is left out, or
// the title would name two documents.
const wsDocPromptHeadSQL = `SELECT d.id::text, d.title, d.description, d.rev, coalesce(r.attrs->>'topic_id', ''), d.updated_at,
		(SELECT count(*) FROM workspace_doc_item i WHERE i.doc_id = d.id), r.id::text, r.rev, r.attrs,
		coalesce(d.restricted_to_human, ''), d.tenant_id, d.namespace_id::text
	FROM workspace_doc d JOIN workspace_doc_item r ON r.doc_id = d.id AND r.parent_id IS NULL
	WHERE d.tenant_id = $1 AND btrim(d.title) = $2
	  AND NOT EXISTS (SELECT 1 FROM workspace_doc_translation t WHERE t.doc_id = d.id)
	ORDER BY d.updated_at DESC, d.id LIMIT 2`

const wsDocOperatorPromptHeadSQL = `SELECT d.id::text, d.title, d.description, d.rev, coalesce(r.attrs->>'topic_id', ''), d.updated_at,
		(SELECT count(*) FROM workspace_doc_item i WHERE i.doc_id = d.id), r.id::text, r.rev, r.attrs,
		coalesce(d.restricted_to_human, ''), d.tenant_id, d.namespace_id::text
	FROM workspace_doc d JOIN workspace_doc_item r ON r.doc_id = d.id AND r.parent_id IS NULL
	WHERE d.tenant_id = $1 AND btrim(d.title) = $2 AND d.restricted_to_human IS NULL
	  AND NOT EXISTS (SELECT 1 FROM workspace_doc_translation t WHERE t.doc_id = d.id)
	ORDER BY d.updated_at DESC, d.id LIMIT 2`

func readPromptInTx(ctx context.Context, tx pgx.Tx, headSQL, tenant, title string) (DocHead, []DocItem, int, error) {
	var heads []DocHead
	err := eachRow(ctx, tx, headSQL, []any{tenant, strings.TrimSpace(title)}, func(r pgx.Rows) error {
		var h DocHead
		if err := r.Scan(&h.ID, &h.Title, &h.Desc, &h.Rev, &h.TopicID, &h.UpdatedAt, &h.Items,
			&h.RootID, &h.RootRev, &h.RootAttrs, &h.Restricted, &h.TenantID, &h.NamespaceID); err != nil {
			return err
		}
		heads = append(heads, h)
		return nil
	})
	if err != nil || len(heads) != 1 {
		return DocHead{}, nil, len(heads), err
	}
	h := heads[0]
	if h.Items-1 > StatusPromptMaxItems {
		return h, nil, 1, ErrDocRefused
	}
	var items []DocItem
	err = eachRow(ctx, tx, wsDocSubtreeSQL, []any{h.ID, nil}, func(r pgx.Rows) error {
		it, err := scanDocItem(r)
		if err != nil {
			return err
		}
		items = append(items, it)
		return nil
	})
	return h, items, 1, err
}

// DocPromptByTitle finds the document(s) titled title in tenant under tenant
// RLS (and human_lock via WithHuman on ctx). One match returns its head and
// whole subtree in document order; zero or >=2 returns no items.
func (s *Postgres) DocPromptByTitle(ctx context.Context, tenant, title string) (DocHead, []DocItem, int, error) {
	var head DocHead
	var items []DocItem
	var n int
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		var err error
		head, items, n, err = readPromptInTx(ctx, tx, wsDocPromptHeadSQL, tenant, title)
		return err
	})
	return head, items, n, err
}

// OperatorStatusPromptDoc reads the single unlocked document titled
// StatusPromptDocTitle from operatorTenant under operator RLS scope (SPL-7642,
// TestOperatorScopeCallers). Locked documents (restricted_to_human IS NOT NULL)
// are never returned.
func (s *Postgres) OperatorStatusPromptDoc(ctx context.Context, operatorTenant string) (DocHead, []DocItem, int, error) {
	if err := checkTenant(operatorTenant); err != nil {
		return DocHead{}, nil, 0, err
	}
	var head DocHead
	var items []DocItem
	var n int
	err := s.asOperator(ctx, func(tx pgx.Tx) error {
		var err error
		head, items, n, err = readPromptInTx(ctx, tx, wsDocOperatorPromptHeadSQL, operatorTenant, StatusPromptDocTitle)
		return err
	})
	return head, items, n, err
}

type memPromptDoc struct {
	head  DocHead
	items []DocItem
}

// SeedPromptDoc stores a workspace document in Memory for status-prompt tests.
func (s *Memory) SeedPromptDoc(tenant string, head DocHead, items []DocItem) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.promptDocs == nil {
		s.promptDocs = map[string][]memPromptDoc{}
	}
	head.TenantID = tenant
	s.promptDocs[tenant] = append(s.promptDocs[tenant], memPromptDoc{head: head, items: slices.Clone(items)})
}

func (s *Memory) memPromptByTitle(tenant, title string, hum string, unlockedOnly bool) (DocHead, []DocItem, int, error) {
	if err := checkTenant(tenant); err != nil {
		return DocHead{}, nil, 0, err
	}
	want := strings.TrimSpace(title)
	s.mu.Lock()
	defer s.mu.Unlock()
	var hits []memPromptDoc
	for _, d := range s.promptDocs[tenant] {
		if strings.TrimSpace(d.head.Title) != want {
			continue
		}
		if unlockedOnly && d.head.Restricted != "" {
			continue
		}
		if !unlockedOnly && d.head.Restricted != "" && d.head.Restricted != hum {
			continue
		}
		hits = append(hits, d)
		if len(hits) >= 2 {
			return DocHead{}, nil, 2, nil
		}
	}
	if len(hits) == 0 {
		return DocHead{}, nil, 0, nil
	}
	return hits[0].head, slices.Clone(hits[0].items), 1, nil
}

// DocPromptByTitle implements StatusPromptStore on Memory (respects tenant and
// restricted_to_human via HumanOf(ctx)).
func (s *Memory) DocPromptByTitle(ctx context.Context, tenant, title string) (DocHead, []DocItem, int, error) {
	return s.memPromptByTitle(tenant, title, HumanOf(ctx), false)
}

// OperatorStatusPromptDoc implements StatusPromptStore on Memory (unlocked
// StatusPromptDocTitle docs in operatorTenant only).
func (s *Memory) OperatorStatusPromptDoc(_ context.Context, operatorTenant string) (DocHead, []DocItem, int, error) {
	return s.memPromptByTitle(operatorTenant, StatusPromptDocTitle, "", true)
}
