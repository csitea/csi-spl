package store

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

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
//
// The bare ON CONFLICT DO NOTHING arbitrates on every unique index, not only
// workspace_doc_namespace_one_default: when two transactions make the first
// default at once, the loser's row also collides with the winner's on
// workspace_doc_namespace_top_slug (tenant, 'default'), and an arbiter naming
// only one_default let that collision raise 23505 (SPL-8192). A top-level
// 'default' row can only be the default one (workspace_doc_namespace_top_reserved),
// so skipping on any conflict still finds that row below.
func docNamespaceDefault(ctx context.Context, tx pgx.Tx, tenant string) (string, error) {
	if _, err := tx.Exec(ctx, `INSERT INTO workspace_doc_namespace (tenant_id, slug, title, description, is_default)
		VALUES ($1, 'default', CASE WHEN $1 = 'system' THEN 'Repository docs' ELSE 'Default' END, '', true)
		ON CONFLICT DO NOTHING`, tenant); err != nil {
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
// for parent "" (a root) ns, "" = the default one. A parent outside a named
// ns is ErrDocNodeCrossNamespace.
func docNodePlaceNamespace(ctx context.Context, tx pgx.Tx, tenant, ns, parent string) (string, error) {
	if parent != "" {
		pns, err := docNodeNamespace(ctx, tx, tenant, parent)
		if err == nil && ns != "" && ns != pns {
			return "", ErrDocNodeCrossNamespace
		}
		return pns, err
	}
	if ns == "" {
		return docNamespaceDefault(ctx, tx, tenant)
	}
	return ns, docNamespaceExists(ctx, tx, tenant, ns)
}

// docNamespaceExists: ns is a namespace of tenant, else ErrDocNamespaceNotFound.
func docNamespaceExists(ctx context.Context, tx pgx.Tx, tenant, ns string) error {
	if !isUUID(ns) {
		return ErrDocNamespaceNotFound
	}
	var one int
	err := tx.QueryRow(ctx, `SELECT 1 FROM workspace_doc_namespace WHERE tenant_id = $1 AND id = $2`, tenant, ns).Scan(&one)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrDocNamespaceNotFound
	}
	return err
}

// Namespace rules (spec 4): rules holds any of publish, readers and naming;
// a key left out inherits the parent's, a key set overrides it.
const (
	// DocNamespaceSlugMax is a slug's length (spec 2.1 workspace_doc_namespace_slug_fmt).
	DocNamespaceSlugMax = 63
	// DocNamespaceTitleMax and DocNamespaceDescMax are 0349's CHECKs.
	DocNamespaceTitleMax = 500
	DocNamespaceDescMax  = 1000
	// docNamespacePatternMax is a naming regex's length (spec 4.2).
	docNamespacePatternMax = 200
)

var (
	docNamespaceSlugRe      = regexp.MustCompile(`^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$`)
	docNamespaceSubjectRe   = regexp.MustCompile(`^(?:workspace:\*|(?:user|agent|role):[A-Za-z0-9@._+-]{1,200})$`)
	docNamespaceTopReserved = map[string]bool{"default": true, "repo": true, "new": true, "settings": true, "search": true}
)

// The namespace refusals the hub answers as their own codes (spec 6.3).
var (
	ErrDocNamespaceNotFound     = fmt.Errorf("%w: doc namespace", ErrNotFound)
	ErrDocNamespaceInvalidSlug  = fmt.Errorf("%w: invalid_slug", ErrDocRefused)
	ErrDocNamespaceBadRules     = fmt.Errorf("%w: bad_request", ErrDocRefused)
	ErrDocNamespaceSlugTaken    = fmt.Errorf("%w: slug_taken", ErrDocNodeConflict)
	ErrDocNamespaceSlugRedirect = fmt.Errorf("%w: slug_reserved_by_redirect", ErrDocNodeConflict)
	ErrDocNamespaceIntoOwnTree  = fmt.Errorf("%w: move_into_own_subtree", ErrDocNodeConflict)
	ErrDocNamespaceDepth        = fmt.Errorf("%w: namespace_depth", ErrDocNodeConflict)
	ErrDocNamespaceCap          = fmt.Errorf("%w: namespace_cap_reached", ErrDocNodeConflict)
	ErrDocNamespaceDefaultFixed = fmt.Errorf("%w: default_namespace_protected", ErrDocRefused)
)

// DocNamespaceNotEmptyError is a non-recursive delete of a namespace that
// holds anything (409 namespace_not_empty with the counts).
type DocNamespaceNotEmptyError struct {
	ChildNamespaces, Folders, Documents int
}

// Error names the refusal and the counts that block the delete.
func (e *DocNamespaceNotEmptyError) Error() string {
	return fmt.Sprintf("%v: namespace_not_empty (%d namespaces, %d folders, %d documents)",
		ErrDocNodeConflict, e.ChildNamespaces, e.Folders, e.Documents)
}

// Unwrap makes the refusal an ErrDocNodeConflict.
func (e *DocNamespaceNotEmptyError) Unwrap() error { return ErrDocNodeConflict }

// DocNamespaceRules is a namespace's own rules; a nil field is inherited.
type DocNamespaceRules struct {
	Publish *DocNamespacePublish `json:"publish,omitempty"`
	Readers *DocNamespaceReaders `json:"readers,omitempty"`
	Naming  *DocNamespaceNaming  `json:"naming,omitempty"`
}

// DocNamespacePublish is where a namespace's documents publish to: opaque
// refs only, the targets live in box-local config (spec 4.2).
type DocNamespacePublish struct {
	Mode       string `json:"mode"`
	TargetRef  string `json:"target_ref,omitempty"`
	BranchRef  string `json:"branch_ref,omitempty"`
	PathPrefix string `json:"path_prefix,omitempty"`
	Sync       string `json:"sync,omitempty"`
}

// DocNamespaceReaders narrows who reads a namespace (Q2 = A: every
// ancestor's rule applies too).
type DocNamespaceReaders struct {
	Mode     string   `json:"mode"`
	Subjects []string `json:"subjects,omitempty"`
}

// DocNamespaceNaming constrains document titles and folder names.
type DocNamespaceNaming struct {
	DocTitlePattern   string `json:"doc_title_pattern,omitempty"`
	FolderNamePattern string `json:"folder_name_pattern,omitempty"`
	UniqueDocTitles   bool   `json:"unique_doc_titles,omitempty"`
	MaxTitleLen       int    `json:"max_title_len,omitempty"`
	Hint              string `json:"hint,omitempty"`
}

// DocNamespaceRulesCheck refuses a rules object the hub must answer 400.
func DocNamespaceRulesCheck(r DocNamespaceRules) error {
	bad := func(f string, a ...any) error {
		return fmt.Errorf("%w: "+f, append([]any{ErrDocNamespaceBadRules}, a...)...)
	}
	if p := r.Publish; p != nil {
		switch {
		case p.Mode != "none" && p.Mode != "wiki" && p.Mode != "github":
			return bad("publish.mode is none, wiki or github")
		case p.Sync != "" && p.Sync != "push" && p.Sync != "mirror":
			return bad("publish.sync is push or mirror")
		}
	}
	if rd := r.Readers; rd != nil {
		switch rd.Mode {
		case "workspace":
		case "allowlist":
			if len(rd.Subjects) == 0 {
				return bad("readers.subjects names at least one subject")
			}
		default:
			return bad("readers.mode is workspace or allowlist")
		}
		for _, s := range rd.Subjects {
			if !docNamespaceSubjectRe.MatchString(s) {
				return bad("readers subject %q", s)
			}
		}
	}
	if n := r.Naming; n != nil {
		for _, p := range []string{n.DocTitlePattern, n.FolderNamePattern} {
			if len(p) > docNamespacePatternMax {
				return bad("a naming pattern is at most %d characters", docNamespacePatternMax)
			}
			if _, err := regexp.Compile(p); err != nil {
				return bad("naming pattern: %v", err)
			}
		}
		if n.MaxTitleLen < 0 || n.MaxTitleLen > DocTitleMax {
			return bad("naming.max_title_len is 1 to %d", DocTitleMax)
		}
	}
	return nil
}

// DocNamespaceSlugCheck refuses a slug the hub answers 400 invalid_slug: the
// format, and the reserved slugs at the top level.
func DocNamespaceSlugCheck(slug string, top bool) error {
	if !docNamespaceSlugRe.MatchString(slug) {
		return fmt.Errorf("%w: lowercase letters, digits and inner hyphens, 1 to %d", ErrDocNamespaceInvalidSlug, DocNamespaceSlugMax)
	}
	if top && docNamespaceTopReserved[slug] {
		return fmt.Errorf("%w: %q is reserved at the top level", ErrDocNamespaceInvalidSlug, slug)
	}
	return nil
}

// DocRuleAt is one effective rule and the namespace whose rules set it (""
// = the system default).
type DocRuleAt[T any] struct {
	Value  T
	Source string
}

// DocNamespaceEffective is a namespace's rules after inheritance (spec 4.2):
// publish and naming from the nearest namespace that sets them; readers is
// every rule on the chain, root first, and a reader must pass each (Q2 = A).
type DocNamespaceEffective struct {
	Publish DocRuleAt[DocNamespacePublish]
	Naming  DocRuleAt[DocNamespaceNaming]
	Readers []DocRuleAt[DocNamespaceReaders]
}

// docNamespaceChainLink is one namespace of a chain, root first.
type docNamespaceChainLink struct {
	id    string
	rules DocNamespaceRules
}

// docNamespaceEffective resolves chain (root first, the namespace last).
func docNamespaceEffective(chain []docNamespaceChainLink) DocNamespaceEffective {
	e := DocNamespaceEffective{
		Publish: DocRuleAt[DocNamespacePublish]{Value: DocNamespacePublish{Mode: "none"}},
		Naming:  DocRuleAt[DocNamespaceNaming]{Value: DocNamespaceNaming{MaxTitleLen: DocTitleMax}},
	}
	for _, l := range chain {
		if p := l.rules.Publish; p != nil {
			e.Publish = DocRuleAt[DocNamespacePublish]{Value: *p, Source: l.id}
		}
		if n := l.rules.Naming; n != nil {
			v := *n
			if v.MaxTitleLen == 0 {
				v.MaxTitleLen = DocTitleMax
			}
			e.Naming = DocRuleAt[DocNamespaceNaming]{Value: v, Source: l.id}
		}
		if r := l.rules.Readers; r != nil {
			e.Readers = append(e.Readers, DocRuleAt[DocNamespaceReaders]{Value: *r, Source: l.id})
		}
	}
	return e
}

// Readable: subjects pass every readers rule of the chain.
func (e DocNamespaceEffective) Readable(subjects []string) bool {
	for _, r := range e.Readers {
		if r.Value.Mode != "allowlist" {
			continue
		}
		if !slices.ContainsFunc(r.Value.Subjects, func(s string) bool { return slices.Contains(subjects, s) }) {
			return false
		}
	}
	return true
}

// DocNamespace is one namespace as the hub shows it (spec 6.1 NamespaceView).
// Path is its slugs from the top joined by "/" (the default's is "default").
type DocNamespace struct {
	ID, ParentID, Slug, Path      string
	Title, Description, CreatedBy string
	Depth                         int
	IsDefault                     bool
	Rules                         DocNamespaceRules
	Effective                     DocNamespaceEffective
	ChildCount, FolderCount       int
	DocCount                      int
	CreatedAt, UpdatedAt          time.Time
	chain                         []string // the ids from the top, itself last
}

// docNamespaceListSQL reads a workspace's namespaces with their paths, the
// chains of ids from the top and the counters of their roots.
const docNamespaceListSQL = `WITH RECURSIVE t (id, path, depth, chain) AS (
		SELECT id, slug, 1, ARRAY[id] FROM workspace_doc_namespace WHERE tenant_id = $1 AND parent_id IS NULL
		UNION ALL
		SELECT c.id, t.path || '/' || c.slug, t.depth + 1, t.chain || c.id
		  FROM workspace_doc_namespace c JOIN t ON c.parent_id = t.id
		 WHERE c.tenant_id = $1 AND t.depth < 8)
	SELECT n.id::text, coalesce(n.parent_id::text, ''), n.slug, t.path, t.depth, n.is_default, n.title,
		n.description, n.rules, n.created_by, n.created_at, n.updated_at,
		(SELECT count(*) FROM workspace_doc_namespace c WHERE c.tenant_id = n.tenant_id AND c.parent_id = n.id)::integer,
		coalesce(r.folder_count, 0)::integer, coalesce(r.doc_count, 0)::integer, t.chain::text[]
	FROM t JOIN workspace_doc_namespace n ON n.id = t.id
	LEFT JOIN workspace_doc_node r ON r.tenant_id = n.tenant_id AND r.namespace_id = n.id AND r.kind = 'root'
	ORDER BY n.is_default DESC, t.path`

// docNamespacesTx reads every namespace of tenant, the default first, then
// by path, each with its effective rules.
func docNamespacesTx(ctx context.Context, tx pgx.Tx, tenant string) ([]DocNamespace, error) {
	rows, err := tx.Query(ctx, docNamespaceListSQL, tenant)
	if err != nil {
		return nil, err
	}
	out, err := pgx.CollectRows(rows, func(r pgx.CollectableRow) (DocNamespace, error) {
		var n DocNamespace
		var rules []byte
		err := r.Scan(&n.ID, &n.ParentID, &n.Slug, &n.Path, &n.Depth, &n.IsDefault, &n.Title, &n.Description,
			&rules, &n.CreatedBy, &n.CreatedAt, &n.UpdatedAt, &n.ChildCount, &n.FolderCount, &n.DocCount, &n.chain)
		if err == nil {
			err = json.Unmarshal(rules, &n.Rules)
		}
		return n, err
	})
	if err != nil {
		return nil, err
	}
	byID := make(map[string]DocNamespaceRules, len(out))
	for _, n := range out {
		byID[n.ID] = n.Rules
	}
	for i := range out {
		chain := make([]docNamespaceChainLink, len(out[i].chain))
		for j, id := range out[i].chain {
			chain[j] = docNamespaceChainLink{id: id, rules: byID[id]}
		}
		out[i].Effective = docNamespaceEffective(chain)
	}
	return out, nil
}

// docNamespaceFind is id in all: ErrDocNamespaceNotFound when absent.
func docNamespaceFind(all []DocNamespace, id string) (DocNamespace, error) {
	for _, n := range all {
		if n.ID == id {
			return n, nil
		}
	}
	return DocNamespace{}, ErrDocNamespaceNotFound
}

// docNamespaceSubtree is id and every namespace below it.
func docNamespaceSubtree(all []DocNamespace, id string) []DocNamespace {
	var out []DocNamespace
	for _, n := range all {
		if slices.Contains(n.chain, id) {
			out = append(out, n)
		}
	}
	return out
}

// DocNamespaces lists a workspace's namespaces (the default first, made on
// first use, then by path).
func (s *Postgres) DocNamespaces(ctx context.Context, tenant string) ([]DocNamespace, error) {
	var out []DocNamespace
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) (err error) {
		if _, err = docNamespaceDefault(ctx, tx, tenant); err != nil {
			return err
		}
		out, err = docNamespacesTx(ctx, tx, tenant)
		return err
	})
	return out, err
}

