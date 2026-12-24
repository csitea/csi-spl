package hub

import (
	"net/http"
	"net/url"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Message reads by tag (spec 212 section 5.1, row M3, SPL-9440; the store is
// store/message_tag_reads.go).
//
//	GET /v1/topics/{task_id}/messages            the topic, as GET /v1/view/topics/{task_id}
//	GET /v1/topics/{task_id}/messages?tag=a,b    its messages carrying ANY of the tags
//	GET /v1/view/messages?tag=a,b                the same across every topic the reader may
//	                                             read, each with topic_title, channel, task_id
//
// Oldest first, paged by after= and limit=, at most 10 tags (tagFilter: 400
// bad_tag, too_many_tags). Both read doors of the tag routes hold
// (message_tags.go): the topic's (canReadTopic, the box owner lock included)
// and the message's (a DM's ends, a hidden message). Across topics they are
// the store's own statement, so nothing left out is counted or named by next.

func (s *Server) routeMessageTagReads(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/view/messages", s.stampedView(s.handleViewMessages))
	mux.HandleFunc("GET /v1/topics/{task_id}/messages", s.viewHandler(s.handleTopicMessages))
	mux.HandleFunc("OPTIONS /v1/topics/{task_id}/messages", s.preflight)
}

// taggedBody is GET /v1/view/messages.
type taggedBody struct {
	Messages []viewMsg `json:"messages"`
	Next     *string   `json:"next"`
}

// tagUnreadable: a tag= of the raw query that net/url drops (a broken percent
// escape, a bare ';'). r.URL.Query() then shows no tag, or the others only,
// and the read would answer more messages than asked for. true has answered
// 400 bad_tag.
func tagUnreadable(w http.ResponseWriter, r *http.Request) bool {
	for _, pair := range strings.Split(r.URL.RawQuery, "&") {
		k, v, _ := strings.Cut(pair, "=")
		if name, err := url.QueryUnescape(k); err != nil || name != "tag" {
			continue
		}
		if _, err := url.QueryUnescape(v); err != nil || strings.Contains(v, ";") {
			writeErr(w, http.StatusBadRequest, "bad_tag", "tag is not valid URL encoding")
			return true
		}
	}
	return false
}

func (s *Server) handleViewMessages(w http.ResponseWriter, r *http.Request, t store.Tenant) {
	if tagUnreadable(w, r) {
		return
	}
	hum, ok := s.readerID(r, t.ID)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "messages unavailable")
		return
	}
	q, mod, ok := s.taggedQuery(w, r, t.ID, "", hum)
	if !ok {
		return
	}
	rows, next, ok := s.taggedPage(w, r, t.ID, q)
	if !ok {
		return
	}
	if msgs, ok := s.taggedMsgs(w, r, t.ID, "", rows, mod); ok {
		writeJSON(w, http.StatusOK, taggedBody{Messages: msgs, Next: next})
	}
}

func (s *Server) handleTopicMessages(w http.ResponseWriter, r *http.Request, t store.Tenant) {
	if tagUnreadable(w, r) {
		return
	}
	if !r.URL.Query().Has("tag") {
		s.handleViewTopic(w, r, t)
		return
	}
	task := r.PathValue("task_id")
	hum, ok := s.topicReader(w, r, t.ID, task)
	if !ok {
		return
	}
	q, mod, ok := s.taggedQuery(w, r, t.ID, task, hum)
	if !ok {
		return
	}
	rows, next, ok := s.taggedPage(w, r, t.ID, q)
	if !ok {
		return
	}
	if len(rows) == 0 && q.AfterAt.IsZero() && task != s.o.LobbyTaskID {
		// "none tagged" is said only of a topic this reader sees a line of;
		// any other answers as its plain read does.
		q.Tags, q.Limit = nil, 1
		seen, _, ok := s.taggedPage(w, r, t.ID, q)
		if !ok {
			return
		}
		if len(seen) == 0 {
			s.emptyTopicAnswer(w, r, t.ID, task, hum)
			return
		}
	}
	if msgs, ok := s.taggedMsgs(w, r, t.ID, task, rows, mod); ok {
		writeJSON(w, http.StatusOK, topicBody{TaskID: task, Messages: msgs, Next: next})
	}
}

