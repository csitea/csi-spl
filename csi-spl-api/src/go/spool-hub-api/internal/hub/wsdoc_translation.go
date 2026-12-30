package hub

import (
	"cmp"
	"context"
	"errors"
	"net/http"

	"github.com/csitea/csi-spl/spool-hub-api/internal/i18n"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Qto documents in several languages (spec 202 section 4.2, row L2, SPL-7156)
// over the store of row L1 (workspace_doc_translation.go):
//
//	GET    /v1/workspace/doctree/{doc}/translations         the ones the caller may see
//	POST   /v1/workspace/doctree/{doc}/translations         {lang, made_by}: a draft, the source's structure with empty text
//	PATCH  /v1/workspace/doctree/{doc}/translations/{lang}  one of {state}, {check_run, check_rev, check_item_rev}, {confirm}
//	DELETE /v1/workspace/doctree/{doc}/translations/{lang}
//
// (POST names the language in its body: .../{doc}/translations/{lang} and
// .../nodes/{node}/move overlap, which ServeMux refuses.)
//
// {doc} is the source id; a translation's id stands for its source here. On
// every other route a translation's id is a document of its own.
//
// Reading rights are the source's (section 3.1 rule 3): a translation is
// 404 where its source is locked to another human, denied by the doc ACL or
// outside a namespace's readers. docTreeCaller asks for every route with a
// {doc} (docTranslationGate), so none can serve a translation unchecked. A
// draft, or a language turned off, is 404 for a caller who may not edit the
// source. Only the translations are checked against the ACL and the readers:
// no route checks them for the source itself yet (spec 137 NS-2).
//
// ?locale= reads the translation in that language when it is turned on and
// the caller may see it, else the source with fallback true. The text is
// chosen by the URL only: no Accept-Language, no X-Locale.

// docTranslationStore is the store side, apart from docTreeStore so a store
// without it serves the documents as they are.
type docTranslationStore interface {
	DocTranslationCreate(ctx context.Context, tenant string, n store.DocTranslationNew) (store.DocTranslation, error)
	DocTranslationByDoc(ctx context.Context, tenant, doc string) (store.DocTranslation, error)
	DocTranslationSetState(ctx context.Context, tenant, source, lang, state string) (store.DocTranslation, error)
	DocTranslationRecordCheck(ctx context.Context, tenant, source, lang, run string, rev, itemRev int64) (store.DocTranslation, error)
	DocTranslationConfirm(ctx context.Context, tenant, source, lang string, on bool) (store.DocTranslation, error)
	DocTranslationDelete(ctx context.Context, tenant, source, lang string) error
	DocLangsOf(ctx context.Context, tenant, source, def string, subjects []string) (store.DocLangs, error)
	DocTranslationsIn(ctx context.Context, tenant, lang string, sources, subjects []string) (map[string]store.DocTranslationRow, error)
}

var _ docTranslationStore = (*store.Postgres)(nil)

func (s *Server) routeDocTranslations(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/workspace/doctree/{doc}/translations", s.handleDocTranslations)
	mux.HandleFunc("POST /v1/workspace/doctree/{doc}/translations", s.handleDocTranslationCreate)
	mux.HandleFunc("PATCH /v1/workspace/doctree/{doc}/translations/{lang}", s.handleDocTranslationPatch)
	mux.HandleFunc("DELETE /v1/workspace/doctree/{doc}/translations/{lang}", s.handleDocTranslationDelete)
}

// docTranslationOut is one translation on the wire. Machine: a machine wrote
// it and no person confirmed it yet, the mark a reader sees (section 6.2).
type docTranslationOut struct {
	Lang      string `json:"lang"`
	DocID     string `json:"doc_id"`
	State     string `json:"state"`
	MadeBy    string `json:"made_by"`
	Confirmed bool   `json:"confirmed"`
	Machine   bool   `json:"machine"`
	Stale     bool   `json:"stale"`
	On        bool   `json:"on"`
}

func docTranslationOutOf(t store.DocTranslationRow) docTranslationOut {
	confirmed := t.ConfirmedBy != ""
	return docTranslationOut{Lang: t.Lang, DocID: t.DocID, State: t.State, MadeBy: t.MadeBy, Confirmed: confirmed,
		Machine: t.MadeBy != "human" && !confirmed, Stale: t.Stale, On: t.On}
}

// docHeadLang is the language side of a document's head.
type docHeadLang struct {
	DocID        string              `json:"doc_id"` // the document served
	SourceDocID  string              `json:"source_doc_id"`
	Lang         string              `json:"lang"`
	Fallback     bool                `json:"fallback"` // ?locale= asked for a language the caller gets no text in
	Stale        bool                `json:"stale"`
	Machine      bool                `json:"machine"`
	Translations []docTranslationOut `json:"translations"`
}

type docTreeHeadFull struct {
	docTreeHead
	docHeadLang
}

// docSubjects is who c is to the doc ACL and the namespace readers, from
// its own workspace also on the repo docs (spec 137 namespaces.md, R7 N3).
func (s *Server) docSubjects(ctx context.Context, c docTreeCall) []string {
	if c.agent {
		return []string{"workspace:*", "agent:" + c.who}
	}
	out := []string{"workspace:*", "user:" + c.who}
	if a, err := s.access(ctx, c.who, c.home); err == nil {
		for _, role := range a.Roles {
			out = append(out, "role:"+role)
		}
	}
	return out
}

// docDefaultLocale is the hub's default locale (SPOOL_HUB_DEFAULT_LOCALE).
func (s *Server) docDefaultLocale() string {
	if s.o.Auth != nil {
		return cmp.Or(i18n.Normalize(s.o.Auth.DefaultLocale()), i18n.DefaultLocale)
	}
	return i18n.DefaultLocale
}

// docLangs is the language side of source; Readable false = the caller is
// denied the source.
func (s *Server) docLangs(ctx context.Context, c docTreeCall, source string) (store.DocLangs, error) {
	st, on := c.st.(docTranslationStore)
	if !on {
		return store.DocLangs{Source: source, Lang: s.docDefaultLocale(), Readable: true}, nil
	}
	return st.DocLangsOf(ctx, c.tenant, source, s.docDefaultLocale(), s.docSubjects(ctx, c))
}

// docReadableLangs is docLangs with a denied source as gone.
func (s *Server) docReadableLangs(ctx context.Context, c docTreeCall, source string) (store.DocLangs, error) {
	l, err := s.docLangs(ctx, c, source)
	if err == nil && !l.Readable {
		err = store.ErrDocNotFound
	}
	return l, err
}

// docEditor reports whether c may edit source: its drafts show to nobody else.
func (s *Server) docEditor(ctx context.Context, c docTreeCall, source string) bool {
	switch {
	case c.tenant == store.SystemTenant:
		return s.repoDocsWriter(ctx, c.home, c.who, c.agent)
	case c.agent && !agentDocs(rbac.DocsWrite), !c.agent && !s.allowed(ctx, c.who, c.tenant, rbac.DocsWrite):
		return false
	}
	return !s.promptDocsReadOnly(ctx, c, source)
}

// docTranslationGate lets a request on doc go on: at once when doc is no
// translation; else it sets c.src to its source and answers 404 where the
// source is not the caller's to read, and on a read (perm docs.read) where
// the translation is not.
func (s *Server) docTranslationGate(w http.ResponseWriter, r *http.Request, c *docTreeCall, perm, doc string) bool {
	st, on := c.st.(docTranslationStore)
	if !on || doc == "" {
		return true
	}
	t, err := st.DocTranslationByDoc(r.Context(), c.tenant, doc)
	if errors.Is(err, store.ErrNotFound) {
		return true
	}
	var l store.DocLangs
	if err == nil {
		l, err = s.docReadableLangs(r.Context(), *c, t.SourceDocID)
	}
	if err == nil && perm == rbac.DocsRead && !docServed(l, t.Lang) && !s.docEditor(r.Context(), *c, t.SourceDocID) {
		err = store.ErrDocNotFound
	}
	if err != nil {
		docTreeFail(w, err)
		return false
	}
	c.src = t.SourceDocID
	return true
}

// docServed: every reader of the source sees the lang translation.
func docServed(l store.DocLangs, lang string) bool {
	for _, t := range l.Rows {
		if t.Lang == lang {
			return t.On && t.State == "published"
		}
	}
	return false
}

// docTreeReader is docTreeCaller for a read of one document in ?locale=.
func (s *Server) docTreeReader(w http.ResponseWriter, r *http.Request) (docTreeCall, bool) {
	c, ok := s.docTreeCaller(w, r, rbac.DocsRead)
	return c, ok && s.docTreeLocale(w, r, &c)
}

// docLocaleQuery is ?locale= normalised ("" = none asked), or writes the 400.
func docLocaleQuery(w http.ResponseWriter, r *http.Request) (string, bool) {
	raw := r.URL.Query().Get("locale")
	lang := i18n.Normalize(raw)
	if raw != "" && lang == "" {
		writeErr(w, http.StatusBadRequest, "bad_locale", "locale is one of the hub's language codes")
		return "", false
	}
	return lang, true
}

// docTreeLocale points the route's {doc} at the document ?locale= serves:
// the translation in that language, else the source.
func (s *Server) docTreeLocale(w http.ResponseWriter, r *http.Request, c *docTreeCall) bool {
	lang, ok := docLocaleQuery(w, r)
	if !ok || lang == "" {
		return ok
	}
	src := cmp.Or(c.src, r.PathValue("doc"))
	l, err := s.docReadableLangs(r.Context(), *c, src)
	if err != nil {
		docTreeFail(w, err)
		return false
	}
	c.src = ""
	r.SetPathValue("doc", src)
	for _, t := range l.Rows {
		if t.Lang != lang || lang == l.Lang || !t.On {
			continue
		}
		if t.State == "published" || s.docEditor(r.Context(), *c, src) {
			c.src = src
			r.SetPathValue("doc", t.DocID)
		}
	}
	return true
}

// docHeadLangOf is the language side of the head of the served document. A
// source the caller is denied lists no translation.
func (s *Server) docHeadLangOf(r *http.Request, c docTreeCall, served string) (docHeadLang, error) {
	src := cmp.Or(c.src, served)
	l, err := s.docLangs(r.Context(), c, src)
	if err != nil {
		return docHeadLang{}, err
	}
	out := docHeadLang{DocID: served, SourceDocID: src, Lang: l.Lang, Translations: s.docTranslationsSeen(r.Context(), c, l)}
	for _, t := range l.Rows {
		if t.DocID == served {
			o := docTranslationOutOf(t)
			out.Lang, out.Stale, out.Machine = o.Lang, o.Stale, o.Machine
		}
	}
	asked := i18n.Normalize(r.URL.Query().Get("locale"))
	out.Fallback = asked != "" && asked != out.Lang
	return out, nil
}

// docTranslationsSeen lists the translations c may see: all of them for an
// editor of the source, the published ones in a turned-on language otherwise.
func (s *Server) docTranslationsSeen(ctx context.Context, c docTreeCall, l store.DocLangs) []docTranslationOut {
	out := []docTranslationOut{}
	if !l.Readable || len(l.Rows) == 0 {
		return out
	}
	editor := s.docEditor(ctx, c, l.Source)
	for _, t := range l.Rows {
		if editor || (t.On && t.State == "published") {
			out = append(out, docTranslationOutOf(t))
		}
	}
	return out
}

// docTranslationTitles is the title a list shows for each of sources read in
// ?locale=, where the caller sees a translation with one; nil when none is
// asked. A draft's title shows to an editor of its source. False = answered.
func (s *Server) docTranslationTitles(w http.ResponseWriter, r *http.Request, c docTreeCall, sources []string) (map[string]string, bool) {
	lang, ok := docLocaleQuery(w, r)
	st, on := c.st.(docTranslationStore)
	if !ok || !on || lang == "" || len(sources) == 0 {
		return nil, ok
	}
	rows, err := st.DocTranslationsIn(r.Context(), c.tenant, lang, sources, s.docSubjects(r.Context(), c))
	if err != nil {
		docTreeFail(w, err)
		return nil, false
	}
	out := make(map[string]string, len(rows))
	for src, t := range rows {
		if t.On && (t.State == "published" || s.docEditor(r.Context(), c, src)) {
			out[src] = t.Title
		}
	}
	return out, true
}

// docTranslationCall resolves a route of this file: the caller, the store,
// the source ({doc}, or the source of a translation's id) and {lang} ("" on
// a route without one). The source must be the caller's to read.
func (s *Server) docTranslationCall(w http.ResponseWriter, r *http.Request, perm string) (docTreeCall, docTranslationStore, store.DocLangs, string, bool) {
	c, ok := s.docTreeCaller(w, r, perm)
	if !ok {
		return c, nil, store.DocLangs{}, "", false
	}
	st, on := c.st.(docTranslationStore)
	if !on {
		writeErr(w, http.StatusNotFound, "workspace_doc_tree_off", "this hub's store has no document translations")
		return c, nil, store.DocLangs{}, "", false
	}
	l, err := s.docReadableLangs(r.Context(), c, cmp.Or(c.src, r.PathValue("doc")))
	if err != nil {
		docTreeFail(w, err)
		return c, nil, l, "", false
	}
	lang := i18n.Normalize(r.PathValue("lang"))
	if lang == "" && r.PathValue("lang") != "" {
		docTranslationFail(w, store.ErrDocTranslationLocale)
		return c, nil, l, "", false
	}
	return c, st, l, lang, true
}

// docTranslationFail answers the translation errors of section 4.2, else
// docTreeFail's.
func docTranslationFail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, store.ErrDocTranslationLocale):
		writeErr(w, http.StatusBadRequest, "bad_locale", "the language is one of the hub's codes, and not the source document's own")
	case errors.Is(err, store.ErrDocLocaleNotOn):
		writeErr(w, http.StatusBadRequest, "locale_not_on", "this workspace has not turned that document language on (Tenant settings)")
	case errors.Is(err, store.ErrDocTranslationExists):
		writeErr(w, http.StatusConflict, "translation_exists", "the document already has a translation in that language")
	case errors.Is(err, store.ErrDocTranslationCheckStale):
		writeErr(w, http.StatusConflict, "check_stale", "publish needs a passed language check of the text as it is now")
	case errors.Is(err, store.ErrDocTranslationNeedsHuman):
		writeErr(w, http.StatusForbidden, "confirm_needs_human", "only a signed-in member confirms a translation, never an agent or an act-as clone")
	case errors.Is(err, store.ErrDocTranslationField):
		writeErr(w, http.StatusBadRequest, "bad_request", "made_by is gct, agent or human; state is draft or published; a check is a run id of at most 200 characters and two revs")
	default:
		docTreeFail(w, err)
	}
}

