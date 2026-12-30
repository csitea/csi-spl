package hub

import (
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"regexp"
	"slices"
	"sort"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Workspace documents, the outline and grid views over one tree (spec 113
// T004, sections 3.3 and 6): the hub API over T002's store ops (rdb 0157).
// It ports the sibling project's doc-view, grid and hierarchy controllers;
// every structural write is one of T002's ops, so no route can break the tree.
//
//	GET    /v1/workspace/doctree                  the documents (?topic= linked to one topic)
//	POST   /v1/workspace/doctree                  create {title, description, parent, restricted}
//	GET    /v1/workspace/doctree/nodes            ?parent= (none = root): one folder's children
//	POST   /v1/workspace/doctree/folders          create {parent, name, title, description}
//	PATCH  /v1/workspace/doctree/folders/{folder} edit any of {name, title, description}
//	DELETE /v1/workspace/doctree/folders/{folder} ?recursive=1: delete (409 folder_not_empty without it)
//	GET    /v1/workspace/doctree/search           ?q= [&doc=]: items matching q (spec 100's words)
//	GET    /v1/workspace/doctree/{doc}            one document's head: rev, items, root, topic
//	GET    /v1/workspace/doctree/{doc}/translations         its languages; POST {lang} adds one, PATCH, DELETE .../{lang} (wsdoc_translation.go)
//	PATCH  /v1/workspace/doctree/{doc}            rename {title, rev} ("" = "Untitled document")
//	DELETE /v1/workspace/doctree/{doc}            ?rev= : delete the document, its items and rev log
//	GET    /v1/workspace/doctree/{doc}/children   ?parent= (none = top level): the lazy unit
//	GET    /v1/workspace/doctree/{doc}/subtree    ?item= (none = whole doc): print branch
//	GET    /v1/workspace/doctree/{doc}/grid       ?q= &f.<col>= &level= &a.<key>= &facets= &sort= &desc=1: the whole doc, filtered and sorted
//	POST   /v1/workspace/doctree/{doc}/items      add {rev, anchor, where, ord, title, body, attrs}
//	POST   /v1/workspace/doctree/{doc}/items/{item}/move   {rev, parent, ord}
//	DELETE /v1/workspace/doctree/{doc}/items/{item}        ?rev= : delete the subtree
//	PATCH  /v1/workspace/doctree/{doc}/items/{item}        {field, value, rev}: a text edit
//	PUT    /v1/workspace/doctree/{doc}/topic      {topic_id} ("" unlinks): the discussion topic
//	PUT    /v1/workspace/doctree/{doc}/lock       {restricted, rev}: only the caller reads it (wsdoc_lock.go)
//	POST   /v1/workspace/doctree/{doc}/images     an image's bytes: its img_http_path (wsdoc_media.go)
//	GET    /v1/workspace/doctree/{doc}/images/{name}  one uploaded image
//	GET    /v1/workspace/doctree/{doc}/tags       its workspace tags; POST {tag} adds, DELETE .../tags/{slug} removes (wsdoc_tags.go)
//
// A code block or an image is an item whose attrs carry kind "code" (src,
// lang) or "image" (img_http_path, img_name); the store checks them on every
// write (store.docAttrsCheck).
//
// The folders (spec 120 section 7, workspace_doc_nodes.go): a create
// answers 409 name_taken, doc_cap_reached, folder_cap_reached or depth, 400
// when the parent is a document, 404 when the parent is gone or another
// workspace's. A document create with a parent lands in that folder.
//
// The four outcomes (spec 3.3): committed (200 with the rev it produced), 412
// stale_rev (the doc rev on a structural op, the item rev on a text edit),
// 404 not_found (gone, or another tenant's: RLS reads it as 0 rows) and 422
// refused (a move into its own subtree, a delete of the root, a field off
// the list). A whole-document read (the grid, a whole subtree) is served up
// to DocTreeMaxItems items and answers 413 above it (spec 2.1, 6).
//
// Who: a signed-in member whose role grants docs.read / docs.write, or an
// agent (a box upload token), as the 075 workspace docs. The tenant is the
// caller's verified one, never the request's. A store without these ops (the
// memory store) answers 404 workspace_doc_tree_off.
//
// One file system (spec 137 T022, section 4.1.2): ?fs= picks the tree a
// route works on. fs=workspace (the default) is the caller's workspace;
// fs=repo is the repository docs, the reserved system tenant (rdb 0191),
// which every caller allowed docs.read in its own workspace reads through the
// same read routes. The repo tree is written only by its import
// (do_spl_doctree_import_md, spec 137 T030a), which runs as an agent or an
// admin of the operator workspace; any other caller's write with fs=repo
// answers 403 repo_docs_read_only. Any other fs value is 400 bad_query.
//
// Languages (spec 202 section 4.2, wsdoc_translation.go): ?locale= on a read
// of one document serves its translation; on the list and the nodes it picks
// the titles shown.

// DocTreeMaxItems is the whole-document read limit (spec 113 section 2.1).
const DocTreeMaxItems = 20000

const (
	docTreeMaxBody  = 2 << 20 // one item's body is <= 1,000,000 chars (rdb 0157)
	docTreeListMax  = 200
	docTreeHitsMax  = 100
	docTreeTitleMax = 1000
	docTreeBodyMax  = 1000000
	docTreeDocTitle = 500
	docTreeDocDesc  = 1000 // the meta description (rdb 0164)
	docTreeQueryMax = 200
)

// The ?fs= values (spec 137 T022).
const (
	docTreeFSWorkspace = "workspace"
	docTreeFSRepo      = "repo"
)

// docTreeStore is the store side: T002's ops plus the reads of wsdoc_hub.go.
type docTreeStore interface {
	DocCreateIn(ctx context.Context, tenant, folder, title, description, actor string) (string, string, error)
	DocCreateRestricted(ctx context.Context, tenant, folder, title, description, actor string) (string, string, error)
	DocLock(ctx context.Context, tenant, doc string, rev int64, on bool, actor string) (store.DocOpResult, error)
	DocFolderCreate(ctx context.Context, tenant string, f store.DocFolder) (string, error)
	DocNodes(ctx context.Context, tenant, parent string) (string, []store.DocNode, error)
	DocNodeMove(ctx context.Context, tenant, node, parent string) error
	DocFolderEdit(ctx context.Context, tenant, folder string, p store.DocFolderPatch) error
	DocFolderDelete(ctx context.Context, tenant, folder string, recursive bool) (store.DocFolderDeleted, error)
	DocRename(ctx context.Context, tenant, doc string, rev int64, title, actor string) (store.DocOpResult, error)
	DocDelete(ctx context.Context, tenant, doc string, rev int64) (store.DocOpResult, error)
	DocItemAdd(ctx context.Context, tenant string, r store.DocItemAddReq) (store.DocOpResult, error)
	DocItemMove(ctx context.Context, tenant string, r store.DocItemMoveReq) (store.DocOpResult, error)
	DocItemDeleteSubtree(ctx context.Context, tenant, doc string, rev int64, item, actor string) (store.DocOpResult, error)
	DocItemUpdateField(ctx context.Context, tenant, doc, item, field, value string, rev int64) (int64, error)
	DocSubtree(ctx context.Context, tenant, doc, item string) ([]store.DocItem, error)
	DocChildren(ctx context.Context, tenant, doc, parent string) (store.DocChildrenResult, error)
	DocList(ctx context.Context, tenant, topic string, limit int) ([]store.DocHead, error)
	DocHeadOf(ctx context.Context, tenant, doc string) (store.DocHead, error)
	DocSearch(ctx context.Context, tenant, doc, q string, limit int) ([]store.DocHit, error)
}

var _ docTreeStore = (*store.Postgres)(nil)

func (s *Server) routeDocTree(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/workspace/doctree", s.handleDocTreeList)
	mux.HandleFunc("POST /v1/workspace/doctree", s.handleDocTreeCreate)
	mux.HandleFunc("GET /v1/workspace/doctree/search", s.handleDocTreeSearch)
	mux.HandleFunc("GET /v1/workspace/doctree/status-prompt", s.handleDocTreeStatusPrompt)
	mux.HandleFunc("GET /v1/workspace/doctree/nodes", s.handleDocTreeNodes)
	mux.HandleFunc("POST /v1/workspace/doctree/folders", s.handleDocTreeFolderCreate)
	mux.HandleFunc("POST /v1/workspace/doctree/nodes/{node}/move", s.handleDocTreeNodeMove)
	mux.HandleFunc("PATCH /v1/workspace/doctree/folders/{folder}", s.handleDocTreeFolderEdit)
	mux.HandleFunc("DELETE /v1/workspace/doctree/folders/{folder}", s.handleDocTreeFolderDelete)
	mux.HandleFunc("GET /v1/workspace/doctree/{doc}", s.handleDocTreeHead)
	mux.HandleFunc("PATCH /v1/workspace/doctree/{doc}", s.handleDocTreeRename)
	mux.HandleFunc("DELETE /v1/workspace/doctree/{doc}", s.handleDocTreeDeleteDoc)
	mux.HandleFunc("GET /v1/workspace/doctree/{doc}/children", s.handleDocTreeChildren)
	mux.HandleFunc("GET /v1/workspace/doctree/{doc}/subtree", s.handleDocTreeSubtree)
	mux.HandleFunc("GET /v1/workspace/doctree/{doc}/grid", s.handleDocTreeGrid)
	mux.HandleFunc("GET /v1/workspace/doctree/{doc}/prompt", s.handleDocTreePrompt) // spec 204 QL-2, prompt_doc.go
	mux.HandleFunc("POST /v1/workspace/doctree/{doc}/items", s.handleDocTreeAdd)
	mux.HandleFunc("POST /v1/workspace/doctree/{doc}/items/{item}/move", s.handleDocTreeMove)
	mux.HandleFunc("DELETE /v1/workspace/doctree/{doc}/items/{item}", s.handleDocTreeDelete)
	mux.HandleFunc("PATCH /v1/workspace/doctree/{doc}/items/{item}", s.handleDocTreeEdit)
	mux.HandleFunc("PUT /v1/workspace/doctree/{doc}/topic", s.handleDocTreeTopic)
	mux.HandleFunc("PUT /v1/workspace/doctree/{doc}/lock", s.handleDocTreeLock)
	mux.HandleFunc("POST /v1/workspace/doctree/{doc}/images", s.handleDocTreeImagePut)
	mux.HandleFunc("GET /v1/workspace/doctree/{doc}/images/{name}", s.handleDocTreeImageGet)
	mux.HandleFunc("POST /v1/workspace/doctree/{doc}/media", s.handleDocTreeMediaPut)            // spec 190 H1
	mux.HandleFunc("POST /v1/workspace/doctree/{doc}/media/{name}/url", s.handleDocTreeMediaURL) // spec 190 H2
	mux.HandleFunc("GET /v1/workspace/media-signed/{tenant}/{key...}", s.handleDocMediaSigned)   // spec 190 B1, Dir stores only (DocMediaSignedPath)
	mux.HandleFunc("PUT /v1/workspace/doctree/{doc}/assets/{path...}", s.handleDocTreeAssetPut)
	mux.HandleFunc("GET /v1/workspace/doctree/{doc}/assets/{path...}", s.handleDocTreeAssetGet)
	s.routeDocTranslations(mux) // spec 202 section 4.2 (wsdoc_translation.go)
	s.routeDocTags(mux)         // spec 196 section 9: /v1/workspace/doctree/{doc}/tags (wsdoc_tags.go)
	mux.HandleFunc("OPTIONS /v1/workspace/doctree", s.docTreePreflight)
	mux.HandleFunc("OPTIONS /v1/workspace/doctree/{rest...}", s.docTreePreflight)
}

func (s *Server) docTreePreflight(w http.ResponseWriter, r *http.Request) {
	if s.allowOrigin(w, r) {
		h := w.Header()
		h.Set("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE")
		h.Set("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Locale")
		h.Set("Access-Control-Max-Age", corsMaxAge)
	}
	w.WriteHeader(http.StatusNoContent)
}

// docTreeCall is one resolved caller: tenant, who (member or box id), the
// store, and human: who when it is a signed-in member who is not an act-as
// clone, the only caller a restricted document opens to (spec 125 B8,
// wsdoc_lock.go), else "". home is the caller's own workspace (tenant is the
// system tenant with fs=repo); src is the source document when the route's
// {doc} is a translation (wsdoc_translation.go), else "".
type docTreeCall struct {
	tenant string
	home   string
	src    string
	who    string
	human  string
	agent  bool
	st     docTreeStore
}

// docTreeCaller resolves the caller as docsCaller does (an agent token, or a
// member holding perm), then the DB store, or writes the refusal. Who comes
// first: a demo visitor gets its 403 whatever the store.
func (s *Server) docTreeCaller(w http.ResponseWriter, r *http.Request, perm string) (docTreeCall, bool) {
	s.allowOrigin(w, r)
	fs := r.URL.Query().Get("fs")
	if fs != "" && fs != docTreeFSWorkspace && fs != docTreeFSRepo {
		writeErr(w, http.StatusBadRequest, "bad_query", "fs is workspace (the default) or repo")
		return docTreeCall{}, false
	}
	tenant, who, agent, ok := s.docTreeWho(w, r, perm)
	if !ok {
		return docTreeCall{}, false
	}
	human := s.docTreeHuman(r, tenant, who, agent)
	st, on := s.o.Store.(docTreeStore)
	if !on {
		writeErr(w, http.StatusNotFound, "workspace_doc_tree_off", "this hub's store has no workspace documents")
		return docTreeCall{}, false
	}
	home := tenant
	if fs == docTreeFSRepo {
		if perm != rbac.DocsRead && !s.repoDocsWriter(r.Context(), tenant, who, agent) {
			writeErr(w, http.StatusForbidden, "repo_docs_read_only",
				"the repo docs are read-only here: their import (do_spl_doctree_import_md) writes them, "+
					"as an agent or an admin of the operator workspace")
			return docTreeCall{}, false
		}
		tenant = store.SystemTenant
	}
	c := docTreeCall{tenant: tenant, home: home, who: who, human: human, agent: agent, st: st}
	if !s.docTranslationGate(w, r, &c, perm, r.PathValue("doc")) {
		return docTreeCall{}, false
	}
	if perm == rbac.DocsWrite && !s.promptDocsGuardPath(w, r, c) { // SPL-8920, wsdoc_prompt_guard.go
		return docTreeCall{}, false
	}
	return c, true
}

// repoDocsWriter reports whether the caller may write the repo docs (spec
// 137 T030a): an agent or an admin of the operator workspace, the identity
// their import runs as. Every other caller only reads them.
func (s *Server) repoDocsWriter(ctx context.Context, tenant, who string, agent bool) bool {
	op, err := s.operatorTenant(ctx)
	if err != nil || op == "" || tenant != op {
		return false
	}
	if agent {
		return true
	}
	a, err := s.access(ctx, who, tenant)
	return err == nil && a.Has(rbac.Admin)
}

// docTreeWho is the caller's verified tenant and id (a box, or a member), and
// whether it is a box.
func (s *Server) docTreeWho(w http.ResponseWriter, r *http.Request, perm string) (string, string, bool, bool) {
	if _, box, _, ok := s.bearerAny(r); ok && box != WUIBox {
		t, _, ok := s.tokenTenant(w, r)
		if !ok {
			return "", "", false, false
		}
		if !agentDocs(perm) {
			writeForbidden(w, perm, "agents are not granted "+perm)
			return "", "", false, false
		}
		return t.ID, box, true, true
	}
	t, hum, ok := s.humanTenant(w, r)
	if !ok {
		return "", "", false, false
	}
	if hum == "" {
		writeForbidden(w, perm, "workspace documents need a signed-in member session or an agent token")
		return "", "", false, false
	}
	if !s.permit(w, r, t.ID, hum, perm) {
		return "", "", false, false
	}
	return t.ID, hum, false, true
}

// docTreeFail answers err as its outcome: 412, 404, 409, 400, 422, else 500.
func docTreeFail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, store.ErrDocNodeConflict):
		writeErr(w, http.StatusConflict, strings.TrimPrefix(err.Error(), store.ErrDocNodeConflict.Error()+": "), err.Error())
	case errors.Is(err, store.ErrDocNodeParentDoc):
		writeErr(w, http.StatusBadRequest, "parent_is_document", "the parent is a document, not a folder")
	case errors.Is(err, store.ErrDocStale):
		writeErr(w, http.StatusPreconditionFailed, "stale_rev", "the document changed since you read it: reload")
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "not_found", "no such document or item")
	case errors.Is(err, store.ErrDocRefused):
		writeErr(w, http.StatusUnprocessableEntity, "refused", err.Error())
	default:
		writeErrCause(w, http.StatusInternalServerError, "internal", "workspace document store failed", err)
	}
}

