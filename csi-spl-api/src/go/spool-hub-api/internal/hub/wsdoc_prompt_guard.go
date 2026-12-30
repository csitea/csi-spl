package hub

import (
	"cmp"
	"context"
	"errors"
	"net/http"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The prompt docs' write right (SPL-8920, spec 200 section 6.3; owner HUM-10,
// forms c47b0aa8 "Who may change the prompt texts in Qto? Only the admins"
// and 89e427db B): the Qto folder /prompts/sys of a workspace and all under
// it (the fleet's prompt masters, spec 137 section 10.7) is written only by
// that workspace's admins. Every other role, an act-as clone and every agent
// token get 403 prompt_docs_admin_only on a create, an edit, a move, a lock,
// a tag, an upload or a delete there; reading is as before (docs.read).
//
// The guarded places, by folder path (names compared case-insensitively, as
// the sibling name index does):
//
//   - a document whose folders start /prompts/sys;
//   - a folder at /prompts/sys or under it, and the folder /prompts itself
//     (its rename, move or delete would carry /prompts/sys out of the guard);
//   - a destination: a new or moved document whose new folder is guarded, a
//     new, moved or renamed folder whose new path is /prompts, /prompts/sys
//     or under it.
//
// The doc's own workspace's admins (TenantOwner or the admin role, not an
// act-as clone) write there; another workspace's admin never reaches the doc
// (RLS, 404). A failed lookup refuses (500), never writes.

// codePromptDocsAdminOnly is the refusal's token.
const codePromptDocsAdminOnly = "prompt_docs_admin_only"

// The guarded folder path, /prompts/sys.
const (
	promptDocsTop = "prompts"
	promptDocsSys = "sys"
)

// docPlacer is the store's place lookup (store.Postgres.DocPlaceOf).
type docPlacer interface {
	DocPlaceOf(ctx context.Context, tenant, ref string, byDoc bool) (store.DocPlace, error)
}

var _ docPlacer = (*store.Postgres)(nil)

// promptDocsHolds: a document in the folders dir is a prompt doc.
func promptDocsHolds(dir []string) bool {
	return len(dir) >= 2 && strings.EqualFold(dir[0], promptDocsTop) && strings.EqualFold(dir[1], promptDocsSys)
}

// promptDocsTouches: a folder at path is /prompts, /prompts/sys or under it.
func promptDocsTouches(path []string) bool {
	return len(path) >= 1 && strings.EqualFold(path[0], promptDocsTop) &&
		(len(path) == 1 || strings.EqualFold(path[1], promptDocsSys))
}

// promptPlaceGuarded: a write on the node at p is guarded.
func promptPlaceGuarded(p store.DocPlace) bool {
	if p.Kind == "folder" {
		return promptDocsTouches(p.Folders)
	}
	return p.Kind == "doc" && promptDocsHolds(p.Folders)
}

// promptDocsAdmin reports whether c writes the prompt docs: a signed-in
// member of c.tenant who is its owner or holds the admin role, and is no
// act-as clone. An agent token never does.
func (s *Server) promptDocsAdmin(ctx context.Context, c docTreeCall) bool {
	if c.agent || c.who == "" {
		return false
	}
	a, err := s.access(ctx, c.who, c.tenant)
	if err != nil || !(a.TenantOwner || a.Has(rbac.Admin)) {
		return false
	}
	return !s.readerIsActAsClone(ctx, c.tenant, c.who)
}

// promptDocsPlace is ref's place, or writes the refusal: a store without
// the lookup or a failed one refuses (500, fail closed). A node that does
// not exist is ok=false with found=false: the write answers its own 404.
func promptDocsPlace(w http.ResponseWriter, r *http.Request, c docTreeCall, ref string, byDoc bool) (store.DocPlace, bool, bool) {
	pl, on := c.st.(docPlacer)
	if !on {
		writeErr(w, http.StatusInternalServerError, "prompt_docs_guard_off", "this hub's store cannot place a document: refusing the write")
		return store.DocPlace{}, false, false
	}
	p, err := pl.DocPlaceOf(r.Context(), c.tenant, ref, byDoc)
	if errors.Is(err, store.ErrNotFound) {
		return p, false, true
	}
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "prompt_docs_guard_failed", "could not read where the document sits: refusing the write", err)
		return p, false, false
	}
	return p, true, true
}