func (s *Server) handleDocTranslations(w http.ResponseWriter, r *http.Request) {
	c, _, l, _, ok := s.docTranslationCall(w, r, rbac.DocsRead)
	if !ok {
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"source_doc_id": l.Source, "lang": l.Lang,
		"translations": s.docTranslationsSeen(r.Context(), c, l)})
}

// handleDocTranslationCreate makes the draft. made_by defaults to the
// caller's kind; human, which carries no machine mark, is a person's only.
func (s *Server) handleDocTranslationCreate(w http.ResponseWriter, r *http.Request) {
	c, st, l, _, ok := s.docTranslationCall(w, r, rbac.DocsWrite)
	if !ok {
		return
	}
	var in struct {
		Lang   string `json:"lang"`
		MadeBy string `json:"made_by"`
	}
	if !readJSONStrict(w, r, &in, docTreeMaxBody, "invalid JSON body (only lang, made_by)") {
		return
	}
	kind := "agent"
	if c.human != "" {
		kind = "human"
	}
	in.MadeBy = cmp.Or(in.MadeBy, kind)
	if in.MadeBy == "human" && c.human == "" {
		docTranslationFail(w, store.ErrDocTranslationNeedsHuman)
		return
	}
	t, err := st.DocTranslationCreate(r.Context(), c.tenant, store.DocTranslationNew{Source: l.Source, Lang: i18n.Normalize(in.Lang),
		MadeBy: in.MadeBy, Actor: c.who, DefaultLang: s.docDefaultLocale()})
	if err != nil {
		docTranslationFail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, docTranslationOutOf(store.DocTranslationRow{DocTranslation: t, On: true}))
}

