package hub

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"math"
	"net/http"
	"os"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/search"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// GET /v1/view/search and /v1/view/search/operators (specs/003
// contracts/search-v1.md, FR-029 – FR-032): one Gmail-style grammar parsed
// here, never in the browser; grouped sections; the view door, the Host
// tenant, read-only.

const (
	searchRateDefault    = 30              // per (tenant, reader) per minute (search-v1 §5.1)
	searchBudgetDefault  = 7 * time.Second // owner, t1 a55d2f57 (was 5 s, t1 6d5bd334; 2 s before)
	searchGroupedDefault = 5
	searchGroupedMax     = 20
	searchPageDefault    = 30 // one section, or its Load more: owner HUM-10, t1 659e3927 msg 834e098b ("the first 30 ... the next 30")
)

// searchPath runs under SearchBudget, not ViewTimeout (view_deadline.go); a
// search past it answers 503 searchBudgetToken.
const (
	searchPath         = "/v1/view/search"
	searchBudgetToken  = "search_budget"
	searchBudgetDetail = "the search ran past its time budget; narrow the query"
)

// SearchIndexEnv is the search index kill switch (spec 100 T006): on (the
// default) or off. off is the 0135 path: the store never calls
// spool_search_candidates. Read per request, so a revision's env flips it.
const SearchIndexEnv = "SPOOL_HUB_SEARCH_INDEX"

// searchIndexOff reports the kill switch; any value but off keeps the index.
func searchIndexOff() bool {
	return strings.EqualFold(strings.TrimSpace(os.Getenv(SearchIndexEnv)), "off")
}

func (s *Server) routeSearch(mux interface {
	HandleFunc(string, func(http.ResponseWriter, *http.Request))
}) {
	mux.HandleFunc("GET /v1/view/search", s.searchDoor(s.viewHandler(s.handleSearch))) // a literal: demo_exfil_test.go reads the routes from the source
	mux.HandleFunc("GET /v1/view/search/operators", s.viewHandler(s.handleSearchOperators))
}

// searchCursor is the opaque per-section cursor, bound to q + sort.
type searchCursor struct {
	T   search.Type `json:"t"`
	H   string      `json:"h"`
	At  time.Time   `json:"a,omitempty"`
	ID  string      `json:"i,omitempty"`
	Idx int         `json:"x,omitempty"`
	Off int         `json:"o,omitempty"`
}

func queryHash(q, sort string) string {
	h := sha256.Sum256([]byte(sort + "\n" + q))
	return hex.EncodeToString(h[:6])
}

func (c searchCursor) enc() *string {
	b, _ := json.Marshal(c)
	s := base64.RawURLEncoding.EncodeToString(b)
	return &s
}

func decSearchCursor(s string) (searchCursor, error) {
	var c searchCursor
	b, err := base64.RawURLEncoding.DecodeString(s)
	if err == nil {
		err = json.Unmarshal(b, &c)
	}
	if err == nil && (c.T == "" || c.H == "") {
		err = errors.New("cursor")
	}
	return c, err
}

type badQuery struct {
	Error  string `json:"error"`
	Detail string `json:"detail"`
	Pos    int    `json:"pos"`
	Token  string `json:"token"`
}

type hl struct {
	Text       string        `json:"text"`
	Highlights []search.Span `json:"highlights"`
}

type section struct {
	Results []any   `json:"results"`
	Next    *string `json:"next"`
	// notice: a stable code for the answer's notices (spec 160 3.6), never sent in the group
	notice string
}

// noticeFileStreamsStaffOnly: in:file-streams by a caller who may not read
// the file streams; the section is empty and the search still answers.
const noticeFileStreamsStaffOnly = "file_streams_staff_only"

// searchReader is who is asking: the member HUM-* (also the DM filter), or
// "" with the door off, or for an agent's box, which reads by SearchQuery.Box.
// ok=false fails closed: it returned ""
// on a lookup error, and "" searched the whole tenant, DMs included.
func (s *Server) searchReader(r *http.Request, tenant, box string) (string, bool) {
	if box != "" {
		return "", true
	}
	return s.readerID(r, tenant)
}

// handleSearch is a person's search. ?locale= is the reading language of its
// document hits, read and refused as on the document reads (docLocaleQuery,
// spec 202 section 8). An agent's search has no document section and reads
// no ?locale=.
func (s *Server) handleSearch(w http.ResponseWriter, r *http.Request, t store.Tenant) {
	lang, ok := docLocaleQuery(w, r)
	if !ok {
		return
	}
	s.runSearch(w, r.WithContext(store.WithDocSearchLang(r.Context(), lang)), t, "")
}