// DocNamespaceByPath resolves a slug path: a live path first, then a retired
// one (workspace_doc_namespace_alias, Q5 = B), which returns the path as
// redirectFrom.
func (s *Postgres) DocNamespaceByPath(ctx context.Context, tenant, path string) (DocNamespace, string, error) {
	var out DocNamespace
	var from string
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		if _, err := docNamespaceDefault(ctx, tx, tenant); err != nil {
			return err
		}
		all, err := docNamespacesTx(ctx, tx, tenant)
		if err != nil {
			return err
		}
		for _, n := range all {
			if n.Path == path {
				out = n
				return nil
			}
		}
		var id string
		err = tx.QueryRow(ctx, `SELECT namespace_id::text FROM workspace_doc_namespace_alias
			WHERE tenant_id = $1 AND old_path = $2`, tenant, path).Scan(&id)
		if errors.Is(err, pgx.ErrNoRows) {
			return ErrDocNamespaceNotFound
		}
		if err != nil {
			return err
		}
		out, from = DocNamespace{}, path
		out, err = docNamespaceFind(all, id)
		return err
	})
	return out, from, err
}

// docNamespaceLock takes the workspace's namespace lock, the default
// namespace FOR UPDATE (spec 2.1, R7 N4), and reads every namespace.
func docNamespaceLock(ctx context.Context, tx pgx.Tx, tenant string) ([]DocNamespace, error) {
	def, err := docNamespaceDefault(ctx, tx, tenant)
	if err != nil {
		return nil, err
	}
	if _, err := tx.Exec(ctx, `SELECT 1 FROM workspace_doc_namespace WHERE id = $1 FOR UPDATE`, def); err != nil {
		return nil, err
	}
	return docNamespacesTx(ctx, tx, tenant)
}

