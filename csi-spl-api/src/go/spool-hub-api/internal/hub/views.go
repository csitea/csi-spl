package hub

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/search"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// The Views section's saved searches (spec 209 sections 4.1-4.7, build row
// A2, SPL-8761; contract csi-spl-doc/specs/209-wui-views-section/contracts/views-v1.md):
//
//	GET    /v1/views              the caller's views, by position; a person's
//	                              built-in view first (views_builtin.go)
//	POST   /v1/views              {name, q, sort?, types?} -> 201 {view}
//	PATCH  /v1/views/{view_id}    {name?, q?, sort?, types?} -> 200 {view}
//	PUT    /v1/views/order        {view_ids: [...]} -> 200 {views}
//	DELETE /v1/views/{view_id}    -> 204
//
// The caller is a member session (owner HUM-n) or an agent token of the
// workspace (owner box:<box>, Q5 = B): never a field of the request. A view
// of anyone else is 404. A person's write sends views_changed to that
// person's sockets on every hub process (4.7). A demo visitor reads an empty
// list and every write is the demo door's refusal.

// viewsBodyMax caps a views request body.
const viewsBodyMax = 16 << 10

func (s *Server) routeViews(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/views", s.handleViewsList)
	mux.HandleFunc("POST /v1/views", s.handleViewCreate)
	mux.HandleFunc("PUT /v1/views/order", s.handleViewsOrder)
	mux.HandleFunc("PATCH /v1/views/{id}", s.handleViewPatch)
	mux.HandleFunc("DELETE /v1/views/{id}", s.handleViewDelete)
	mux.HandleFunc("OPTIONS /v1/views", s.viewsPreflight)
	mux.HandleFunc("OPTIONS /v1/views/{id}", s.viewsPreflight)
}

func (s *Server) viewsPreflight(w http.ResponseWriter, r *http.Request) {
	if s.allowOrigin(w, r) {
		h := w.Header()
		h.Set("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE")
		h.Set("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Locale")
		h.Set("Access-Control-Max-Age", corsMaxAge)
	}
	w.WriteHeader(http.StatusNoContent)
}

// viewsReq is the resolved caller of one views route.
type viewsReq struct {
	tenant string
	owner  string // HUM-n, or box:<box> for an agent token
	demo   bool   // a demo visitor: reads nothing, writes nothing
	vs     store.SavedViewStore
}

// viewsCaller resolves who calls, or writes the refusal (false). write adds
// the demo door's refusal.
func (s *Server) viewsCaller(w http.ResponseWriter, r *http.Request, write bool) (viewsReq, bool) {
	s.allowOrigin(w, r)
	w.Header().Set("Cache-Control", "no-store")
	vs, ok := s.o.Store.(store.SavedViewStore)
	if !ok {
		writeErr(w, http.StatusNotImplemented, "not_implemented", "this hub's store keeps no views")
		return viewsReq{}, false
	}
	if _, box, _, ok := s.bearerAny(r); ok && box != WUIBox {
		t, box, ok := s.tokenTenant(w, r)
		return viewsReq{tenant: t.ID, owner: "box:" + box, vs: vs}, ok
	}
	t, hum, ok := s.humanTenant(w, r)
	if !ok {
		return viewsReq{}, false
	}
	if hum == "" {
		writeErr(w, http.StatusForbidden, "not_allowed", "views need a signed-in member session or an agent token")
		return viewsReq{}, false
	}
	if write && s.readOnlySeat(r.Context(), t.ID, hum) {
		writeReadOnlySeat(w)
		return viewsReq{}, false
	}
	q := viewsReq{tenant: t.ID, owner: hum, vs: vs, demo: s.isDemoVisitor(r.Context(), t.ID, hum)}
	if write && q.demo {
		writeErr(w, http.StatusForbidden, "demo_read_only", "a demo visit reads views but does not save them")
		return viewsReq{}, false
	}
	return q, true
}

// wireView is one view on the wire (contract views-v1 section 2).
func wireView(v store.SavedView) map[string]any {
	var types any
	if v.Types != "" {
		types = v.Types
	}
	return map[string]any{"view_id": v.ViewID, "name": v.Name, "q": v.Q, "sort": v.Sort, "types": types,
		"position": v.Position, "updated_at": v.UpdatedAt.UTC().Format(time.RFC3339Nano)}
}

// wireViews is the caller's whole list: a person's built-in view, then vs.
func (q viewsReq) wireViews(vs []store.SavedView) map[string]any {
	out := make([]map[string]any, 0, len(vs)+1)
	if q.hasBuiltin() {
		out = append(out, wireBuiltin())
	}
	for _, v := range vs {
		out = append(out, wireView(v))
	}
	return map[string]any{"views": out}
}