// runSearch answers one search for the request's person, or, with box set,
// for that agent's box (search_agent.go).
func (s *Server) runSearch(w http.ResponseWriter, r *http.Request, t store.Tenant, box string) {
	qs := r.URL.Query()
	raw, sortBy := qs.Get("q"), qs.Get("sort")
	switch sortBy {
	case "":
		sortBy = "newest"
	case "newest", "relevance":
	default:
		writeJSON(w, http.StatusBadRequest, badQuery{"bad_query", "sort must be newest or relevance", 0, sortBy})
		return
	}
	reader, ok := s.searchReader(r, t.ID, box)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "search unavailable")
		return
	}
	if !s.allowSearch(w, r, t.ID, reader+boxKey(box)) {
		return
	}
	now := s.o.Now()
	q, ok := parseSearch(w, raw, now, box)
	if !ok {
		return
	}
	hash := queryHash(raw, boxKey(box)+sortBy)
	types, cur, ok := searchPage(q, qs.Get("cursor"), hash)
	if !ok {
		writeErr(w, http.StatusBadRequest, "bad_cursor", "cursor is not from this API for this q and sort")
		return
	}
	ctx, done, ok := s.searchPlace(w, r)
	if !ok {
		return
	}
	defer done()
	// spec 154 2.3, 2.9; a failed act-as clone check is 503, never a silent
	// missing contact section (SPL-5694).
	types, person, err := s.searchContactTypes(r.WithContext(ctx), t.ID, reader, box, types) // under the budget left (SPL-9387)
	if err != nil {
		writeErr(w, http.StatusServiceUnavailable, "search_unavailable", "the contact check is unavailable")
		return
	}
	limit := searchLimit(r, len(types))
	ctx = context.WithValue(withSearchBoxes(ctx), searchContactsKey{}, person)
	mine, err := s.readerChannels(ctx, t.ID, reader) // rdb 0028, the read door
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "search unavailable")
		return
	}
	sb, err := s.searchBoxOf(ctx, t.ID, box) // nil for a person
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "search unavailable")
		return
	}
	base := store.SearchQuery{Q: q, Now: now, Viewer: reader, ViewerChannels: mine, Box: sb, Lobby: s.o.LobbyTaskID, // specs/041
		Limit: limit + 1, Budget: s.o.SearchBudget, Relevance: sortBy == "relevance", ScanOnly: searchIndexOff(),
		HideRelay: !q.Relay,  // agent-to-agent mail only when asked (t1 c9beaa77)
		Archived:  q.Archive} // in:archive: archived topics only (SPL-7280)
	groups, names, notices, err := s.searchSections(ctx, t, q, base, searchPaging{types: types, cur: cur, hash: hash, limit: limit})
	if errors.Is(err, store.ErrSearchBudget) {
		writeErr(w, http.StatusServiceUnavailable, searchBudgetToken, searchBudgetDetail)
		return
	}
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "search unavailable")
		return
	}
	warnings := q.Warnings
	if warnings == nil {
		warnings = []search.Warning{}
	}
	writeJSON(w, http.StatusOK, map[string]any{"query": raw, "sort": sortBy, "types": names,
		"warnings": warnings, "notices": notices, "groups": groups})
}

// parseSearch parses q for a person, or for an agent's box; false has answered
// 400 with the bad token.
func parseSearch(w http.ResponseWriter, raw string, now time.Time, box string) (*search.Query, bool) {
	q, err := search.Parse(raw, now)
	if err == nil && box != "" {
		err = aboutYou(q.Root)
	}
	if err == nil {
		return q, true
	}
	var pe *search.Error
	if errors.As(err, &pe) {
		writeJSON(w, http.StatusBadRequest, badQuery{"bad_query", pe.Detail, pe.Pos, pe.Token})
		return nil, false
	}
	writeErr(w, http.StatusInternalServerError, "internal", "search unavailable")
	return nil, false
}

// allowSearch applies the per-reader (or, without one, per-IP) search rate;
// false has answered 429 with Retry-After.
func (s *Server) allowSearch(w http.ResponseWriter, r *http.Request, tenant, reader string) bool {
	key := tenant + "|"
	if reader != "" {
		key += reader
	} else {
		key += "ip:" + s.edge.ClientIP(r)
	}
	ok, retry := s.searchRate.Allow(key, s.o.SearchRatePerMin)
	if !ok {
		w.Header().Set("Retry-After", strconv.Itoa(int(math.Ceil(retry.Seconds()))))
		w.Header().Set("Access-Control-Expose-Headers", "Retry-After") // the WUI backs off by it
		writeErr(w, http.StatusTooManyRequests, "rate_limited", "too many searches; retry later")
	}
	return ok
}

// searchPage is the sections one request answers: every type of q, or with a
// cursor the one type it continues. ok=false: the cursor is not from this q
// and sort.
func searchPage(q *search.Query, cursor, hash string) ([]search.Type, *searchCursor, bool) {
	if cursor == "" {
		return q.Types, nil, true
	}
	dc, err := decSearchCursor(cursor)
	if err != nil || dc.H != hash || !slices.Contains(q.Types, dc.T) {
		return nil, nil, false
	}
	return []search.Type{dc.T}, &dc, true
}

// searchLimit is the page size: 30 for one section (or ?limit, capped at the
// view max), the grouped default (or ?limit, capped) for several.
func searchLimit(r *http.Request, sections int) int {
	if sections <= 1 {
		if n, err := strconv.Atoi(r.URL.Query().Get("limit")); err != nil || n <= 0 {
			return searchPageDefault
		}
		return viewLimit(r)
	}
	limit := searchGroupedDefault
	if n, err := strconv.Atoi(r.URL.Query().Get("limit")); err == nil && n > 0 {
		limit = min(n, searchGroupedMax)
	}
	return limit
}