// docNamespaceErr names 0349's refusals; the deferred tree check is made to
// fire inside the transaction (docNamespaceCheckNow) so it is mapped here.
func docNamespaceErr(err error) error {
	switch c := constraintOf(err); {
	case err == nil:
		return nil
	case c == "workspace_doc_namespace_top_slug" || c == "workspace_doc_namespace_child_slug":
		return ErrDocNamespaceSlugTaken
	case c == "workspace_doc_namespace_depth":
		return ErrDocNamespaceDepth
	case c == "workspace_doc_namespace_cap":
		return ErrDocNamespaceCap
	case c == "workspace_doc_namespace_cycle":
		return ErrDocNamespaceIntoOwnTree
	case c == "workspace_doc_namespace_default" || c == "workspace_doc_namespace_default_shape":
		return ErrDocNamespaceDefaultFixed
	case c == "workspace_doc_namespace_top_reserved" || c == "workspace_doc_namespace_slug_fmt":
		return ErrDocNamespaceInvalidSlug
	}
	return err
}

// docNamespaceCheckNow runs the deferred tree check (depth, cycle, cap) now.
func docNamespaceCheckNow(ctx context.Context, tx pgx.Tx) error {
	_, err := tx.Exec(ctx, `SET CONSTRAINTS workspace_doc_namespace_tree IMMEDIATE`)
	return err
}