// docTreeItem is one item on the wire. Outline is derived (1 / 1.1 / 1.1.1),
// never stored; the hidden root has "".
type docTreeItem struct {
	ID      string          `json:"id"`
	Parent  string          `json:"parent"`
	Ord     int             `json:"ord"`
	Outline string          `json:"outline"`
	Depth   int             `json:"depth"`
	Title   string          `json:"title"`
	Body    string          `json:"body"`
	Attrs   json.RawMessage `json:"attrs"`
	Rev     int64           `json:"rev"`
}

func docTreeItems(in []store.DocItem) []docTreeItem {
	out := make([]docTreeItem, 0, len(in))
	for _, it := range in {
		attrs := it.Attrs
		if len(attrs) == 0 {
			attrs = json.RawMessage("{}")
		}
		out = append(out, docTreeItem{ID: it.ID, Parent: it.ParentID, Ord: it.Ord, Outline: it.Outline,
			Depth: it.Depth, Title: it.Title, Body: it.Body, Attrs: attrs, Rev: it.Rev})
	}
	return out
}

// docTreeHead is one document on the wire.
type docTreeHead struct {
	ID        string `json:"id"`
	Title     string `json:"title"`
	Desc      string `json:"description"` // the meta description, "" = none
	Rev       int64  `json:"rev"`
	Items     int    `json:"items"` // the visible items: the hidden root is not counted
	Root      string `json:"root"`
	TopicID   string `json:"topic_id"`
	UpdatedAt string `json:"updated_at"`
	// Restricted is the one human who reads it (spec 125 B8), "" = the
	// workspace's. Only that human ever receives a non-empty value.
	Restricted string `json:"restricted_to_human"`
	// ReadOnly (the head read only, SPL-8920): a prompt doc the caller may
	// not write (wsdoc_prompt_guard.go); the editor shows it read-only.
	ReadOnly bool `json:"read_only,omitempty"`
}