// searchPaging is the page one request asks for: the sections to run, the
// cursor that continues one of them (nil on a first page), the hash of q and
// sort a new cursor carries, and the page size.
type searchPaging struct {
	types []search.Type
	cur   *searchCursor
	hash  string
	limit int
}

// searchSections runs each section in order; a section past the time budget
// is store.ErrSearchBudget.
func (s *Server) searchSections(ctx context.Context, t store.Tenant, q *search.Query, base store.SearchQuery,
	pg searchPaging) (map[string]section, []string, []string, error) {
	groups := map[string]section{}
	names := []string{}
	// notices is always present (spec 160 3.6): stable codes, never free text
	notices := []string{}
	mod, err := s.moderation(ctx, t.ID, base.Viewer) // specs/077 T016
	if err != nil {
		return nil, nil, nil, err
	}
	lv, err := s.lockViewFor(ctx, t.ID, base.Viewer) // the box owner lock (path 4, row B5)
	if err != nil {
		return nil, nil, nil, err
	}
	for _, ty := range pg.types {
		sq := base
		c := searchCursor{T: ty, H: pg.hash}
		if pg.cur != nil {
			c = *pg.cur
			sq.AfterAt, sq.AfterID, sq.AfterIdx, sq.Offset = c.At, c.ID, c.Idx, c.Off
		}
		sec, err := s.searchSection(ctx, t, q, sq, c, pg.limit)
		if errors.Is(err, store.ErrSearchBudget) || errors.Is(ctx.Err(), context.DeadlineExceeded) {
			return nil, nil, nil, store.ErrSearchBudget
		}
		if err != nil {
			s.o.Log.Error().Err(err).Str("tenant", t.ID).Str("type", string(ty)).Msg("search failed")
			return nil, nil, nil, err
		}
		sec.Results = mod.keepResults(sec.Results)
		if base.Box != nil {
			lv = lockView{} // agentSection has applied the box's own view of the locks
		}
		if sec.Results, err = s.lockKeepResults(ctx, t.ID, base.Viewer, lv, sec.Results); err != nil {
			return nil, nil, nil, err
		}
		if sec.notice != "" && !slices.Contains(notices, sec.notice) {
			notices = append(notices, sec.notice)
		}
		groups[ty.Group()] = sec
		names = append(names, string(ty))
	}
	return groups, names, notices, nil
}

func strPtr(s string) *string {
	if s == "" {
		return nil
	}
	return &s
}

// searchSection answers one type's page. The keyset types page by the last
// row; the small entity types (and relevance) by offset.
func (s *Server) searchSection(ctx context.Context, t store.Tenant, q *search.Query, sq store.SearchQuery, c searchCursor, limit int) (section, error) {
	se, ok := s.o.Store.(store.Searcher)
	if !ok {
		return section{Results: []any{}}, errors.New("store cannot search")
	}
	if sq.Box != nil {
		return s.agentSection(ctx, se, t.ID, q, sq, c, limit)
	}
	switch c.T {
	case search.TypeMessage:
		return messageSection(ctx, se, t.ID, q, sq, c, limit)
	case search.TypeTopic:
		sq.Relevance = false
		return topicSection(ctx, se, t.ID, q, sq, c, limit)
	case search.TypeFile:
		sq.Relevance = false
		return fileSection(ctx, se, t.ID, q, sq, c, limit)
	case search.TypeDoc:
		return s.docSection(ctx, t.ID, q, sq, c, limit)
	case search.TypeFileLine:
		return s.fileLineSection(ctx, t.ID, q, sq, c, limit)
	case search.TypeContact:
		return s.contactSection(ctx, q, c, limit)
	case search.TypeCalendar:
		return s.calendarSection(ctx, t.ID, q, sq, c, limit)
	}
	out := section{Results: []any{}}
	rows, err := s.searchEntities(ctx, t.ID, q, c.T, sq)
	if err != nil {
		return out, err
	}
	off := min(sq.Offset, len(rows))
	rows = rows[off:]
	if len(rows) > limit {
		rows = rows[:limit]
		out.Next = searchCursor{T: c.T, H: c.H, Off: off + limit}.enc()
	}
	out.Results = rows
	return out, nil
}

// messageSection pages by the last row's (received_at, msg_id), or by offset
// when sorted by relevance.
func messageSection(ctx context.Context, se store.Searcher, tenant string, q *search.Query, sq store.SearchQuery, c searchCursor, limit int) (section, error) {
	out := section{Results: []any{}}
	rows, err := se.SearchMessages(ctx, tenant, sq)
	if err != nil {
		return out, err
	}
	if len(rows) > limit {
		rows = rows[:limit]
		last := rows[limit-1]
		nc := searchCursor{T: c.T, H: c.H, At: last.ReceivedAt, ID: last.MsgID}
		if sq.Relevance {
			nc = searchCursor{T: c.T, H: c.H, Off: sq.Offset + limit}
		}
		out.Next = nc.enc()
	}
	for _, m := range rows {
		text, hs := q.Snippet(m.Body)
		out.Results = append(out.Results, map[string]any{
			"msg_id": m.MsgID, "task_id": m.TaskID, "parent_task_id": strPtr(m.Parent), "channel": strPtr(m.Channel),
			"kind": m.Kind, "from": m.FromID, "from_box": m.FromBox, "to": m.ToID, "to_box": m.ToBox,
			"created_at": rfc(m.TS), "received_at": rfc(m.ReceivedAt), "files": m.Files,
			"snippet": hl{text, hs}, "archived": q.Archive})
	}
	return out, nil
}