// DocNamespaceNew is a namespace to create; Parent "" = the top level.
type DocNamespaceNew struct {
	Parent, Slug, Title, Description, Actor string
	Rules                                   DocNamespaceRules
}

// docNamespaceTextCheck refuses a title or description past 0349's CHECKs.
func docNamespaceTextCheck(title, description string) error {
	switch {
	case title == "" || utf8.RuneCountInString(title) > DocNamespaceTitleMax:
		return fmt.Errorf("%w: a namespace title is 1 to %d characters", ErrDocNamespaceBadRules, DocNamespaceTitleMax)
	case utf8.RuneCountInString(description) > DocNamespaceDescMax:
		return fmt.Errorf("%w: a namespace description is at most %d characters", ErrDocNamespaceBadRules, DocNamespaceDescMax)
	}
	return nil
}

// DocNamespaceCreate makes a namespace under n.Parent. Its hidden root is
// made on first use (docNodeLockRoot), like a workspace's. Refused: a bad
// slug, title or rules (400), a sibling's slug (409 slug_taken), a path held
// by another namespace's redirect (409 slug_reserved_by_redirect), deeper
// than 7 or the 101st namespace (409).
func (s *Postgres) DocNamespaceCreate(ctx context.Context, tenant string, n DocNamespaceNew) (DocNamespace, error) {
	n.Slug, n.Title, n.Description = strings.TrimSpace(n.Slug), strings.TrimSpace(n.Title), strings.TrimSpace(n.Description)
	if err := DocNamespaceSlugCheck(n.Slug, n.Parent == ""); err != nil {
		return DocNamespace{}, err
	}
	if err := docNamespaceTextCheck(n.Title, n.Description); err != nil {
		return DocNamespace{}, err
	}
	if err := DocNamespaceRulesCheck(n.Rules); err != nil {
		return DocNamespace{}, err
	}
	rules, err := json.Marshal(n.Rules)
	if err != nil {
		return DocNamespace{}, err
	}
	var out DocNamespace
	err = s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		all, err := docNamespaceLock(ctx, tx, tenant)
		if err != nil {
			return err
		}
		path := n.Slug
		var parent any
		if n.Parent != "" {
			p, err := docNamespaceFind(all, n.Parent)
			if err != nil {
				return err
			}
			path, parent = p.Path+"/"+n.Slug, p.ID
		}
		if err := docNamespaceAliasFree(ctx, tx, tenant, map[string]string{path: ""}); err != nil {
			return err
		}
		var id string
		if err := tx.QueryRow(ctx, `INSERT INTO workspace_doc_namespace (tenant_id, parent_id, slug, title, description, rules, created_by)
			VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING id::text`,
			tenant, parent, n.Slug, n.Title, n.Description, rules, n.Actor).Scan(&id); err != nil {
			return err
		}
		if err := docNamespaceCheckNow(ctx, tx); err != nil {
			return err
		}
		if all, err = docNamespacesTx(ctx, tx, tenant); err != nil {
			return err
		}
		out, err = docNamespaceFind(all, id)
		return err
	})
	return out, docNamespaceErr(err)
}