func docTreeHeadOf(h store.DocHead) docTreeHead {
	return docTreeHead{ID: h.ID, Title: h.Title, Desc: h.Desc, Rev: h.Rev, Items: max(h.Items-1, 0), Root: h.RootID,
		TopicID: h.TopicID, UpdatedAt: h.UpdatedAt.UTC().Format("2006-01-02T15:04:05.000Z"), Restricted: h.Restricted}
}

var docTreeUUIDRe = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

func (s *Server) handleDocTreeList(w http.ResponseWriter, r *http.Request) {
	c, ok := s.docTreeCaller(w, r, rbac.DocsRead)
	if !ok {
		return
	}
	topic := strings.TrimSpace(r.URL.Query().Get("topic"))
	if topic != "" && !docTreeUUIDRe.MatchString(topic) {
		writeErr(w, http.StatusBadRequest, "bad_query", "topic is a topic id")
		return
	}
	hs, err := c.st.DocList(r.Context(), c.tenant, topic, docTreeListMax)
	if err != nil {
		docTreeFail(w, err)
		return
	}
	srcs := make([]string, 0, len(hs))
	for _, h := range hs {
		srcs = append(srcs, h.ID)
	}
	titles, ok := s.docTranslationTitles(w, r, c, srcs)
	if !ok {
		return
	}
	out := make([]docTreeHead, 0, len(hs))
	for _, h := range hs {
		h.Title = cmp.Or(titles[h.ID], h.Title)
		out = append(out, docTreeHeadOf(h))
	}
	writeJSON(w, http.StatusOK, map[string]any{"docs": out})
}

