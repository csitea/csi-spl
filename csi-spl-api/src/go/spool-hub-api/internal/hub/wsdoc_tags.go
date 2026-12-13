package hub

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Tags on Qto documents (spec 196 section 9, SPL-7830; rdb 0375): a
// document's tags are links of kind doc in the workspace's one tag table, so
// tag:<name> in the search finds it beside the topics, issues and calendar
// entries carrying the same tag.
//
//	GET    /v1/workspace/doctree/{doc}/tags          {"doc", "tags"}: docs.read
//	POST   /v1/workspace/doctree/{doc}/tags          {"tag"}: docs.write
//	DELETE /v1/workspace/doctree/{doc}/tags/{slug}   docs.write
//
// The door is the doc tree's (docTreeCaller): a member holding the grant or
// an agent token, the caller's human on the context, so a document locked
// to another person answers 404 as on every doc route (rdb 0256). A repo doc
// (fs=repo) is every workspace's and carries no workspace tag: 403
// repo_docs_untaggable. The CORS preflight is the doc tree's (POST, DELETE).

func (s *Server) routeDocTags(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/workspace/doctree/{doc}/tags", s.handleDocTags)
	mux.HandleFunc("POST /v1/workspace/doctree/{doc}/tags", s.handleDocTagAdd)
	mux.HandleFunc("DELETE /v1/workspace/doctree/{doc}/tags/{slug}", s.handleDocTagRemove)
}

// docTagCaller is docTreeCaller for a tag route: the doc id checked, a repo
// doc refused. false has answered.
func (s *Server) docTagCaller(w http.ResponseWriter, r *http.Request, perm string) (docTreeCall, string, bool) {
	c, ok := s.docTreeCaller(w, r, perm)
	if !ok {
		return c, "", false
	}
	doc := r.PathValue("doc")
	switch {
	case c.tenant == store.SystemTenant:
		writeErr(w, http.StatusForbidden, "repo_docs_untaggable", "a repo doc is every workspace's: it carries no workspace tag")
	case !docTreeUUIDRe.MatchString(doc):
		writeErr(w, http.StatusNotFound, "not_found", "no such document or item")
	default:
		return c, strings.ToLower(doc), true
	}
	return c, "", false
}

func (s *Server) handleDocTags(w http.ResponseWriter, r *http.Request) {
	c, doc, ok := s.docTagCaller(w, r, rbac.DocsRead)
	if !ok {
		return
	}
	if _, err := c.st.DocHeadOf(r.Context(), c.tenant, doc); err != nil {
		docTreeFail(w, err)
		return
	}
	ot, ok := s.o.Store.(store.ObjectTagStore)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "tags unavailable")
		return
	}
	links, err := ot.ObjectTagLinks(r.Context(), c.tenant, store.TagKindDoc, []string{doc})
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "tags unavailable", err)
		return
	}
	tags := []string{}
	for _, l := range links[doc] {
		tags = append(tags, l.Slug)
	}
	writeJSON(w, http.StatusOK, map[string]any{"doc": doc, "tags": tags})
}

func (s *Server) handleDocTagAdd(w http.ResponseWriter, r *http.Request) {
	c, doc, ok := s.docTagCaller(w, r, rbac.DocsWrite)
	if !ok {
		return
	}
	var in struct {
		Tag *string `json:"tag"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<10)).Decode(&in); err != nil || in.Tag == nil {
		writeErr(w, http.StatusBadRequest, "bad_json", "body must be {\"tag\": \"<tag>\"}")
		return
	}
	s.docTagWrite(w, r, c, store.ObjectTagWrite{Kind: store.TagKindDoc, ID: doc, Raw: *in.Tag}, "added")
}

func (s *Server) handleDocTagRemove(w http.ResponseWriter, r *http.Request) {
	c, doc, ok := s.docTagCaller(w, r, rbac.DocsWrite)
	if !ok {
		return
	}
	s.docTagWrite(w, r, c, store.ObjectTagWrite{Kind: store.TagKindDoc, ID: doc, Raw: r.PathValue("slug")}, "removed")
}

// docTagWrite runs one add (key "added") or remove ("removed") and answers
// it: {"doc", "tags", key: slug, "set_by", "set_at"}.
func (s *Server) docTagWrite(w http.ResponseWriter, r *http.Request, c docTreeCall, tw store.ObjectTagWrite, key string) {
	ot, ok := s.o.Store.(store.ObjectTagStore)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "tags not stored")
		return
	}
	tw.Tenant, tw.By, tw.At = c.tenant, c.who, s.o.Now().UTC()
	write := ot.AddObjectTag
	if key == "removed" {
		write = ot.RemoveObjectTag
	}
	ch, err := write(r.Context(), tw)
	switch {
	case errors.Is(err, store.ErrBadTopicTag):
		writeErr(w, http.StatusBadRequest, "bad_tag", "a tag is 1..40 letters, digits, '-', '_' or '.'")
		return
	case errors.Is(err, store.ErrTooManyTopicTags):
		writeErr(w, http.StatusBadRequest, "too_many_tags", "a document has at most 10 tags")
		return
	case errors.Is(err, store.ErrNotFound), errors.Is(err, store.ErrBadTopicTask):
		writeErr(w, http.StatusNotFound, "not_found", "no such document or item")
		return
	case err != nil:
		writeErrCause(w, http.StatusInternalServerError, "internal", "tags not stored", err)
		return
	}
	tags := ch.Tags
	if tags == nil {
		tags = []string{}
	}
	s.o.Log.Info().Str("tenant", c.tenant).Str("doc", tw.ID).Str("by", c.who).Str(key, ch.Slug).Bool("changed", ch.Changed).Msg("doc tags")
	writeJSON(w, http.StatusOK, map[string]any{"doc": tw.ID, "tags": tags, key: ch.Slug, "set_by": c.who, "set_at": rfc(tw.At)})
}