// topicSection pages by the last topic's (last_ts, task_id).
func topicSection(ctx context.Context, se store.Searcher, tenant string, q *search.Query, sq store.SearchQuery, c searchCursor, limit int) (section, error) {
	out := section{Results: []any{}}
	rows, err := se.SearchTopics(ctx, tenant, sq)
	if err != nil {
		return out, err
	}
	if len(rows) > limit {
		rows = rows[:limit]
		out.Next = searchCursor{T: c.T, H: c.H, At: rows[limit-1].LastAt, ID: rows[limit-1].TaskID}.enc()
	}
	for _, th := range rows {
		out.Results = append(out.Results, map[string]any{
			"task_id": th.TaskID, "parent_task_id": strPtr(th.Parent), "channel": strPtr(th.Channel),
			"title":    hl{th.Title, q.HighlightWords(th.Title)},
			"first_ts": rfc(th.FirstAt), "last_ts": rfc(th.LastAt), "count": th.Count, "archived": q.Archive,
			"paused": th.Pause.Paused()}) // SPL-7627: the hit says it is paused
	}
	return out, nil
}

// fileSection pages by the last file's message and its index in the message.
func fileSection(ctx context.Context, se store.Searcher, tenant string, q *search.Query, sq store.SearchQuery, c searchCursor, limit int) (section, error) {
	out := section{Results: []any{}}
	rows, err := se.SearchFiles(ctx, tenant, sq)
	if err != nil {
		return out, err
	}
	if len(rows) > limit {
		rows = rows[:limit]
		last := rows[limit-1]
		out.Next = searchCursor{T: c.T, H: c.H, At: last.Msg.ReceivedAt, ID: last.Msg.MsgID, Idx: last.Idx}.enc()
	}
	for _, f := range rows {
		var bytes *int64
		if f.HasBytes {
			b := f.Bytes
			bytes = &b
		}
		out.Results = append(out.Results, map[string]any{
			"file_id": strPtr(f.FileID), "kind": f.Kind, "mode": f.Mode, "bytes": bytes,
			"name":   hl{f.Name, q.HighlightSubstrings(f.Name)},
			"msg_id": f.Msg.MsgID, "task_id": f.Msg.TaskID, "channel": strPtr(f.Msg.Channel),
			"from": f.Msg.FromID, "from_box": f.Msg.FromBox, "to_box": f.Msg.ToBox, "received_at": rfc(f.Msg.ReceivedAt), "archived": q.Archive})
	}
	return out, nil
}

// docSection is the workspace's Qto document sections (spec 100 section 14,
// SPL-3337), last edited first, paged by the last row's (updated_at, item
// id). A hit is only for a reader who may open it: a signed-in member whose
// role grants docs.read, the doctree routes' own rule (docTreeWho). No
// reader (the door off) or no grant: the section is empty, never the
// tenant's documents. The row links to the document and its section; lang is
// the language of the text that matched, a translation's or the source's own;
// has_translation, whether the reader may find the source in another language.
func (s *Server) docSection(ctx context.Context, tenant string, q *search.Query, sq store.SearchQuery, c searchCursor, limit int) (section, error) {
	out := section{Results: []any{}}
	ds, ok := s.o.Store.(store.DocSearcher)
	if !ok || sq.Viewer == "" || !s.allowed(ctx, sq.Viewer, tenant, rbac.DocsRead) {
		return out, nil
	}
	// spec 125 B8: the viewer's own restricted docs (wsdoc_lock.go). No clone
	// lookup here (a DB round trip, roundtrips_perf_test budget): an act-as
	// clone reads as its own CloneHum, which never owns a lock (docTreeHuman
	// refuses a clone), so it still sees no restricted doc.
	ctx = store.WithHuman(ctx, sq.Viewer)
	rows, err := ds.SearchDocs(ctx, tenant, sq)
	if err != nil {
		return out, err
	}
	if len(rows) > limit {
		rows = rows[:limit]
		out.Next = searchCursor{T: c.T, H: c.H, At: rows[limit-1].UpdatedAt, ID: rows[limit-1].ItemID}.enc()
	}
	for _, d := range rows {
		title := d.Title
		if d.Top {
			title = d.DocTitle
		}
		text, hs := q.Snippet(d.Body)
		out.Results = append(out.Results, map[string]any{
			"doc_id": d.DocID, "item_id": d.ItemID, "top": d.Top, "lang": d.Lang, "has_translation": d.HasTranslation,
			"doc_title": hl{d.DocTitle, q.HighlightWords(d.DocTitle)},
			"title":     hl{title, q.HighlightWords(title)},
			"snippet":   hl{text, hs}, "updated_at": rfc(d.UpdatedAt)})
	}
	return out, nil
}

