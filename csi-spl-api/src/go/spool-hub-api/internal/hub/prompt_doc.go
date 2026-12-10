package hub

import (
	"context"
	"errors"
	"net/http"
	"strconv"

	"github.com/csitea/csi-spl/spool-hub-api/internal/promptdoc"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// A Qto document read as a prompt (spec 204 section 2.4, row QL-2, SPL-7651):
// one reader, readPromptDoc, for every consumer (the WUI preview, the loop
// fire, the scheduled task run, the multicast send), and its HTTP door:
//
//	GET /v1/workspace/doctree/{doc}/prompt[?max_chars=<n>]
//
// {doc} is a doc uuid or any Qto link form promptdoc.ParseLink accepts (URL
// encoded). The answer is the single code block of the document's single
// non-root Prompt section (OQ1=A) with its provenance: the doc rev, the
// Prompt item and its rev, and content_sha (W4: a text edit bumps the item
// rev, never the doc rev, so the doc rev alone does not name the text).
//
// Who: as every doctree read (docTreeWho, docs.read): a member holding
// docs.read, a demo visitor in the demo workspace, or an agent token. The
// tenant is the caller's verified one; the doc's host in a link is never
// read (N2), so a doc of another workspace is 404 prompt_doc_not_found, the
// same answer as a uuid that never existed (no existence oracle).

// The answer tokens of spec 204 section 2.5 that the hub adds to promptdoc's.
const (
	codePromptDocNotFound       = "prompt_doc_not_found"
	codePromptDocRestricted     = "prompt_doc_restricted"
	codePromptDocTooLarge       = "prompt_doc_too_large"
	codePromptDocWritersTooWide = "prompt_doc_writers_too_wide"
)

// The preview's char cap: the loop field's (8,000) unless max_chars names
// the field's own; at most 20,000 (spec 200's raise). The byte cap is always
// promptdoc.PromptDocMaxBytes (N5).
const (
	promptDocCharsDefault = 8000
	promptDocCharsMax     = 20000
)

// PromptDocResult is one resolved prompt document (spec 204 section 2.4).
type PromptDocResult struct {
	DocID      string `json:"doc"`
	Title      string `json:"title"`
	Rev        int64  `json:"rev"`
	ItemID     string `json:"item_id"`
	ItemRev    int64  `json:"item_rev"`
	ContentSHA string `json:"content_sha"`
	Text       string `json:"text"`
	Chars      int    `json:"chars"`
	Bytes      int    `json:"bytes"`
}

// promptDocError is a refusal of readPromptDoc: its HTTP status and token.
type promptDocError struct {
	status int
	code   string
	msg    string
}

func (e *promptDocError) Error() string { return e.code + ": " + e.msg }

// errPromptDocCap: a caller passed no positive char or byte cap. promptdoc
// .Extract reads maxChars <= 0 as "no char cap" (QL-1 R7 note N3), so the
// reader refuses it rather than send an uncapped prompt.
var errPromptDocCap = &promptDocError{http.StatusInternalServerError, "prompt_doc_cap",
	"readPromptDoc needs a positive char cap and byte cap"}

// errPromptDocHumanCtx: ctx carries a reader's human (store.WithHuman). The
// reader runs without one, so rdb 0256's human_lock keeps a document locked
// to one person out of every prompt an agent receives.
var errPromptDocHumanCtx = &promptDocError{http.StatusInternalServerError, "prompt_doc_human_ctx",
	"readPromptDoc runs without a human on its context"}

func promptDocNotFound() error {
	return &promptDocError{http.StatusNotFound, codePromptDocNotFound, "Document not found in this workspace"}
}

func promptDocTooLarge() error {
	return &promptDocError{http.StatusRequestEntityTooLarge, codePromptDocTooLarge,
		"the document has more than 20000 items"}
}

// readPromptDoc resolves docID (a uuid or a Qto link) in tenant to its
// prompt, capped at maxChars characters and maxBytes UTF-8 bytes (both > 0;
// maxBytes above promptdoc.PromptDocMaxBytes is that). authorID is the
// setting's setter or owner (the caller, on the preview). Errors are
// *promptDocError, else the store's.
//
// It never marks ctx with a human (W2/W3), and refuses a ctx that carries
// one: a document locked to one person is not found here, for its own human
// too; only the HTTP preview tells that human why (handleDocTreePrompt).
//
// W5, the spec 137 NS-2 hook: once namespace readers and workspace_doc_acl
// have a Go caller, they are checked HERE against authorID (never an agent
// session), at save time and at use time alike; today DocHeadOf passes no
// namespace and every docs.read holder reads every unlocked doc.
func (s *Server) readPromptDoc(ctx context.Context, tenant, authorID, docID string, maxChars, maxBytes int) (PromptDocResult, error) {
	if maxChars <= 0 || maxBytes <= 0 {
		return PromptDocResult{}, errPromptDocCap
	}
	if store.HumanOf(ctx) != "" {
		return PromptDocResult{}, errPromptDocHumanCtx
	}
	_ = authorID // W5: the NS-2 / workspace_doc_acl check goes here
	id, err := promptdoc.ParseLink(docID)
	if err != nil {
		return PromptDocResult{}, promptDocExtractErr(err)
	}
	st, on := s.o.Store.(docTreeStore)
	if !on {
		return PromptDocResult{}, &promptDocError{http.StatusNotFound, "workspace_doc_tree_off",
			"this hub's store has no workspace documents"}
	}
	h, items, err := promptDocItems(ctx, st, tenant, id)
	if err != nil {
		return PromptDocResult{}, err
	}
	ex, err := promptdoc.Extract(items, maxChars, maxBytes)
	if err != nil {
		return PromptDocResult{}, promptDocExtractErr(err)
	}
	return PromptDocResult{DocID: h.ID, Title: h.Title, Rev: h.Rev, ItemID: ex.ItemID, ItemRev: ex.ItemRev,
		ContentSHA: ex.ContentSHA, Text: ex.Text, Chars: ex.Chars, Bytes: ex.Bytes}, nil
}

// promptDocItems reads doc's head, then its items without the hidden root,
// under the whole-document size gate (DocTreeMaxItems, 413). The explicit
// tenant of DocHeadOf (d.tenant_id = $4) is what keeps a doc another
// workspace shared with tenant out (spec 204 section 2.6.1, layer 2).
func promptDocItems(ctx context.Context, st docTreeStore, tenant, doc string) (store.DocHead, []promptdoc.Item, error) {
	h, err := st.DocHeadOf(ctx, tenant, doc)
	if err != nil {
		return h, nil, promptDocStoreErr(err)
	}
	if h.Items-1 > DocTreeMaxItems {
		return h, nil, promptDocTooLarge()
	}
	rows, err := st.DocSubtree(ctx, tenant, doc, "")
	if err != nil {
		return h, nil, promptDocStoreErr(err)
	}
	if len(rows) > DocTreeMaxItems+1 {
		return h, nil, promptDocTooLarge()
	}
	items := make([]promptdoc.Item, 0, len(rows))
	for _, it := range rows {
		items = append(items, promptdoc.Item{ID: it.ID, ParentID: it.ParentID, Title: it.Title,
			Body: it.Body, Attrs: it.Attrs, Rev: it.Rev})
	}
	return h, items, nil
}

func promptDocStoreErr(err error) error {
	if errors.Is(err, store.ErrNotFound) {
		return promptDocNotFound()
	}
	return err
}

// promptDocExtractErr maps a promptdoc refusal to its answer: 400 for a bad
// link, 422 for the document's shape or size (spec 204 section 2.5).
func promptDocExtractErr(err error) error {
	var pe *promptdoc.Error
	if !errors.As(err, &pe) {
		return err
	}
	status := http.StatusUnprocessableEntity
	if pe.Code == promptdoc.CodeInvalidLink {
		status = http.StatusBadRequest
	}
	return &promptDocError{status, pe.Code, pe.Message}
}

// promptDocWritersCheck is the W1/W7 write-authority hook (OQ4=A) that the
// setting saves (QL-4a, QL-5a) call before they store a link, and the fire
// or run calls again at use time. editorsNarrower: the setting's editor gate
// is narrower than workspace docs.write (an admin_only or starter topic
// loop, every workspace scheduled task, every instance task). Wave 1 has no
// per-doc write ACL in Go (spec 137 NS-2), so such a setting refuses every
// link: anyone holding docs.write could rewrite the prompt its editors own.
func promptDocWritersCheck(editorsNarrower bool) error {
	if editorsNarrower {
		return &promptDocError{http.StatusForbidden, codePromptDocWritersTooWide,
			"the document's writers are wider than this setting's editors; " +
				"Qto document links unlock here when per-document write access (spec 137 NS-2) lands"}
	}
	return nil
}

// handleDocTreePrompt is GET /v1/workspace/doctree/{doc}/prompt, the
// preview. readPromptDoc runs on the request's context as it came in, before
// docTreeCaller marks it with the caller's human, so the preview reads what
// an agent would. A 404 to a signed-in member (not an agent, not an act-as
// clone) is then checked once with their human: a document locked to them
// answers 403 prompt_doc_restricted, to them alone.
func (s *Server) handleDocTreePrompt(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	base := r.Context()
	c, ok := s.docTreeCaller(w, r, rbac.DocsRead)
	if !ok {
		return
	}
	if c.tenant == store.SystemTenant {
		writeErr(w, http.StatusBadRequest, promptdoc.CodeInvalidLink,
			"a repo doc is not a prompt document: link a document of this workspace")
		return
	}
	maxChars, ok := promptDocMaxChars(w, r)
	if !ok {
		return
	}
	doc := r.PathValue("doc")
	res, err := s.readPromptDoc(base, c.tenant, c.who, doc, maxChars, promptdoc.PromptDocMaxBytes)
	if err != nil {
		s.promptDocFail(w, r, c, doc, err)
		return
	}
	writeJSON(w, http.StatusOK, res)
}

// promptDocFail answers err; a 404 to the human a document is locked to is
// a 403 prompt_doc_restricted (r's context carries that human).
func (s *Server) promptDocFail(w http.ResponseWriter, r *http.Request, c docTreeCall, doc string, err error) {
	var pe *promptDocError
	if !errors.As(err, &pe) {
		writeErrCause(w, http.StatusInternalServerError, "internal", "workspace document store failed", err)
		return
	}
	if pe.code == codePromptDocNotFound && c.human != "" {
		id, _ := promptdoc.ParseLink(doc) // valid: a not-found came after the parse
		if h, herr := c.st.DocHeadOf(r.Context(), c.tenant, id); herr == nil && h.Restricted != "" {
			writeErr(w, http.StatusForbidden, codePromptDocRestricted,
				"This document is locked to one person. Unlock it before using it as a prompt.")
			return
		}
	}
	writeErr(w, pe.status, pe.code, pe.msg)
}

// promptDocMaxChars is ?max_chars (1..20000), default 8000.
func promptDocMaxChars(w http.ResponseWriter, r *http.Request) (int, bool) {
	v := r.URL.Query().Get("max_chars")
	if v == "" {
		return promptDocCharsDefault, true
	}
	n, err := strconv.Atoi(v)
	if err != nil || n < 1 || n > promptDocCharsMax {
		writeErr(w, http.StatusBadRequest, "bad_query", "max_chars is 1..20000 (default 8000)")
		return 0, false
	}
	return n, true
}