// promptDocsRefuse writes the 403 when guarded and c is no admin; true =
// the write may go on.
func (s *Server) promptDocsRefuse(w http.ResponseWriter, r *http.Request, c docTreeCall, guarded bool) bool {
	if !guarded || s.promptDocsAdmin(r.Context(), c) {
		return true
	}
	writeErr(w, http.StatusForbidden, codePromptDocsAdminOnly,
		"the prompt documents (folder /prompts/sys) are written by this workspace's admins only; you can read them")
	return false
}

// promptDocsGuardNode guards a write on the existing node ref (a document
// with byDoc). The repo docs (the system tenant) have their own rule.
func (s *Server) promptDocsGuardNode(w http.ResponseWriter, r *http.Request, c docTreeCall, ref string, byDoc bool) bool {
	if c.tenant == store.SystemTenant {
		return true
	}
	p, found, ok := promptDocsPlace(w, r, c, ref, byDoc)
	if !ok || !found {
		return ok
	}
	return s.promptDocsRefuse(w, r, c, promptPlaceGuarded(p))
}

// promptDocsGuardDest guards a node landing in parent ("" = the root): a
// folder named folder, or a document when folder is "".
func (s *Server) promptDocsGuardDest(w http.ResponseWriter, r *http.Request, c docTreeCall, parent, folder string) bool {
	if c.tenant == store.SystemTenant {
		return true
	}
	p, found, ok := promptDocsPlace(w, r, c, parent, false)
	if !ok || !found {
		return ok
	}
	if folder == "" {
		return s.promptDocsRefuse(w, r, c, promptDocsHolds(p.Folders))
	}
	return s.promptDocsRefuse(w, r, c, promptDocsTouches(append(append([]string{}, p.Folders...), folder)))
}

// promptDocsGuardPath is docTreeCaller's guard of a write route's path: its
// {doc}, {folder} or {node}. The writes whose target is in the body (a
// create, a move's destination, a folder's new name) call
// promptDocsGuardDest or promptDocsGuardRename too. A translation has no
// place of its own: its source's decides (c.src, spec 202).
func (s *Server) promptDocsGuardPath(w http.ResponseWriter, r *http.Request, c docTreeCall) bool {
	if doc := cmp.Or(c.src, r.PathValue("doc")); doc != "" {
		return s.promptDocsGuardNode(w, r, c, doc, true)
	}
	for _, k := range []string{"folder", "node"} {
		if ref := r.PathValue(k); ref != "" {
			return s.promptDocsGuardNode(w, r, c, ref, false)
		}
	}
	return true
}

// promptDocsGuardMove guards a node's move to parent: where it lands, by
// its own kind and name.
func (s *Server) promptDocsGuardMove(w http.ResponseWriter, r *http.Request, c docTreeCall, node, parent string) bool {
	if c.tenant == store.SystemTenant {
		return true
	}
	p, found, ok := promptDocsPlace(w, r, c, node, false)
	if !ok || !found {
		return ok
	}
	name := ""
	if p.Kind == "folder" && len(p.Folders) > 0 {
		name = p.Folders[len(p.Folders)-1]
	}
	return s.promptDocsGuardDest(w, r, c, parent, name)
}

// promptDocsGuardRename guards a folder's new name: its path once renamed.
func (s *Server) promptDocsGuardRename(w http.ResponseWriter, r *http.Request, c docTreeCall, folder, name string) bool {
	if c.tenant == store.SystemTenant {
		return true
	}
	p, found, ok := promptDocsPlace(w, r, c, folder, false)
	if !ok || !found || p.Kind != "folder" || len(p.Folders) == 0 {
		return ok
	}
	path := append(append([]string{}, p.Folders[:len(p.Folders)-1]...), name)
	return s.promptDocsRefuse(w, r, c, promptDocsTouches(path))
}

// promptDocsReadOnly reports, for the head read, whether doc is a prompt
// doc that c may not write (the editor's read-only state). A failed lookup
// reads as read-only: the editor never offers a write the hub may refuse.
func (s *Server) promptDocsReadOnly(ctx context.Context, c docTreeCall, doc string) bool {
	if c.tenant == store.SystemTenant {
		return false
	}
	pl, on := c.st.(docPlacer)
	if !on {
		return true
	}
	p, err := pl.DocPlaceOf(ctx, c.tenant, doc, true)
	if err != nil {
		return !errors.Is(err, store.ErrNotFound)
	}
	return promptPlaceGuarded(p) && !s.promptDocsAdmin(ctx, c)
}