// fileLineSection is the workspace's box file stream lines (spec 160 3.6, row
// B4), newest first, paged by the last row's (at, stream id, seq). Only for a
// reader who passes the read routes' gate (the owner or an admin, a member
// session, not an act-as clone; fileStreamsStaffRefusal): anyone else gets
// the section empty and the notice file_streams_staff_only, never a 403.
func (s *Server) fileLineSection(ctx context.Context, tenant string, q *search.Query, sq store.SearchQuery, c searchCursor, limit int) (section, error) {
	out := section{Results: []any{}}
	if s.fileStreamsStaffRefusal(ctx, tenant, sq.Viewer) != "" {
		out.notice = noticeFileStreamsStaffOnly
		return out, nil
	}
	fs, ok := s.o.Store.(store.FileLineSearcher)
	if !ok {
		return out, nil
	}
	rows, err := fs.SearchFileLines(ctx, tenant, sq)
	if err != nil {
		return out, err
	}
	if len(rows) > limit {
		rows = rows[:limit]
		last := rows[limit-1]
		out.Next = searchCursor{T: c.T, H: c.H, At: last.At, ID: last.StreamID, Idx: int(last.Seq)}.enc()
	}
	for _, l := range rows {
		text, hs := q.Snippet(l.Text)
		out.Results = append(out.Results, map[string]any{
			"stream_id": l.StreamID, "box_id": l.BoxID, "stream_key": l.StreamKey, "seq": l.Seq,
			"at": rfc(l.At), "text": text, "highlights": hs})
	}
	return out, nil
}

// searchContactsKey carries the person whose own contacts one search reads
// (searchContactTypes); "" reads none.
type searchContactsKey struct{}

// searchContactTypes is types with the contact section kept only for a
// reader whose own contacts it may show, and that person (spec 154 2.3, 2.6,
// 2.9). The kill switch first, a cnf lookup with no query: outside
// contacts.workspaces the answer has no contact section and the search's
// round trips do not change. Then the contacts routes' person gate: a
// signed-in human session, no box token, and realmRefuses (no act-as clone,
// no agent seat). A gate that fails, or errs, drops the section (fail
// closed); the search still answers.
func (s *Server) searchContactTypes(r *http.Request, tenant, reader, box string, types []search.Type) ([]search.Type, string, error) {
	if box != "" || !slices.Contains(types, search.TypeContact) { // an agent's is closed with a notice (agentSection)
		return types, "", nil
	}
	person, err := s.searchContactsPerson(r, tenant, reader)
	if err != nil || person != "" {
		return types, person, err
	}
	return slices.DeleteFunc(slices.Clone(types), func(t search.Type) bool { return t == search.TypeContact }), "", nil
}

// searchContactsPerson is the reader when they are a person who may read
// their own contacts in this workspace, else "". A store error in the person
// check is returned (SPL-5694): the search answers 503, never a 200 with the
// contact section silently gone.
func (s *Server) searchContactsPerson(r *http.Request, tenant, reader string) (string, error) {
	if reader == "" || s.o.Auth == nil || !s.contactsListed(tenant) {
		return "", nil
	}
	if _, ok := s.o.Store.(store.PersonalContacts); !ok || strings.HasPrefix(r.Header.Get("Authorization"), "Bearer ") {
		return "", nil
	}
	sess, ok := s.o.Auth.SessionFromRequest(r)
	if !ok || sess.HumanID != reader {
		return "", nil
	}
	sess.Tenant = tenant
	refuse, err := s.realmRefuses(r.Context(), sess)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Str("op", "search_contacts").Msg("contacts")
		return "", err
	}
	if refuse {
		return "", nil
	}
	return reader, nil
}

// contactSection is the reader's own contacts (spec 154 2.3, row B5): B2's
// ListContacts in its own inPerson transaction, never nested in a workspace
// scope. The query's required free-text words narrow it in the store (each
// a prefix of the first name, the last name or the email, or a digit run of
// the phone); the whole query then filters the page, so OR and - work as in
// every section. Paged by the store's own cursor, in created order. A hit
// carries no member match (seat note N6): it opens the contact's card.
func (s *Server) contactSection(ctx context.Context, q *search.Query, c searchCursor, limit int) (section, error) {
	out := section{Results: []any{}}
	person, _ := ctx.Value(searchContactsKey{}).(string)
	pc, ok := s.o.Store.(store.PersonalContacts)
	if person == "" || !ok {
		return out, nil
	}
	page, err := pc.ListContacts(ctx, person, store.ContactQuery{Q: contactStoreWords(q.Root), After: c.ID, Limit: limit})
	if errors.Is(err, store.ErrRealmBad) { // a cursor id the store did not mint
		return out, nil
	}
	if err != nil {
		return out, err
	}
	for _, ct := range page.Contacts {
		name := contactLabel(ct)
		e := search.Entity{Type: search.TypeContact, Name: name, Text: []string{
			ct.FirstName, ct.LastName, strings.TrimSpace(ct.FirstName + " " + ct.LastName), ct.Email, ct.Phone,
			phoneDigits(ct.Phone)}}
		if !search.MatchEntity(q.Root, e) {
			continue
		}
		out.Results = append(out.Results, map[string]any{"contact_id": ct.ID, "first_name": ct.FirstName,
			"last_name": ct.LastName, "email": strPtr(ct.Email), "phone": strPtr(ct.Phone),
			"google": ct.GoogleResource != "", "name": hl{name, q.HighlightSubstrings(name)}})
	}
	if page.Next != "" {
		out.Next = searchCursor{T: c.T, H: c.H, ID: page.Next}.enc()
	}
	return out, nil
}