func (s *Server) handleDocTreeCreate(w http.ResponseWriter, r *http.Request) {
	c, ok := s.docTreeCaller(w, r, rbac.DocsWrite)
	if !ok {
		return
	}
	var in struct {
		Title       string `json:"title"`
		Description string `json:"description"`
		Parent      string `json:"parent"`
		Restricted  bool   `json:"restricted"`
	}
	if !readJSONStrict(w, r, &in, docTreeMaxBody, "invalid JSON body (only title, description, parent, restricted)") {
		return
	}
	create := c.st.DocCreateIn
	if in.Restricted {
		if !docTreeLockable(w, c) {
			return
		}
		create = c.st.DocCreateRestricted
	}
	if !s.promptDocsGuardDest(w, r, c, in.Parent, "") {
		return
	}
	in.Title = store.DocTitle(in.Title)
	in.Description = strings.TrimSpace(in.Description)
	if utf8.RuneCountInString(in.Title) > docTreeDocTitle || utf8.RuneCountInString(in.Description) > docTreeDocDesc {
		writeErr(w, http.StatusBadRequest, "bad_request", "title is at most 500 characters, description at most 1000")
		return
	}
	doc, root, err := create(r.Context(), c.tenant, in.Parent, in.Title, in.Description, c.who)
	if err != nil {
		docTreeFail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"id": doc, "root": root, "rev": 1})
}

// handleDocTreeRename renames the document under the doc lock: rev is the
// doc rev read (0 = none), "" or blanks give store.DocUntitled.
func (s *Server) handleDocTreeRename(w http.ResponseWriter, r *http.Request) {
	c, ok := s.docTreeCaller(w, r, rbac.DocsWrite)
	if !ok {
		return
	}
	var in struct {
		Title string `json:"title"`
		Rev   int64  `json:"rev"`
	}
	if !readJSONStrict(w, r, &in, docTreeMaxBody, "invalid JSON body (only title, rev)") {
		return
	}
	title := store.DocTitle(in.Title)
	if utf8.RuneCountInString(title) > docTreeDocTitle {
		writeErr(w, http.StatusBadRequest, "bad_request", "title is at most 500 characters")
		return
	}
	res, err := c.st.DocRename(r.Context(), c.tenant, r.PathValue("doc"), in.Rev, title, c.who)
	if err != nil {
		docTreeFail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"rev": res.Rev, "title": title})
}

// handleDocTreeDeleteDoc deletes the whole document under the doc lock, its
// items and rev log with it: ?rev= is the doc rev read (0 = none).
func (s *Server) handleDocTreeDeleteDoc(w http.ResponseWriter, r *http.Request) {
	c, ok := s.docTreeCaller(w, r, rbac.DocsWrite)
	if !ok {
		return
	}
	rev, ok := docTreeRevQuery(w, r)
	if !ok {
		return
	}
	doc := r.PathValue("doc")
	res, err := c.st.DocDelete(r.Context(), c.tenant, doc, rev)
	if err != nil {
		docTreeFail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"rev": res.Rev, "doc": doc, "deleted": true})
}

// docTreeRevQuery is the ?rev= of a delete (absent = 0, no precondition), or
// writes the 400.
func docTreeRevQuery(w http.ResponseWriter, r *http.Request) (int64, bool) {
	v := r.URL.Query().Get("rev")
	if v == "" {
		return 0, true
	}
	n, err := strconv.ParseInt(v, 10, 64)
	if err != nil || n < 0 {
		writeErr(w, http.StatusBadRequest, "bad_query", "rev is the doc rev you read")
		return 0, false
	}
	return n, true
}