// docNamespaceAliasFree checks new paths (path -> the namespace taking it,
// "" for a new one) against the retired paths (R7 N2): a path another
// namespace retired is refused; a namespace taking back its own old path
// drops that alias.
func docNamespaceAliasFree(ctx context.Context, tx pgx.Tx, tenant string, paths map[string]string) error {
	keys := make([]string, 0, len(paths))
	for p := range paths {
		keys = append(keys, p)
	}
	rows, err := tx.Query(ctx, `SELECT old_path, namespace_id::text FROM workspace_doc_namespace_alias
		WHERE tenant_id = $1 AND old_path = ANY($2::text[])`, tenant, keys)
	if err != nil {
		return err
	}
	held, err := pgx.CollectRows(rows, pgx.RowToStructByPos[struct{ Path, NS string }])
	if err != nil {
		return err
	}
	for _, h := range held {
		if paths[h.Path] != h.NS {
			return fmt.Errorf("%w: %s", ErrDocNamespaceSlugRedirect, h.Path)
		}
		if _, err := tx.Exec(ctx, `DELETE FROM workspace_doc_namespace_alias WHERE tenant_id = $1 AND old_path = $2`,
			tenant, h.Path); err != nil {
			return err
		}
	}
	return nil
}

// docNamespaceRepath is a slug change or move of target: newPath is the
// target's new path; every namespace of its subtree gets its new path
// checked against the retired ones (docNamespaceAliasFree), then write
// changes the row, then each old path is kept as a permanent alias (Q5 = B).
func docNamespaceRepath(ctx context.Context, tx pgx.Tx, tenant string, all []DocNamespace, target DocNamespace,
	newPath string, write func() error) error {
	sub := docNamespaceSubtree(all, target.ID)
	moved := make(map[string]string, len(sub))
	for _, n := range sub {
		moved[newPath+strings.TrimPrefix(n.Path, target.Path)] = n.ID
	}
	if newPath == target.Path {
		return write()
	}
	if err := docNamespaceAliasFree(ctx, tx, tenant, moved); err != nil {
		return err
	}
	if err := write(); err != nil {
		return err
	}
	for _, n := range sub {
		if _, err := tx.Exec(ctx, `INSERT INTO workspace_doc_namespace_alias (tenant_id, old_path, namespace_id)
			VALUES ($1, $2, $3) ON CONFLICT (tenant_id, old_path) DO NOTHING`, tenant, n.Path, n.ID); err != nil {
			return err
		}
	}
	return nil
}