// contactLabel is what a contact hit shows: the name, else the email, else
// the phone (a contact holds at least one of the four).
func contactLabel(c store.Contact) string {
	if n := strings.TrimSpace(c.FirstName + " " + c.LastName); n != "" {
		return n
	}
	if c.Email != "" {
		return c.Email
	}
	return c.Phone
}

// phoneDigits is a phone with every non-digit removed, so a query of digits
// finds "+1 555 010 0000" (spec 154 2.3, C10b), as the store matches it.
func phoneDigits(phone string) string {
	return strings.Map(func(r rune) rune {
		if r >= '0' && r <= '9' {
			return r
		}
		return -1
	}, phone)
}

// contactStoreWords is the free text every contact hit must hold: the words
// of the positive text terms at the query's top level (a lone term, or the
// terms of its top AND). Words under OR or - are left to the filter.
func contactStoreWords(root *search.Node) string {
	if root == nil {
		return ""
	}
	terms := []*search.Node{root}
	if root.Kind == search.And {
		terms = root.Kids
	}
	var words []string
	for _, n := range terms {
		if n.Kind == search.Leaf && n.Term.Op == search.OpText {
			words = append(words, strings.Fields(strings.TrimSuffix(n.Term.Value, "*"))...)
		}
	}
	return strings.Join(words, " ")
}

// searchEntities filters the tenant's robots, users, channels or boxes (small
// sets the viewer already lists) with the parsed query, sorted by name.
func (s *Server) searchEntities(ctx context.Context, tenant string, q *search.Query, ty search.Type, sq store.SearchQuery) ([]any, error) {
	type row struct {
		e search.Entity
		v map[string]any
	}
	var rows []row
	add := func(e search.Entity, v map[string]any) {
		e.Type = ty
		if search.MatchEntity(q.Root, e) {
			v["name"] = hl{e.Name, q.HighlightSubstrings(e.Name)}
			rows = append(rows, row{e, v})
		}
	}
	var err error
	switch ty {
	case search.TypeRobot, search.TypeBox:
		err = s.boxEntities(ctx, tenant, ty, add)
	case search.TypeUser:
		err = s.userEntities(ctx, tenant, add)
	case search.TypeChannel:
		err = s.channelEntities(ctx, tenant, sq, add)
	case search.TypeTenant:
		err = s.tenantEntities(ctx, tenant, sq, add)
	case search.TypeEvent:
		err = s.eventEntities(ctx, sq, add)
	case search.TypeIssue:
		is, ok := s.o.Store.(store.Issues)
		if !ok {
			return []any{}, nil
		}
		err = issueEntities(ctx, is, tenant, q, sq, add)
	}
	if err != nil {
		return nil, err
	}
	if ty != search.TypeEvent && ty != search.TypeIssue { // those stay newest first (HumanEventsPage / ListIssues order)
		sort.SliceStable(rows, func(i, j int) bool { return rows[i].e.Name < rows[j].e.Name })
	}
	out := make([]any, len(rows))
	for i, r := range rows {
		out[i] = r.v
	}
	return out, nil
}

// entityAdd offers one entity and its answer row to searchEntities, which
// keeps it when the query matches.
type entityAdd func(search.Entity, map[string]any)

// searchBoxesKey carries one search request's box list: the robot and the
// box sections both list the tenant's boxes, and read them once (SPL-1120).
type searchBoxesKey struct{}

type searchBoxes struct {
	once  sync.Once
	boxes []store.ViewBox
	err   error
}

func withSearchBoxes(ctx context.Context) context.Context {
	return context.WithValue(ctx, searchBoxesKey{}, &searchBoxes{})
}

// viewBoxes is ViewBoxes, read once per search request (every call without
// one reads the store).
func (s *Server) viewBoxes(ctx context.Context, tenant string) ([]store.ViewBox, error) {
	sb, ok := ctx.Value(searchBoxesKey{}).(*searchBoxes)
	if !ok {
		return s.o.Store.ViewBoxes(ctx, tenant)
	}
	sb.once.Do(func() { sb.boxes, sb.err = s.o.Store.ViewBoxes(ctx, tenant) })
	return sb.boxes, sb.err
}