func (s *Server) handleDocTreeHead(w http.ResponseWriter, r *http.Request) {
	c, ok := s.docTreeReader(w, r)
	if !ok {
		return
	}
	h, err := c.st.DocHeadOf(r.Context(), c.tenant, r.PathValue("doc"))
	if err != nil {
		docTreeFail(w, err)
		return
	}
	out := docTreeHeadOf(h)
	out.ReadOnly = s.promptDocsReadOnly(r.Context(), c, cmp.Or(c.src, h.ID)) // SPL-8920: the editor's read-only state
	lang, err := s.docHeadLangOf(r, c, h.ID)
	if err != nil {
		docTreeFail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, docTreeHeadFull{docTreeHead: out, docHeadLang: lang})
}

// handleDocTreeChildren is the lazy unit (spec 6): one node's children and
// its ancestors' ord path, never an offset page over the whole document. The
// doc rev is read first, so a write in between makes the next op a 412. The
// outline is the store's number of the parent (spec 137 T012a: "" when it or
// one above it is unnumbered), not its ord path.
func (s *Server) handleDocTreeChildren(w http.ResponseWriter, r *http.Request) {
	c, ok := s.docTreeReader(w, r)
	if !ok {
		return
	}
	doc := r.PathValue("doc")
	h, err := c.st.DocHeadOf(r.Context(), c.tenant, doc)
	if err != nil {
		docTreeFail(w, err)
		return
	}
	parent := r.URL.Query().Get("parent")
	res, err := c.st.DocChildren(r.Context(), c.tenant, doc, parent)
	if err != nil {
		docTreeFail(w, err)
		return
	}
	if parent == "" {
		parent = h.RootID
	}
	path := res.Path
	if path == nil {
		path = []int{}
	}
	writeJSON(w, http.StatusOK, map[string]any{"doc": doc, "rev": h.Rev, "parent": parent,
		"path": path, "outline": res.Outline, "items": docTreeItems(res.Items)})
}

func docTreeTooLarge(w http.ResponseWriter) {
	writeErr(w, http.StatusRequestEntityTooLarge, "doc_too_large",
		"more than 20000 items: open it by section (children, subtree of an item)")
}

// docTreeWhole reads item's subtree ("" = the whole document, without the
// hidden root) under the size gate, 413 above DocTreeMaxItems: a whole
// document is gated on its count before the read. ok false = answered.
func docTreeWhole(w http.ResponseWriter, r *http.Request, c docTreeCall, item string) (store.DocHead, []store.DocItem, bool) {
	doc := r.PathValue("doc")
	h, err := c.st.DocHeadOf(r.Context(), c.tenant, doc)
	if err != nil {
		docTreeFail(w, err)
		return h, nil, false
	}
	if item == "" && h.Items-1 > DocTreeMaxItems {
		docTreeTooLarge(w)
		return h, nil, false
	}
	items, err := c.st.DocSubtree(r.Context(), c.tenant, doc, item)
	if err != nil {
		docTreeFail(w, err)
		return h, nil, false
	}
	if len(items) > DocTreeMaxItems+1 { // a section: its root plus 20,000 under it
		docTreeTooLarge(w)
		return h, nil, false
	}
	if item == "" && len(items) > 0 && items[0].ParentID == "" {
		items = items[1:]
	}
	return h, items, true
}

func (s *Server) handleDocTreeSubtree(w http.ResponseWriter, r *http.Request) {
	c, ok := s.docTreeReader(w, r)
	if !ok {
		return
	}
	h, items, ok := docTreeWhole(w, r, c, r.URL.Query().Get("item"))
	if !ok {
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"doc": h.ID, "rev": h.Rev, "items": docTreeItems(items)})
}

// docTreeSortKeys are the grid's sort columns; "outline" (the default) is
// document order. attr:<key> sorts on one attrs value, as text.
var docTreeSortKeys = map[string]func(a, b *store.DocItem) int{
	"title": func(a, b *store.DocItem) int {
		return strings.Compare(strings.ToLower(a.Title), strings.ToLower(b.Title))
	},
	"body": func(a, b *store.DocItem) int {
		return strings.Compare(strings.ToLower(a.Body), strings.ToLower(b.Body))
	},
	"rev":   func(a, b *store.DocItem) int { return cmp.Compare(a.Rev, b.Rev) },
	"depth": func(a, b *store.DocItem) int { return a.Depth - b.Depth },
}

// docTreeAttr is one attrs value as text ("" when absent).
func docTreeAttr(it *store.DocItem, key string) string {
	return docTreeAttrOf(docTreeAttrs(it), key)
}

// docTreeAttrs is the item's attrs object, read once for every key a grid
// filter, picker or facet asks of it; nil when it is not one.
func docTreeAttrs(it *store.DocItem) map[string]any {
	var m map[string]any
	if json.Unmarshal(it.Attrs, &m) != nil {
		return nil
	}
	return m
}

// docTreeAttrOf is docTreeAttr on attrs already read by docTreeAttrs.
func docTreeAttrOf(m map[string]any, key string) string {
	switch v := m[key].(type) {
	case nil:
		return ""
	case string:
		return v
	default:
		b, _ := json.Marshal(v)
		return string(b)
	}
}

// docTreeSorter is the comparison of sort, nil = document order, or false
// when sort names no column.
func docTreeSorter(sortKey string) (func(a, b *store.DocItem) int, bool) {
	if sortKey == "" || sortKey == "outline" {
		return nil, true
	}
	if key, ok := strings.CutPrefix(sortKey, "attr:"); ok && key != "" {
		return func(a, b *store.DocItem) int {
			return strings.Compare(docTreeAttr(a, key), docTreeAttr(b, key))
		}, true
	}
	f, ok := docTreeSortKeys[sortKey]
	return f, ok
}

// docTreeFilter keeps the items whose title, body or outline contains q
// (case-insensitive); the order is kept.
func docTreeFilter(items []store.DocItem, q string) []store.DocItem {
	q = strings.ToLower(strings.TrimSpace(q))
	if q == "" {
		return items
	}
	out := items[:0:0]
	for _, it := range items {
		if strings.Contains(strings.ToLower(it.Title), q) || strings.Contains(strings.ToLower(it.Body), q) ||
			strings.HasPrefix(it.Outline, q) {
			out = append(out, it)
		}
	}
	return out
}