func (s *Server) handleViewsList(w http.ResponseWriter, r *http.Request) {
	q, ok := s.viewsCaller(w, r, false)
	if !ok {
		return
	}
	if q.demo {
		writeJSON(w, http.StatusOK, q.wireViews(nil))
		return
	}
	vs, err := q.vs.ListViews(r.Context(), q.tenant, q.owner)
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "views unavailable", err)
		return
	}
	writeJSON(w, http.StatusOK, q.wireViews(vs))
}

// viewIn is a POST or PATCH body; a nil field is not sent. Types keeps the
// raw JSON: null clears it, a string sets it.
type viewIn struct {
	Name  *string         `json:"name"`
	Q     *string         `json:"q"`
	Sort  *string         `json:"sort"`
	Types json.RawMessage `json:"types"`
}

// decodeViewBody reads r's JSON body into v, refusing an unknown field.
func decodeViewBody(w http.ResponseWriter, r *http.Request, v any, shape string) bool {
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, viewsBodyMax))
	dec.DisallowUnknownFields()
	if err := dec.Decode(v); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_json", "body must be "+shape)
		return false
	}
	return true
}

func (s *Server) handleViewCreate(w http.ResponseWriter, r *http.Request) {
	q, ok := s.viewsCaller(w, r, true)
	if !ok {
		return
	}
	var in viewIn
	if !decodeViewBody(w, r, &in, "{name, q, sort?, types?}") {
		return
	}
	v := store.SavedView{ViewID: uid.New(), Sort: "newest"}
	if in.Name == nil {
		in.Name = new(string) // a missing name is an empty one: bad_view_name
	}
	if in.Q == nil {
		in.Q = new(string)
	}
	if err := applyViewIn(&v, in, s.o.Now()); err != nil {
		writeViewErr(w, err)
		return
	}
	out, err := q.vs.CreateView(r.Context(), q.tenant, q.owner, v, s.o.Now())
	if err != nil {
		writeViewErr(w, err)
		return
	}
	s.viewsWritten(r.Context(), q)
	writeJSON(w, http.StatusCreated, map[string]any{"view": wireView(out)})
}

func (s *Server) handleViewPatch(w http.ResponseWriter, r *http.Request) {
	q, ok := s.viewsCaller(w, r, true)
	if !ok {
		return
	}
	id := r.PathValue("id")
	if refuseBuiltin(w, id) {
		return
	}
	if !msg.IsUUID(id) {
		writeErr(w, http.StatusNotFound, "not_found", "no such view")
		return
	}
	var in viewIn
	if !decodeViewBody(w, r, &in, "{name?, q?, sort?, types?}") {
		return
	}
	now := s.o.Now()
	out, err := q.vs.UpdateView(r.Context(), q.tenant, q.owner, id, now, func(v *store.SavedView) error {
		return applyViewIn(v, in, now)
	})
	if err != nil {
		writeViewErr(w, err)
		return
	}
	s.viewsWritten(r.Context(), q)
	writeJSON(w, http.StatusOK, map[string]any{"view": wireView(out)})
}

func (s *Server) handleViewsOrder(w http.ResponseWriter, r *http.Request) {
	q, ok := s.viewsCaller(w, r, true)
	if !ok {
		return
	}
	var in struct {
		ViewIDs []string `json:"view_ids"`
	}
	if !decodeViewBody(w, r, &in, `{"view_ids": [...]}`) {
		return
	}
	out, err := q.vs.ReorderViews(r.Context(), q.tenant, q.owner, in.ViewIDs, s.o.Now())
	if err != nil {
		writeViewErr(w, err)
		return
	}
	s.viewsWritten(r.Context(), q)
	writeJSON(w, http.StatusOK, q.wireViews(out))
}

func (s *Server) handleViewDelete(w http.ResponseWriter, r *http.Request) {
	q, ok := s.viewsCaller(w, r, true)
	if !ok {
		return
	}
	id := r.PathValue("id")
	if refuseBuiltin(w, id) {
		return
	}
	if !msg.IsUUID(id) {
		writeErr(w, http.StatusNotFound, "not_found", "no such view")
		return
	}
	if err := q.vs.DeleteView(r.Context(), q.tenant, q.owner, id); err != nil {
		writeViewErr(w, err)
		return
	}
	s.viewsWritten(r.Context(), q)
	w.WriteHeader(http.StatusNoContent)
}

// savedViewRefusal is a 400 of a view's fields (spec 209 4.6); query carries the
// search's own answer for a bad_query (detail, pos, token).
type savedViewRefusal struct {
	token, detail string
	query         *search.Error
}

func (e *savedViewRefusal) Error() string { return e.token + ": " + e.detail }