// boxEntities offers each box, or (robots) each agent on a box.
func (s *Server) boxEntities(ctx context.Context, tenant string, ty search.Type, add entityAdd) error {
	boxes, err := s.viewBoxes(ctx, tenant)
	if err != nil {
		return err
	}
	for _, b := range boxes {
		s.mu.Lock()
		online := s.boxOnlineLocked(tenant, b, s.o.Now())
		s.mu.Unlock()
		if ty == search.TypeBox {
			agents := append([]string{}, b.Agents...)
			var hello *string
			if !b.LastHelloAt.IsZero() {
				h := rfc(b.LastHelloAt)
				hello = &h
			}
			add(search.Entity{Name: b.BoxID, Text: []string{b.BoxID}, Box: b.BoxID, Online: online, Revoked: b.Revoked},
				map[string]any{"box_id": b.BoxID, "online": online, "revoked": b.Revoked, "agents": agents, "last_hello_at": hello})
			continue
		}
		for _, a := range b.Agents {
			add(search.Entity{Name: a + "@" + b.BoxID, Text: []string{a, b.BoxID}, Box: b.BoxID, Online: online, Revoked: b.Revoked},
				map[string]any{"id": a, "box": b.BoxID, "online": online, "revoked": b.Revoked})
		}
	}
	return nil
}

// userEntities offers the tenant's humans, labelled "Name (HUM-n)".
func (s *Server) userEntities(ctx context.Context, tenant string, add entityAdd) error {
	se, _ := s.o.Store.(store.Searcher)
	hs, err := se.TenantHumans(ctx, tenant)
	if err != nil {
		return err
	}
	now := s.o.Now()
	for _, h := range hs {
		s.mu.Lock()
		online := s.online[[2]string{tenant, h.HumanID}] > 0
		s.mu.Unlock()
		label, text := h.HumanID, []string{h.HumanID}
		if h.DisplayName != "" {
			label, text = h.DisplayName+" ("+h.HumanID+")", append(text, h.DisplayName)
		}
		row := map[string]any{"id": h.HumanID, "display_name": strPtr(h.DisplayName), "avatar_file_id": strPtr(h.AvatarFileID), "online": online}
		if h.Status != nil && h.Status.Live(now) { // spec 096
			row["status"] = toViewStatus(*h.Status)
		}
		add(search.Entity{Name: label, Text: text, Online: online}, row)
	}
	return nil
}

// channelEntities offers the channels the reader may see.
func (s *Server) channelEntities(ctx context.Context, tenant string, sq store.SearchQuery, add entityAdd) error {
	chs, err := s.o.Store.ViewChannelStats(ctx, tenant, sq.Now, nil, "", s.o.LobbyTaskID)
	if err != nil {
		return err
	}
	for _, c := range chs {
		// rdb 0028: searching must not surface the name of a channel the
		// reader is not in - that is exactly what the sidebar hides.
		if sq.Hides(c.ChannelID) {
			continue
		}
		var last *string
		if !c.LastAt.IsZero() {
			l := rfc(c.LastAt)
			last = &l
		}
		// t1 2b15a748: the WUI writes a channel "#lobby" everywhere, so a
		// search for "#lobby" must reach it as well as "lobby".
		add(search.Entity{Name: c.ChannelID, Text: []string{c.ChannelID, c.Name, "#" + c.ChannelID}},
			map[string]any{"channel": c.ChannelID, "default": c.Default, "count": c.Count, "last_ts": last})
	}
	return nil
}

// tenantEntities offers the reader's OWN memberships only; a door-off or box
// reader has none.
func (s *Server) tenantEntities(ctx context.Context, tenant string, sq store.SearchQuery, add entityAdd) error {
	ml, ok := s.o.Store.(store.MembershipLister)
	if !ok || sq.Viewer == "" {
		return nil
	}
	ms, err := ml.Memberships(ctx, sq.Viewer)
	if err != nil {
		return err
	}
	for _, m := range ms {
		name := m.DisplayName
		if name == "" {
			name = m.TenantID
		}
		add(search.Entity{Name: name, Text: []string{m.TenantID, m.DisplayName}},
			map[string]any{"tenant_id": m.TenantID, "role": m.Role, "current": m.TenantID == tenant})
	}
	return nil
}

// eventEntities offers the reader's OWN event log (events-v1: same privacy
// as GET /events), newest first.
func (s *Server) eventEntities(ctx context.Context, sq store.SearchQuery, add entityAdd) error {
	he, ok := s.o.Store.(store.HumanEvents)
	if !ok || sq.Viewer == "" {
		return nil
	}
	evs, err := he.HumanEventsPage(ctx, sq.Viewer, 0, searchEventScan)
	if err != nil {
		return err
	}
	for _, ev := range evs {
		name := ev.Code
		if name == "" {
			name = ev.Message
		}
		if name == "" {
			name = ev.ErrorID
		}
		add(search.Entity{Name: name, Text: []string{ev.ErrorID, ev.Code, ev.Message, ev.Path, ev.Source, ev.Route}, At: ev.ReceivedAt},
			map[string]any{"event_id": ev.ID, "error_id": ev.ErrorID, "code": ev.Code, "message": ev.Message,
				"status": ev.Status, "method": ev.Method, "path": ev.Path, "source": ev.Source, "received_at": rfc(ev.ReceivedAt)})
	}
	return nil
}