// docTreeColText is one grid column's text as the per-column filter reads
// it; meta is the item's attrs as "key: value" lines (the WUI's Meta cell).
var docTreeColText = map[string]func(it *store.DocItem) string{
	"outline": func(it *store.DocItem) string { return it.Outline },
	"level":   func(it *store.DocItem) string { return strconv.Itoa(it.Depth) },
	"title":   func(it *store.DocItem) string { return it.Title },
	"body":    func(it *store.DocItem) string { return it.Body },
	"meta":    docTreeMeta,
}

var docTreeSpaces = regexp.MustCompile(`\s+`)

// docTreeMeta is the item's attrs, one "key: value" line each in key order;
// an empty or blank value is left out, a non-string value is its JSON.
func docTreeMeta(it *store.DocItem) string {
	m := docTreeAttrs(it)
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	slices.Sort(keys)
	lines := make([]string, 0, len(keys))
	for _, k := range keys {
		v := strings.TrimSpace(docTreeSpaces.ReplaceAllString(docTreeAttrOf(m, k), " "))
		if v == "" {
			continue
		}
		lines = append(lines, k+": "+v)
	}
	return strings.Join(lines, "\n")
}

// docTreeFold is s as the column filter compares it: lower case, with no
// space around a colon, so "status:open" finds the meta line "status: open".
func docTreeFold(s string) string {
	s = strings.ToLower(s)
	for _, sp := range []string{" :", ": "} {
		for strings.Contains(s, sp) {
			s = strings.ReplaceAll(s, sp, ":")
		}
	}
	return s
}

// docTreeColFilters reads the grid's per-column filters, f.<col>=<text>:
// the non-blank ones, folded; false on an unknown column or an over-long text.
func docTreeColFilters(v map[string][]string) (map[string]string, bool) {
	out := map[string]string{}
	for k, vals := range v {
		col, ok := strings.CutPrefix(k, "f.")
		if !ok {
			continue
		}
		if docTreeColText[col] == nil || len(vals) != 1 || utf8.RuneCountInString(vals[0]) > docTreeQueryMax {
			return nil, false
		}
		if q := strings.TrimSpace(vals[0]); q != "" {
			out[col] = docTreeFold(q)
		}
	}
	return out, true
}

// docTreeColFilter keeps the items whose every filtered column contains its
// text (case-insensitive); the order is kept.
func docTreeColFilter(items []store.DocItem, cols map[string]string) []store.DocItem {
	if len(cols) == 0 {
		return items
	}
	out := items[:0:0]
	for i := range items {
		keep := true
		for col, q := range cols {
			if !strings.Contains(docTreeFold(docTreeColText[col](&items[i])), q) {
				keep = false
				break
			}
		}
		if keep {
			out = append(out, items[i])
		}
	}
	return out
}

// docTreeKeyRx is an attrs key a picker filters or lists (a.<key>, facets).
var docTreeKeyRx = regexp.MustCompile(`^[A-Za-z0-9_.-]{1,64}$`)

// docTreeLevelRx is a level= picker value: a depth, digits with no sign,
// point or leading zero (01 and +1 are refused, not matched against nothing).
var docTreeLevelRx = regexp.MustCompile(`^[1-9][0-9]*$`)

// docTreeDigitsRx is a facet value the facet order reads as a number.
var docTreeDigitsRx = regexp.MustCompile(`^[0-9]+$`)

// docTreeFacetsMax caps the facets one grid read lists, docTreeFacetValuesMax
// the distinct values each one returns.
const (
	docTreeFacetsMax      = 10
	docTreeFacetValuesMax = 200
)

// docTreePicks reads the grid's value pickers: level=<n> keeps that depth,
// a.<key>=<value> the items whose attrs value equals it (any case). The
// result maps "level" or "a.<key>" to the folded value; false on a bad one.
func docTreePicks(v map[string][]string) (map[string]string, bool) {
	out := map[string]string{}
	for k, vals := range v {
		key, isAttr := strings.CutPrefix(k, "a.")
		if k != "level" && !isAttr {
			continue
		}
		if len(vals) != 1 || utf8.RuneCountInString(vals[0]) > docTreeQueryMax || (isAttr && !docTreeKeyRx.MatchString(key)) {
			return nil, false
		}
		val := strings.TrimSpace(vals[0])
		if k == "level" && val != "" && !docTreeLevelRx.MatchString(val) {
			return nil, false
		}
		if val != "" {
			out[k] = strings.ToLower(val)
		}
	}
	return out, true
}

// docTreePickOf is the item's value under a picker key, folded for
// docTreePicks; m is the item's attrs (docTreeAttrs).
func docTreePickOf(it *store.DocItem, m map[string]any, k string) string {
	if k == "level" {
		return strconv.Itoa(it.Depth)
	}
	return strings.ToLower(strings.TrimSpace(docTreeAttrOf(m, strings.TrimPrefix(k, "a."))))
}

// docTreePick keeps the items that hold every picked value; the order is kept.
func docTreePick(items []store.DocItem, picks map[string]string) []store.DocItem {
	if len(picks) == 0 {
		return items
	}
	out := items[:0:0]
	for i := range items {
		keep := true
		m := docTreeAttrs(&items[i])
		for k, want := range picks {
			if docTreePickOf(&items[i], m, k) != want {
				keep = false
				break
			}
		}
		if keep {
			out = append(out, items[i])
		}
	}
	return out
}

// docTreeFacetKeys reads facets=<key>,...: "level" or attrs keys; false on a
// bad key or more than docTreeFacetsMax.
func docTreeFacetKeys(raw string) ([]string, bool) {
	if strings.TrimSpace(raw) == "" {
		return nil, true
	}
	keys := strings.Split(raw, ",")
	if len(keys) > docTreeFacetsMax {
		return nil, false
	}
	for i, k := range keys {
		keys[i] = strings.TrimSpace(k)
		if !docTreeKeyRx.MatchString(keys[i]) {
			return nil, false
		}
	}
	return keys, true
}

