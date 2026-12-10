package hub

import (
	"net/http"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Status check prompt resolution (SPL-7642; follows SPL-7082):
//
//	GET /v1/workspace/doctree/status-prompt
//
// Read-only. Resolves the prompt for the "Check report status" AI action:
//  1. Reader's own workspace (tenant RLS + human_lock): 1 doc titled
//     store.StatusPromptDocTitle -> source "workspace" (422 prompt_empty if
//     blank; 409 prompt_ambiguous if >=2 docs with that title).
//  2. Instance admin (operator) workspace fallback (only when reader's
//     workspace has 0 copies and is not the demo workspace): read server-side
//     under operator scope, restricted_to_human IS NULL only -> source
//     "operator" (409 prompt_ambiguous if >=2 copies).
//  3. Built-in default text when neither workspace has a usable copy ->
//     source "built-in" (doc "", rev 0).
const (
	statusPromptSourceWorkspace = "workspace"
	statusPromptSourceOperator  = "operator"
	statusPromptSourceBuiltIn   = "built-in"
)

// StatusPromptDefaultText is returned when neither the reader's workspace nor
// the instance admin workspace holds a status check prompt Qto document.
const StatusPromptDefaultText = "Report the current status of this topic:\n" +
	"1. What is done (with verified commits, links, or artifacts).\n" +
	"2. What is in progress right now and who owns it.\n" +
	"3. Any blockers, open questions, or decisions needed.\n" +
	"4. The concrete next step."

type statusPromptResp struct {
	Source string `json:"source"`
	Doc    string `json:"doc"`
	Title  string `json:"title"`
	Rev    int64  `json:"rev"`
	Text   string `json:"text"`
}

func (s *Server) handleDocTreeStatusPrompt(w http.ResponseWriter, r *http.Request) {
	s.allowOrigin(w, r)
	w.Header().Set("Cache-Control", "no-store")
	tenant, who, agent, ok := s.docTreeWho(w, r, rbac.DocsRead)
	if !ok {
		return
	}
	s.docTreeHuman(r, tenant, who, agent)
	st, ok := s.o.Store.(store.StatusPromptStore)
	if !ok {
		writeStatusPromptBuiltIn(w)
		return
	}
	if handled := s.serveOwnStatusPrompt(w, r, st, tenant); handled {
		return
	}
	if handled := s.serveOperatorStatusPrompt(w, r, st, tenant); handled {
		return
	}
	writeStatusPromptBuiltIn(w)
}

func writeStatusPromptBuiltIn(w http.ResponseWriter) {
	writeJSON(w, http.StatusOK, statusPromptResp{
		Source: statusPromptSourceBuiltIn,
		Doc:    "",
		Title:  store.StatusPromptDocTitle,
		Rev:    0,
		Text:   StatusPromptDefaultText,
	})
}

func (s *Server) serveOwnStatusPrompt(w http.ResponseWriter, r *http.Request, st store.StatusPromptStore, tenant string) bool {
	head, items, n, err := st.DocPromptByTitle(r.Context(), tenant, store.StatusPromptDocTitle)
	if err != nil {
		docTreeFail(w, err)
		return true
	}
	if n == 0 {
		return false
	}
	if n > 1 {
		writeErr(w, http.StatusConflict, "prompt_ambiguous", "more than one status check prompt document exists in this workspace")
		return true
	}
	text := renderPromptDocMarkdown(items)
	if text == "" {
		writeErr(w, http.StatusUnprocessableEntity, "prompt_empty", "the workspace status check prompt document has no text")
		return true
	}
	writeJSON(w, http.StatusOK, statusPromptResp{
		Source: statusPromptSourceWorkspace,
		Doc:    head.ID,
		Title:  head.Title,
		Rev:    head.Rev,
		Text:   text,
	})
	return true
}

func (s *Server) serveOperatorStatusPrompt(w http.ResponseWriter, r *http.Request, st store.StatusPromptStore, tenant string) bool {
	if s.o.DemoWorkspace != "" && tenant == s.o.DemoWorkspace {
		return false
	}
	op, err := s.operatorTenant(r.Context())
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Msg("status prompt: operator tenant lookup failed, using built-in")
		return false
	}
	if op == "" || op == tenant {
		return false
	}
	head, items, n, err := st.OperatorStatusPromptDoc(r.Context(), op)
	if err != nil {
		docTreeFail(w, err)
		return true
	}
	if n == 0 {
		return false
	}
	if n > 1 {
		writeErr(w, http.StatusConflict, "prompt_ambiguous", "more than one status check prompt document exists in the instance admin workspace")
		return true
	}
	text := renderPromptDocMarkdown(items)
	if text == "" {
		return false
	}
	writeJSON(w, http.StatusOK, statusPromptResp{
		Source: statusPromptSourceOperator,
		Doc:    head.ID,
		Title:  head.Title,
		Rev:    head.Rev,
		Text:   text,
	})
	return true
}

func promptDocHasContent(items []store.DocItem) bool {
	for i := range items {
		it := &items[i]
		if strings.TrimSpace(it.Title) != "" || strings.TrimSpace(it.Body) != "" || docTreeAttr(it, "src") != "" {
			return true
		}
	}
	return false
}

func promptBodyLines(body string, tightEnd bool) []string {
	if body == "" {
		return nil
	}
	lines := strings.Split(strings.TrimSuffix(body, "\n"), "\n")
	if strings.TrimSpace(body) == "" || tightEnd {
		return lines
	}
	return append(lines, "")
}

func promptHeading(level int, outline, title string, dot bool) string {
	hashes := strings.Repeat("#", level)
	if outline == "" {
		return hashes + " " + title
	}
	if dot {
		outline += "."
	}
	return hashes + " " + outline + " " + title
}

// renderPromptDocMarkdown mirrors WUI branchToMarkdown (-doctree-export.ts)
// and CLI docTreeMarkdown (cmd/spool/doctree_export.go) for a prompt doc.
func renderPromptDocMarkdown(items []store.DocItem) string {
	if !promptDocHasContent(items) {
		return ""
	}
	var root *store.DocItem
	under := items
	if len(items) > 0 && items[0].ParentID == "" && items[0].Depth == 0 {
		root = &items[0]
		under = items[1:]
	}
	var out []string
	if root != nil {
		if pre := strings.TrimSpace(root.Body); pre != "" {
			out = append(out, pre, "")
		}
	}
	if len(under) == 0 {
		return strings.TrimSpace(strings.Join(out, "\n"))
	}
	base := under[0].Depth
	for _, it := range under[1:] {
		base = min(base, it.Depth)
	}
	for i := range under {
		out = appendPromptItem(out, &under[i], base)
	}
	return strings.TrimSpace(strings.Join(out, "\n"))
}

func appendPromptItem(out []string, it *store.DocItem, base int) []string {
	attrs := docTreeAttrs(it)
	level := min(6, it.Depth-base+1)
	out = append(out, promptHeading(level, it.Outline, it.Title, attrs["outline_dot"] == true))
	if attrs["tight"] != true {
		out = append(out, "")
	}
	out = append(out, promptBodyLines(it.Body, attrs["tight_end"] == true)...)
	if src := docTreeAttrOf(attrs, "src"); src != "" {
		lang := strings.TrimSpace(docTreeAttrOf(attrs, "lang"))
		out = append(out, "```"+lang, src, "```", "")
	}
	return out
}