// issueEntities offers the tenant's issues (grammar 1.2, spec 039), readable
// by every member (topics.read, the view door above). ListIssues is one
// read, newest number first; an issue's name is its key and title. A plain
// query (a default section, SPL-7188) matches the key and title only and
// reads the list without descriptions where the store has it (P5-06: up to
// 0.9 MB detoasted per read); type:issue, or a query whose operators narrow
// it to issues alone ("status:wip scans"), also matches the description and
// the set fields (issueText).
func issueEntities(ctx context.Context, is store.Issues, tenant string, q *search.Query, sq store.SearchQuery, add entityAdd) error {
	list, withDesc := is.ListIssues, q.Explicit || q.IssuesOnly()
	if ss, ok := is.(issueSheetStore); ok && !withDesc {
		list = ss.ListIssueSheet
	}
	all, err := list(ctx, tenant)
	if err != nil {
		return err
	}
	tags, err := issueTags(ctx, is, tenant, q, all)
	if err != nil {
		return err
	}
	get := getterOf(all)
	for _, it := range all {
		key := it.Key()
		labels := append([]string{}, it.Labels...)
		_, epic := treeKind(it, get) // epic: (spec 187 D23): the level-1 row above it
		text := []string{key, it.Title}
		if withDesc {
			text = append(text, issueText(it)...)
		}
		add(search.Entity{Name: key + " " + it.Title, Text: text,
			Status: it.Status, Priority: it.Priority, Assignee: it.Assignee, Labels: labels, Me: sq.Viewer,
			Key: key, Epic: epic, Changed: it.UpdatedAt, Tags: tags[it.TaskID]},
			map[string]any{"key": key, "number": it.Number, "title": hl{it.Title, q.HighlightSubstrings(it.Title)},
				"status": it.Status, "priority": it.Priority, "assignee": strPtr(it.Assignee), "labels": labels,
				"task_id": strPtr(it.TaskID), "updated_at": rfc(it.UpdatedAt),
				"paused": it.Status == search.PausedIssueStatus()}) // SPL-7627: on hold
	}
	return nil
}

// issueTags is each issue's workspace tags by its task_id, from the one tag
// table (spec 196 section 8, rdb 0371: an issue's labels are links on its
// discussion's task_id, with any tag set on that discussion): one read, and
// only for a query with a tag: term.
func issueTags(ctx context.Context, is store.Issues, tenant string, q *search.Query, all []store.Issue) (map[string][]string, error) {
	ts, ok := is.(store.TopicTagStore)
	if !ok || !q.HasTag() {
		return nil, nil
	}
	ids := make([]string, 0, len(all))
	for _, it := range all {
		ids = append(ids, it.TaskID)
	}
	links, err := ts.TopicTagLinks(ctx, tenant, ids)
	if err != nil {
		return nil, err
	}
	out := make(map[string][]string, len(links))
	for task, ls := range links {
		for _, l := range ls {
			out[task] = append(out[task], l.Slug)
		}
	}
	return out, nil
}

// searchEventScan bounds how many of the reader's newest events one search
// reads (the log itself is trimmed to HumanEventsKeep rows).
const searchEventScan = 500

// searchOperatorType is one row of the grammar's type table (search-v1 §6).
type searchOperatorType struct {
	Type    search.Type `json:"type"`
	Group   string      `json:"group"`
	Aliases []string    `json:"aliases"`
}

// searchOperatorsBody is the whole grammar-as-data answer. A typed struct, not
// map[string]any, so its json encode neither allocates a map nor boxes values.
type searchOperatorsBody struct {
	Version   string               `json:"version"`
	Types     []searchOperatorType `json:"types"`
	Operators []search.Operator    `json:"operators"`
}

// The grammar is compiled in: search.Types, search.Operators and StatusDoc
// (which reads the fixed store.IssueStatuses list, set once at init) never
// change while the process runs. So the payload is built once, not rebuilt on
// every GET /v1/view/search/operators — the WUI reads it on each search open.
var (
	searchOperatorsOnce sync.Once
	searchOperatorsData searchOperatorsBody
)

func buildSearchOperators() {
	types := make([]searchOperatorType, 0, len(search.Types))
	for _, t := range search.Types {
		types = append(types, searchOperatorType{t, t.Group(), search.Aliases(t)})
	}
	ops := make([]search.Operator, len(search.Operators))
	copy(ops, search.Operators)
	for i := range ops {
		if ops[i].Aliases == nil {
			ops[i].Aliases = []string{}
		}
		if ops[i].Name == search.OpStatus {
			ops[i].Doc = search.StatusDoc()
		}
	}
	searchOperatorsData = searchOperatorsBody{Version: search.Version, Types: types, Operators: ops}
}

// handleSearchOperators is search-v1 §6: the grammar as data.
func (s *Server) handleSearchOperators(w http.ResponseWriter, _ *http.Request, _ store.Tenant) {
	searchOperatorsOnce.Do(buildSearchOperators)
	writeJSON(w, http.StatusOK, searchOperatorsData)
}