// docTreeFacets lists, per key, the distinct non-empty values the whole
// document holds (level: the depths), sorted: the first docTreeFacetValuesMax
// in document order, a value told apart from another only by case once.
func docTreeFacets(items []store.DocItem, keys []string) map[string][]string {
	out := make(map[string][]string, len(keys))
	seen := make(map[string]map[string]bool, len(keys))
	for _, k := range keys {
		out[k] = []string{}
		seen[k] = map[string]bool{}
	}
	for i := range items {
		m := docTreeAttrs(&items[i])
		for _, k := range keys {
			v := strconv.Itoa(items[i].Depth)
			if k != "level" {
				v = strings.TrimSpace(docTreeAttrOf(m, k))
			}
			if v != "" && !seen[k][strings.ToLower(v)] && len(out[k]) < docTreeFacetValuesMax {
				seen[k][strings.ToLower(v)] = true
				out[k] = append(out[k], v)
			}
		}
	}
	for _, k := range keys {
		slices.SortFunc(out[k], docTreeFacetOrder)
	}
	return out
}

// docTreeFacetOrder is a total order: numbers (digits only) first, by value
// then by their text ("01" before "1"); then text without case, then by its
// bytes. A number of any length compares without overflow.
func docTreeFacetOrder(a, b string) int {
	da, db := docTreeDigitsRx.MatchString(a), docTreeDigitsRx.MatchString(b)
	switch {
	case da && db:
		ta, tb := strings.TrimLeft(a, "0"), strings.TrimLeft(b, "0")
		if c := cmp.Compare(len(ta), len(tb)); c != 0 {
			return c
		}
		if c := strings.Compare(ta, tb); c != 0 {
			return c
		}
	case da:
		return -1
	case db:
		return 1
	default:
		if c := strings.Compare(strings.ToLower(a), strings.ToLower(b)); c != 0 {
			return c
		}
	}
	return strings.Compare(a, b)
}

// handleDocTreeGrid is the grid view: the whole document in document order
// (the outline), filtered by q, the per-column f.<col> and the pickers
// level / a.<key> (all must hold), and sorted by one column; facets= lists
// the values the whole document holds for the pickers, ties kept in
// document order. 413 above DocTreeMaxItems.
func (s *Server) handleDocTreeGrid(w http.ResponseWriter, r *http.Request) {
	c, ok := s.docTreeReader(w, r)
	if !ok {
		return
	}
	v := r.URL.Query()
	less, ok := docTreeSorter(v.Get("sort"))
	if !ok {
		writeErr(w, http.StatusBadRequest, "bad_query", "sort is outline, title, body, rev, depth or attr:<key>")
		return
	}
	if utf8.RuneCountInString(v.Get("q")) > docTreeQueryMax {
		writeErr(w, http.StatusBadRequest, "bad_query", "q is at most 200 characters")
		return
	}
	cols, ok := docTreeColFilters(v)
	picks, okPick := docTreePicks(v)
	facetKeys, okFacet := docTreeFacetKeys(v.Get("facets"))
	if !ok || !okPick || !okFacet {
		writeErr(w, http.StatusBadRequest, "bad_query", "f.<col> (outline, level, title, body, meta), level=<n>, a.<key> each one value of at most 200 characters; facets at most 10 keys")
		return
	}
	h, items, ok := docTreeWhole(w, r, c, "")
	if !ok {
		return
	}
	facets := docTreeFacets(items, facetKeys)
	items = docTreePick(docTreeColFilter(docTreeFilter(items, v.Get("q")), cols), picks)
	desc := v.Get("desc") == "1"
	switch {
	case less != nil && desc:
		sort.SliceStable(items, func(i, j int) bool { return less(&items[j], &items[i]) < 0 })
	case less != nil:
		sort.SliceStable(items, func(i, j int) bool { return less(&items[i], &items[j]) < 0 })
	case desc:
		slices.Reverse(items)
	}
	out := map[string]any{"doc": h.ID, "rev": h.Rev, "total": len(items), "items": docTreeItems(items)}
	if facetKeys != nil {
		out["facets"] = facets
	}
	writeJSON(w, http.StatusOK, out)
}

func (s *Server) handleDocTreeSearch(w http.ResponseWriter, r *http.Request) {
	c, ok := s.docTreeCaller(w, r, rbac.DocsRead)
	if !ok {
		return
	}
	v := r.URL.Query()
	q := strings.TrimSpace(v.Get("q"))
	if q == "" || utf8.RuneCountInString(q) > docTreeQueryMax {
		writeErr(w, http.StatusBadRequest, "bad_query", "q is 1..200 characters")
		return
	}
	if !s.docTranslationGate(w, r, &c, rbac.DocsRead, v.Get("doc")) {
		return
	}
	hits, err := c.st.DocSearch(r.Context(), c.tenant, v.Get("doc"), q, docTreeHitsMax)
	if err != nil {
		docTreeFail(w, err)
		return
	}
	out := make([]map[string]any, 0, len(hits))
	for _, h := range hits {
		out = append(out, map[string]any{"doc": h.DocID, "item": h.ItemID, "title": h.Title, "rank": h.Rank})
	}
	writeJSON(w, http.StatusOK, map[string]any{"hits": out})
}

// docTreeTextOK refuses a title or body over rdb 0157's limits (400, not a
// constraint error from the DB).
func docTreeTextOK(w http.ResponseWriter, title, body string) bool {
	if utf8.RuneCountInString(title) > docTreeTitleMax || utf8.RuneCountInString(body) > docTreeBodyMax {
		writeErr(w, http.StatusBadRequest, "bad_request", "title is at most 1000 characters, body at most 1000000")
		return false
	}
	return true
}

// docTreeRoot is the doc's root id when id is "" (the top level), else id.
func docTreeRoot(ctx context.Context, c docTreeCall, doc, id string) (string, error) {
	if id != "" {
		return id, nil
	}
	h, err := c.st.DocHeadOf(ctx, c.tenant, doc)
	return h.RootID, err
}