// taggedQuery is the store query of a tag read of task ("" = every topic) as
// hum, with hum's moderation view to mark the rows. false has answered.
func (s *Server) taggedQuery(w http.ResponseWriter, r *http.Request, tenant, task, hum string) (store.TaggedMsgQuery, modView, bool) {
	q := store.TaggedMsgQuery{TaskID: task, Reader: hum, Lobby: s.o.LobbyTaskID, Limit: viewLimit(r) + 1, Now: s.o.Now()}
	var ok bool
	if q.Tags, ok = tagFilter(w, r.URL.Query()); !ok {
		return q, modView{}, false
	}
	if len(q.Tags) == 0 {
		writeErr(w, http.StatusBadRequest, "bad_tag", "tag is required: one or more tags, comma separated")
		return q, modView{}, false
	}
	var win store.TopicMsgQuery
	rf := topicWindow(r.URL.Query(), &win)
	if rf == nil && win.Desc {
		rf = &viewRefusal{http.StatusBadRequest, "bad_json", "a tag filter reads oldest first: use after with order=asc"}
	}
	if rf != nil {
		writeErr(w, rf.status, rf.token, rf.detail)
		return q, modView{}, false
	}
	q.AfterAt, q.AfterID = win.AfterAt, win.AfterID
	chans, err := s.readerChannels(r.Context(), tenant, hum)
	var lv lockView
	if err == nil {
		lv, err = s.lockViewFor(r.Context(), tenant, hum)
	}
	var mod modView
	if err == nil {
		mod, err = s.moderation(r.Context(), tenant, hum)
	}
	if err != nil {
		s.taggedErr(w, tenant, err)
		return q, mod, false
	}
	q.ReaderChannels = chans
	for b := range lv.locks {
		q.HideBoxes = append(q.HideBoxes, b)
	}
	for id := range mod.hidden {
		if mod.drops(id) {
			q.HideMsgs = append(q.HideMsgs, id)
		}
	}
	return q, mod, true
}

// taggedPage reads one page and cuts the look-ahead row into the next
// cursor. false has answered.
func (s *Server) taggedPage(w http.ResponseWriter, r *http.Request, tenant string, q store.TaggedMsgQuery) ([]store.TaggedMsg, *string, bool) {
	tr, ok := s.o.Store.(store.TaggedMessageReader)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "messages unavailable")
		return nil, nil, false
	}
	rows, err := tr.ViewTaggedMessages(r.Context(), tenant, q)
	if err != nil {
		s.taggedErr(w, tenant, err)
		return nil, nil, false
	}
	if len(rows) < q.Limit || q.Limit < 2 { // a probe of one row has no next page
		return rows, nil, true
	}
	rows = rows[:q.Limit-1]
	c := encCursor(rows[len(rows)-1].ReceivedAt, rows[len(rows)-1].MsgID)
	return rows, &c, true
}

// taggedMsgs is rows as the view's messages of topic task; across topics
// (task "") each names its place: topic_title, channel ("" = a DM), task_id.
// false has answered.
func (s *Server) taggedMsgs(w http.ResponseWriter, r *http.Request, tenant, task string, rows []store.TaggedMsg, mod modView) ([]viewMsg, bool) {
	ms := make([]store.ViewMsg, len(rows))
	for i := range rows {
		ms[i] = rows[i].ViewMsg
	}
	react, err := s.rowReactions(r.Context(), tenant, ms)
	if err != nil {
		s.taggedErr(w, tenant, err)
		return nil, false
	}
	out := viewMsgsIn(ms, react, task)
	mod.markMsgs(ms, out)
	for i := range out {
		if task == "" {
			title := subject(rows[i].TopicTitle)
			out[i].TopicTitle, out[i].Channel, out[i].TaskID = &title, &rows[i].RowChannel, rows[i].TaskID
		}
	}
	return out, true
}

func (s *Server) taggedErr(w http.ResponseWriter, tenant string, err error) {
	s.o.Log.Error().Err(err).Str("tenant", tenant).Msg("messages by tag")
	writeErr(w, http.StatusInternalServerError, "internal", "messages unavailable")
}