// DocNamespacePatch is an edit: a nil field keeps its value. Rules holds
// the rule keys to change; a key whose value is JSON null clears the
// override, so the namespace inherits it again (spec 6.1 PATCH).
type DocNamespacePatch struct {
	Slug, Title, Description *string
	Rules                    map[string]json.RawMessage
}

// docNamespaceRulesMerge applies patch to own, then checks the result.
func docNamespaceRulesMerge(own DocNamespaceRules, patch map[string]json.RawMessage) (DocNamespaceRules, error) {
	m := map[string]json.RawMessage{}
	cur, err := json.Marshal(own)
	if err == nil {
		err = json.Unmarshal(cur, &m)
	}
	if err != nil {
		return own, err
	}
	for k, v := range patch {
		if k != "publish" && k != "readers" && k != "naming" {
			return own, fmt.Errorf("%w: unknown rule %q", ErrDocNamespaceBadRules, k)
		}
		if string(v) == "null" {
			delete(m, k)
			continue
		}
		m[k] = v
	}
	merged, err := json.Marshal(m)
	if err != nil {
		return own, err
	}
	var out DocNamespaceRules
	dec := json.NewDecoder(bytes.NewReader(merged))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&out); err != nil {
		return own, fmt.Errorf("%w: %v", ErrDocNamespaceBadRules, err)
	}
	return out, DocNamespaceRulesCheck(out)
}