// applyViewIn sets the fields in sends on v and checks the result: the name
// (bad_view_name), the line (bad_query, the grammar the hub runs), the sort
// (bad_sort) and the kinds (bad_query: types with a q that holds type:).
func applyViewIn(v *store.SavedView, in viewIn, now time.Time) error {
	if in.Name != nil {
		v.Name = strings.TrimSpace(*in.Name)
	}
	if in.Q != nil {
		v.Q = *in.Q
	}
	if in.Sort != nil {
		v.Sort = *in.Sort
	}
	if len(in.Types) > 0 {
		var t *string
		if err := json.Unmarshal(in.Types, &t); err != nil {
			return &savedViewRefusal{token: "bad_query", detail: "types must be a comma list of search kinds, or null"}
		}
		v.Types = ""
		if t != nil {
			v.Types = strings.TrimSpace(*t)
		}
	}
	return checkView(*v, now)
}

func checkView(v store.SavedView, now time.Time) error {
	if n := utf8.RuneCountInString(v.Name); n == 0 || n > store.ViewNameMax {
		return &savedViewRefusal{token: "bad_view_name", detail: "name must be 1..80 characters after trim"}
	}
	pq, err := search.Parse(v.Q, now)
	if err != nil {
		return savedViewQueryRefusal(err, "")
	}
	if v.Sort != "newest" && v.Sort != "relevance" {
		return &savedViewRefusal{token: "bad_sort", detail: "sort must be newest or relevance"}
	}
	if v.Types == "" {
		return nil
	}
	if pq.Explicit {
		return &savedViewRefusal{token: "bad_query", detail: "q holds a type: term; send types only when q has none (search-v1 admits one type:)"}
	}
	if utf8.RuneCountInString(v.Types) > 200 || strings.ContainsAny(v.Types, " \t\r\n") {
		return &savedViewRefusal{token: "bad_query", detail: "types must be a comma list of search kinds"}
	}
	if _, err := search.Parse("type:"+v.Types, now); err != nil {
		return savedViewQueryRefusal(err, "types: ")
	}
	return nil
}

// savedViewQueryRefusal is a parse error as a bad_query refusal.
func savedViewQueryRefusal(err error, prefix string) error {
	var pe *search.Error
	if errors.As(err, &pe) {
		return &savedViewRefusal{token: "bad_query", detail: prefix + pe.Detail, query: pe}
	}
	return &savedViewRefusal{token: "bad_query", detail: prefix + err.Error()}
}

// writeViewErr answers a views refusal or a store error.
func writeViewErr(w http.ResponseWriter, err error) {
	var vr *savedViewRefusal
	switch {
	case errors.As(err, &vr) && vr.query != nil:
		writeJSON(w, http.StatusBadRequest, badQuery{vr.token, vr.detail, vr.query.Pos, vr.query.Token})
	case errors.As(err, &vr):
		writeErr(w, http.StatusBadRequest, vr.token, vr.detail)
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "not_found", "no such view")
	case errors.Is(err, store.ErrViewNameTaken):
		writeErr(w, http.StatusConflict, "view_name_taken", "another of your views has this name")
	case errors.Is(err, store.ErrViewsCap):
		writeErr(w, http.StatusConflict, "views_cap", "you already have 100 views in this workspace")
	case errors.Is(err, store.ErrBadViewOrder):
		writeErr(w, http.StatusBadRequest, "bad_order", "view_ids must be every one of your views, each once")
	default:
		writeErrCause(w, http.StatusInternalServerError, "internal", "views unavailable", err)
	}
}

// viewsWritten pushes views_changed to the writer's own sockets when no wake
// worker runs (with one, the store's announcement reaches every process,
// this one included; spec 209 4.7). A box holds no socket.
func (s *Server) viewsWritten(ctx context.Context, q viewsReq) {
	if !s.wuiWaking.Load() && strings.HasPrefix(q.owner, "HUM-") {
		s.pushViewsChanged(ctx, q.tenant, q.owner)
	}
}

// viewsChangedFrame is the views_changed frame, encoded once: no fields, the
// WUI re-reads GET /v1/views.
var viewsChangedFrame = []byte(`{"type":"views_changed"}`)

// pushViewsChanged sends views_changed to human's sockets this process holds.
func (s *Server) pushViewsChanged(ctx context.Context, tenant, human string) {
	for _, c := range s.flowSockets(tenant)[human] {
		c.writeRaw(ctx, bytes.Clone(viewsChangedFrame)) //nolint:errcheck
	}
}

// viewsWake is the human of a "v:<human>" wake key (a msg id is a uuid and
// never holds a colon).
func viewsWake(key string) (string, bool) { return strings.CutPrefix(key, "v:") }