// handleDocTranslationPatch publishes or unpublishes, records a check, or
// confirms. confirm false clears the confirm: a machine pass changed the
// text (section 6.2).
func (s *Server) handleDocTranslationPatch(w http.ResponseWriter, r *http.Request) {
	c, st, l, lang, ok := s.docTranslationCall(w, r, rbac.DocsWrite)
	if !ok {
		return
	}
	var in struct {
		State        *string `json:"state"`
		CheckRun     *string `json:"check_run"`
		CheckRev     *int64  `json:"check_rev"`
		CheckItemRev *int64  `json:"check_item_rev"`
		Confirm      *bool   `json:"confirm"`
	}
	if !readJSONStrict(w, r, &in, docTreeMaxBody, "invalid JSON body (only state, or check_run, check_rev, check_item_rev, or confirm)") {
		return
	}
	check := in.CheckRun != nil && in.CheckRev != nil && in.CheckItemRev != nil
	noCheck := in.CheckRun == nil && in.CheckRev == nil && in.CheckItemRev == nil
	var err error
	switch {
	case in.State != nil && noCheck && in.Confirm == nil:
		_, err = st.DocTranslationSetState(r.Context(), c.tenant, l.Source, lang, *in.State)
	case check && in.State == nil && in.Confirm == nil:
		_, err = st.DocTranslationRecordCheck(r.Context(), c.tenant, l.Source, lang, *in.CheckRun, *in.CheckRev, *in.CheckItemRev)
	case in.Confirm != nil && in.State == nil && noCheck:
		_, err = st.DocTranslationConfirm(r.Context(), c.tenant, l.Source, lang, *in.Confirm)
	default:
		writeErr(w, http.StatusBadRequest, "bad_request", "one of state, the three check fields together, or confirm")
		return
	}
	if err == nil {
		l, err = s.docLangs(r.Context(), c, l.Source)
	}
	if err != nil {
		docTranslationFail(w, err)
		return
	}
	for _, t := range l.Rows {
		if t.Lang == lang {
			writeJSON(w, http.StatusOK, docTranslationOutOf(t))
			return
		}
	}
	docTranslationFail(w, store.ErrDocTranslationNotFound) // deleted meanwhile
}

func (s *Server) handleDocTranslationDelete(w http.ResponseWriter, r *http.Request) {
	c, st, l, lang, ok := s.docTranslationCall(w, r, rbac.DocsWrite)
	if !ok {
		return
	}
	if err := st.DocTranslationDelete(r.Context(), c.tenant, l.Source, lang); err != nil {
		docTranslationFail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"source_doc_id": l.Source, "lang": lang, "deleted": true})
}