// DocNamespaceEdit changes a namespace's slug, title, description or rules.
// A new slug keeps every old path of the subtree as a redirect (Q5 = B); the
// default namespace keeps its slug (422 default_namespace_protected).
func (s *Postgres) DocNamespaceEdit(ctx context.Context, tenant, id string, p DocNamespacePatch) (DocNamespace, error) {
	if !isUUID(id) {
		return DocNamespace{}, ErrDocNamespaceNotFound
	}
	var out DocNamespace
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		all, err := docNamespaceLock(ctx, tx, tenant)
		if err != nil {
			return err
		}
		n, err := docNamespaceFind(all, id)
		if err != nil {
			return err
		}
		next, err := docNamespacePatched(n, p)
		if err != nil {
			return err
		}
		rules, err := json.Marshal(next.Rules)
		if err != nil {
			return err
		}
		newPath := strings.TrimSuffix(n.Path, n.Slug) + next.Slug
		err = docNamespaceRepath(ctx, tx, tenant, all, n, newPath, func() error {
			_, err := tx.Exec(ctx, `UPDATE workspace_doc_namespace SET slug = $3, title = $4, description = $5,
					rules = $6, updated_at = now()
				WHERE tenant_id = $1 AND id = $2`, tenant, id, next.Slug, next.Title, next.Description, rules)
			return err
		})
		if err != nil {
			return err
		}
		if all, err = docNamespacesTx(ctx, tx, tenant); err != nil {
			return err
		}
		out, err = docNamespaceFind(all, id)
		return err
	})
	return out, docNamespaceErr(err)
}

// docNamespacePatched is n with p applied and checked.
func docNamespacePatched(n DocNamespace, p DocNamespacePatch) (DocNamespace, error) {
	if p.Slug != nil && strings.TrimSpace(*p.Slug) != n.Slug {
		if n.IsDefault {
			return n, ErrDocNamespaceDefaultFixed
		}
		n.Slug = strings.TrimSpace(*p.Slug)
		if err := DocNamespaceSlugCheck(n.Slug, n.ParentID == ""); err != nil {
			return n, err
		}
	}
	if p.Title != nil {
		n.Title = strings.TrimSpace(*p.Title)
	}
	if p.Description != nil {
		n.Description = strings.TrimSpace(*p.Description)
	}
	if err := docNamespaceTextCheck(n.Title, n.Description); err != nil {
		return n, err
	}
	if p.Rules != nil {
		r, err := docNamespaceRulesMerge(n.Rules, p.Rules)
		if err != nil {
			return n, err
		}
		n.Rules = r
	}
	return n, nil
}

// DocNamespaceMove gives a namespace a new parent ("" = the top level).
// Refused: the default namespace (422), a parent inside its own subtree (409
// move_into_own_subtree), deeper than 7, a sibling's slug, a retired path.
func (s *Postgres) DocNamespaceMove(ctx context.Context, tenant, id, parent string) (DocNamespace, error) {
	if !isUUID(id) {
		return DocNamespace{}, ErrDocNamespaceNotFound
	}
	var out DocNamespace
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		all, err := docNamespaceLock(ctx, tx, tenant)
		if err != nil {
			return err
		}
		n, err := docNamespaceFind(all, id)
		if err != nil {
			return err
		}
		if n.IsDefault {
			return ErrDocNamespaceDefaultFixed
		}
		newPath, pid, err := docNamespaceMoveTarget(all, n, parent)
		if err != nil || pid == n.ParentID {
			return err
		}
		var pv any
		if pid != "" {
			pv = pid
		}
		err = docNamespaceRepath(ctx, tx, tenant, all, n, newPath, func() error {
			_, err := tx.Exec(ctx, `UPDATE workspace_doc_namespace SET parent_id = $3, updated_at = now()
				WHERE tenant_id = $1 AND id = $2`, tenant, id, pv)
			return err
		})
		if err == nil {
			err = docNamespaceCheckNow(ctx, tx)
		}
		if err != nil {
			return err
		}
		if all, err = docNamespacesTx(ctx, tx, tenant); err != nil {
			return err
		}
		out, err = docNamespaceFind(all, id)
		return err
	})
	if err == nil && out.ID == "" {
		return s.docNamespaceGet(ctx, tenant, id)
	}
	return out, docNamespaceErr(err)
}