func (s *Server) handleDocTreeAdd(w http.ResponseWriter, r *http.Request) {
	c, ok := s.docTreeCaller(w, r, rbac.DocsWrite)
	if !ok {
		return
	}
	var in struct {
		Rev    int64           `json:"rev"`
		Anchor string          `json:"anchor"`
		Where  string          `json:"where"`
		Ord    int             `json:"ord"`
		Title  string          `json:"title"`
		Body   string          `json:"body"`
		Attrs  json.RawMessage `json:"attrs"`
	}
	if !readJSONStrict(w, r, &in, docTreeMaxBody, "invalid JSON body (only rev, anchor, where, ord, title, body, attrs)") ||
		!docTreeTextOK(w, in.Title, in.Body) {
		return
	}
	doc := r.PathValue("doc")
	anchor, err := docTreeRoot(r.Context(), c, doc, in.Anchor)
	if err == nil {
		var res store.DocOpResult
		res, err = c.st.DocItemAdd(r.Context(), c.tenant, store.DocItemAddReq{DocID: doc, Rev: in.Rev, Anchor: anchor,
			Where: store.DocWhere(in.Where), Ord: in.Ord, Title: in.Title, Body: in.Body, Attrs: docTreeAttrsArg(in.Attrs), Actor: c.who})
		if err == nil {
			writeJSON(w, http.StatusOK, map[string]any{"rev": res.Rev, "item": res.ItemID})
			return
		}
	}
	docTreeFail(w, err)
}

// docTreeAttrsArg is the add's attrs as the store takes them: "" when absent
// or null, else the raw JSON (the store refuses anything but an object).
func docTreeAttrsArg(raw json.RawMessage) string {
	if t := strings.TrimSpace(string(raw)); t != "null" {
		return t
	}
	return ""
}

func (s *Server) handleDocTreeMove(w http.ResponseWriter, r *http.Request) {
	c, ok := s.docTreeCaller(w, r, rbac.DocsWrite)
	if !ok {
		return
	}
	var in struct {
		Rev    int64  `json:"rev"`
		Parent string `json:"parent"`
		Ord    int    `json:"ord"`
	}
	if !readJSONStrict(w, r, &in, docTreeMaxBody, "invalid JSON body (only rev, parent, ord)") {
		return
	}
	doc := r.PathValue("doc")
	parent, err := docTreeRoot(r.Context(), c, doc, in.Parent)
	if err == nil {
		var res store.DocOpResult
		res, err = c.st.DocItemMove(r.Context(), c.tenant, store.DocItemMoveReq{DocID: doc, Rev: in.Rev,
			ItemID: r.PathValue("item"), Parent: parent, Ord: in.Ord, Actor: c.who})
		if err == nil {
			writeJSON(w, http.StatusOK, map[string]any{"rev": res.Rev, "item": res.ItemID})
			return
		}
	}
	docTreeFail(w, err)
}

func (s *Server) handleDocTreeDelete(w http.ResponseWriter, r *http.Request) {
	c, ok := s.docTreeCaller(w, r, rbac.DocsWrite)
	if !ok {
		return
	}
	rev, ok := docTreeRevQuery(w, r)
	if !ok {
		return
	}
	res, err := c.st.DocItemDeleteSubtree(r.Context(), c.tenant, r.PathValue("doc"), rev, r.PathValue("item"), c.who)
	if err != nil {
		docTreeFail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"rev": res.Rev, "item": res.ItemID})
}

// handleDocTreeEdit is a text edit (one grid cell, a title, a body): the
// item rev is the precondition, the doc rev does not move.
func (s *Server) handleDocTreeEdit(w http.ResponseWriter, r *http.Request) {
	c, ok := s.docTreeCaller(w, r, rbac.DocsWrite)
	if !ok {
		return
	}
	var in struct {
		Field string `json:"field"`
		Value string `json:"value"`
		Rev   int64  `json:"rev"`
	}
	if !readJSONStrict(w, r, &in, docTreeMaxBody, "invalid JSON body (only field, value, rev)") {
		return
	}
	if (in.Field == "title" && !docTreeTextOK(w, in.Value, "")) || (in.Field != "title" && !docTreeTextOK(w, "", in.Value)) {
		return
	}
	rev, err := c.st.DocItemUpdateField(r.Context(), c.tenant, r.PathValue("doc"), r.PathValue("item"), in.Field, in.Value, in.Rev)
	if err != nil {
		docTreeFail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"item_rev": rev})
}

// handleDocTreeTopic links the document to its discussion topic (spec 6,
// the 075 T015/T016 link): the topic id lives in the hidden root's
// attrs.topic_id, written by T002's text edit under the root's rev, so two
// concurrent links end as one 200 and one 412.
func (s *Server) handleDocTreeTopic(w http.ResponseWriter, r *http.Request) {
	c, ok := s.docTreeCaller(w, r, rbac.DocsWrite)
	if !ok {
		return
	}
	var in struct {
		TopicID string `json:"topic_id"`
	}
	if !readJSONStrict(w, r, &in, docTreeMaxBody, "invalid JSON body (only topic_id)") {
		return
	}
	if in.TopicID != "" && !docTreeUUIDRe.MatchString(in.TopicID) {
		writeErr(w, http.StatusBadRequest, "bad_request", "topic_id is a topic id, or \"\" to unlink")
		return
	}
	doc := r.PathValue("doc")
	h, err := c.st.DocHeadOf(r.Context(), c.tenant, doc)
	if err != nil {
		docTreeFail(w, err)
		return
	}
	attrs := map[string]any{}
	_ = json.Unmarshal(h.RootAttrs, &attrs)
	if in.TopicID == "" {
		delete(attrs, "topic_id")
	} else {
		attrs["topic_id"] = in.TopicID
	}
	raw, _ := json.Marshal(attrs)
	if _, err := c.st.DocItemUpdateField(r.Context(), c.tenant, doc, h.RootID, "attrs", string(raw), h.RootRev); err != nil {
		docTreeFail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"doc": doc, "topic_id": in.TopicID})
}