// docNamespaceMoveTarget is n's path and parent id under parent ("" = top).
func docNamespaceMoveTarget(all []DocNamespace, n DocNamespace, parent string) (string, string, error) {
	if parent == "" {
		return n.Slug, "", DocNamespaceSlugCheck(n.Slug, true)
	}
	p, err := docNamespaceFind(all, parent)
	if err != nil {
		return "", "", err
	}
	if slices.Contains(p.chain, n.ID) {
		return "", "", ErrDocNamespaceIntoOwnTree
	}
	return p.Path + "/" + n.Slug, p.ID, nil
}

// docNamespaceGet reads one namespace.
func (s *Postgres) docNamespaceGet(ctx context.Context, tenant, id string) (DocNamespace, error) {
	all, err := s.DocNamespaces(ctx, tenant)
	if err != nil {
		return DocNamespace{}, err
	}
	return docNamespaceFind(all, id)
}

// DocNamespaceDeleted is what a delete removed.
type DocNamespaceDeleted struct {
	ChildNamespaces, Folders, Documents int
}

// DocNamespaceDelete deletes a namespace. One that holds anything is refused
// with a *DocNamespaceNotEmptyError unless recursive, which deletes its child
// namespaces, their folders and documents and their redirects. The default
// namespace stays (422).
func (s *Postgres) DocNamespaceDelete(ctx context.Context, tenant, id string, recursive bool) (DocNamespaceDeleted, error) {
	if !isUUID(id) {
		return DocNamespaceDeleted{}, ErrDocNamespaceNotFound
	}
	var out DocNamespaceDeleted
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		all, err := docNamespaceLock(ctx, tx, tenant)
		if err != nil {
			return err
		}
		n, err := docNamespaceFind(all, id)
		if err != nil {
			return err
		}
		if n.IsDefault {
			return ErrDocNamespaceDefaultFixed
		}
		var ids []string
		for _, c := range docNamespaceSubtree(all, id) {
			ids = append(ids, c.ID)
		}
		out.ChildNamespaces = len(ids) - 1
		if err := tx.QueryRow(ctx, `SELECT count(*) FILTER (WHERE kind = 'folder')::integer,
				(SELECT count(*) FROM workspace_doc WHERE tenant_id = $1 AND namespace_id = ANY($2::uuid[]))::integer
			FROM workspace_doc_node WHERE tenant_id = $1 AND namespace_id = ANY($2::uuid[])`, tenant, ids).
			Scan(&out.Folders, &out.Documents); err != nil {
			return err
		}
		if !recursive && out != (DocNamespaceDeleted{}) {
			return &DocNamespaceNotEmptyError{ChildNamespaces: out.ChildNamespaces, Folders: out.Folders, Documents: out.Documents}
		}
		for _, q := range []string{
			`DELETE FROM workspace_doc WHERE tenant_id = $1 AND namespace_id = ANY($2::uuid[])`,
			`DELETE FROM workspace_doc_node WHERE tenant_id = $1 AND namespace_id = ANY($2::uuid[])`,
			`DELETE FROM workspace_doc_namespace WHERE tenant_id = $1 AND id = ANY($2::uuid[])`,
		} {
			if _, err := tx.Exec(ctx, q, tenant, ids); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		return DocNamespaceDeleted{}, docNamespaceErr(err)
	}
	return out, nil
}
