package hub

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Tags on a single message (spec 212 section 5.1, row M1, SPL-9334; the
// store is store/message_tags.go, rdb 0423).
//
//	GET    /v1/messages/{msg_id}/tags         {"tags": [{"slug", "source"}]}
//	POST   /v1/messages/{msg_id}/tags         {"tag": "..."} (source manual)
//	DELETE /v1/messages/{msg_id}/tags/{slug}  a manual tag only
//
// The read door is the message's (spec 212 3.3): a member session, the read
// door of its topic (canReadTopic on messages.task_id) and the door of the
// message itself (messageDoor: a DM inside a topic, a hidden message);
// anyone else gets 404, as for a missing id. A write adds the caller rules
// of a topic tag (topicCaller: a member session, notes.send, billing, never
// a demo visitor). 400 bad_json / bad_tag / too_many_tags, 409 auto_tag for
// a hand DELETE of an automatic tag (rows M2, M2b remove those). A write
// that changed the tags sends the live frame message_tags {tenant_id,
// task_id, msg_id, tags} through fanoutTopic, so only a socket that may read
// the topic gets it.

const messageTagsFrame = "message_tags"

func (s *Server) routeMessageTags(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/messages/{msg_id}/tags", s.handleMessageTagsGet)
	mux.HandleFunc("POST /v1/messages/{msg_id}/tags", s.handleMessageTagAdd)
	mux.HandleFunc("DELETE /v1/messages/{msg_id}/tags/{slug}", s.handleMessageTagRemove)
	mux.HandleFunc("OPTIONS /v1/messages/{msg_id}/tags", s.messageTagsPreflight)
	mux.HandleFunc("OPTIONS /v1/messages/{msg_id}/tags/{slug}", s.messageTagsPreflight)
}

// messageTagsPreflight answers CORS preflight for the three tag routes.
func (s *Server) messageTagsPreflight(w http.ResponseWriter, r *http.Request) {
	if s.allowOrigin(w, r) {
		h := w.Header()
		h.Set("Access-Control-Allow-Methods", "GET, POST, DELETE")
		h.Set("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Locale")
		h.Set("Access-Control-Max-Age", corsMaxAge)
	}
	w.WriteHeader(http.StatusNoContent)
}

// messageTagDoor loads the message and passes its topic's read door and its
// own; false has answered (404 for anything the caller may not read).
func (s *Server) messageTagDoor(w http.ResponseWriter, r *http.Request, tenant, hum string) (store.EditableMessage, bool) {
	id := strings.ToLower(r.PathValue("msg_id"))
	if !uuidRe.MatchString(id) {
		writeErr(w, http.StatusNotFound, "not_found", "no such message")
		return store.EditableMessage{}, false
	}
	m, err := s.o.Store.GetEditable(r.Context(), tenant, id, s.o.Now())
	may := false
	if err == nil {
		may, _, err = s.canReadTopic(r.Context(), tenant, strings.ToLower(m.TaskID), hum)
	}
	switch {
	case errors.Is(err, store.ErrNotFound) || (err == nil && !may):
		writeErr(w, http.StatusNotFound, "not_found", "no such message")
		return m, false
	case err != nil:
		s.o.Log.Error().Err(err).Str("msg_id", id).Msg("message tags door")
		writeErr(w, http.StatusInternalServerError, "internal", "message unavailable")
		return m, false
	}
	return m, s.messageDoor(w, r, tenant, m)
}

// messageTagStore is the store's message tags, or 500.
func (s *Server) messageTagStore(w http.ResponseWriter) (store.MessageTagStore, bool) {
	ms, ok := s.o.Store.(store.MessageTagStore)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "tags not stored")
	}
	return ms, ok
}

// GET /v1/messages/{msg_id}/tags: the message's tags, behind its door.
func (s *Server) handleMessageTagsGet(w http.ResponseWriter, r *http.Request) {
	tenant, hum, ok := s.labelReader(w, r) // a member session; none reads as 404
	if !ok {
		return
	}
	m, ok := s.messageTagDoor(w, r, tenant, hum)
	if !ok {
		return
	}
	ms, ok := s.messageTagStore(w)
	if !ok {
		return
	}
	got, err := ms.MessageTags(r.Context(), tenant, []string{m.MsgID})
	if err != nil {
		s.o.Log.Error().Err(err).Str("msg_id", m.MsgID).Msg("message tags read")
		writeErr(w, http.StatusInternalServerError, "internal", "tags unavailable")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"tags": messageTagsOut(got[strings.ToLower(m.MsgID)])})
}

// messageTagsOut is never null in an answer or a frame.
func messageTagsOut(tags []store.MessageTag) []store.MessageTag {
	if tags == nil {
		return []store.MessageTag{}
	}
	return tags
}

// messageTagReq is one resolved tag write: the caller, the message and the
// tag asked for.
type messageTagReq struct {
	topicPriorityReq
	raw string
}

// messageTagCaller is every check of a write before the tag: the topic tag
// caller rules, then the message's door. false has answered.
func (s *Server) messageTagCaller(w http.ResponseWriter, r *http.Request, q *messageTagReq, what string) bool {
	s.allowOrigin(w, r)
	if !s.topicCaller(w, r, &q.topicPriorityReq, what) {
		return false
	}
	m, ok := s.messageTagDoor(w, r, q.t.ID, q.hum)
	q.card = m
	return ok
}

func (s *Server) handleMessageTagAdd(w http.ResponseWriter, r *http.Request) {
	var q messageTagReq
	if !s.messageTagCaller(w, r, &q, "tagging a message") {
		return
	}
	var in struct {
		Tag *string `json:"tag"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<10)).Decode(&in); err != nil || in.Tag == nil {
		writeErr(w, http.StatusBadRequest, "bad_json", "body must be {\"tag\": \"<tag>\"}")
		return
	}
	q.raw = *in.Tag
	s.messageTagWrite(w, r, q, "added")
}

func (s *Server) handleMessageTagRemove(w http.ResponseWriter, r *http.Request) {
	var q messageTagReq
	if !s.messageTagCaller(w, r, &q, "untagging a message") {
		return
	}
	q.raw = r.PathValue("slug")
	s.messageTagWrite(w, r, q, "removed")
}

// messageTagWrite runs one add (key "added") or remove ("removed"), answers
// it and sends the frame when the message's tags changed.
func (s *Server) messageTagWrite(w http.ResponseWriter, r *http.Request, q messageTagReq, key string) {
	ms, ok := s.messageTagStore(w)
	if !ok {
		return
	}
	at := s.o.Now().UTC()
	wr := store.MessageTagWrite{Tenant: q.t.ID, MsgID: q.card.MsgID, Raw: q.raw, Source: store.TagSourceManual, By: q.from, At: at}
	write := ms.AddMessageTag
	if key == "removed" {
		write = ms.RemoveMessageTag
	}
	ch, err := write(r.Context(), wr)
	if err != nil {
		s.messageTagErr(w, q.card.MsgID, err)
		return
	}
	tags := messageTagsOut(ch.Tags)
	task := strings.ToLower(q.card.TaskID)
	out := map[string]any{"msg_id": ch.MsgID, "task_id": task, "tags": tags, key: ch.Slug, "set_by": q.from, "set_at": rfc(at)}
	s.o.Log.Info().Str("tenant", q.t.ID).Str("msg_id", ch.MsgID).Str("by", q.from).Str(key, ch.Slug).Bool("changed", ch.Changed).Msg("message tags")
	if ch.Changed {
		frame := map[string]any{"tenant_id": q.t.ID, "task_id": task, "msg_id": ch.MsgID, "tags": tags}
		s.fanoutTopic(r.Context(), q.t.ID, q.card, withType(messageTagsFrame, q.card, frame))
	}
	writeJSON(w, http.StatusOK, out)
}

// messageTagErr answers a store refusal of a write: its 4xx, else 500.
func (s *Server) messageTagErr(w http.ResponseWriter, msgID string, err error) {
	switch {
	case errors.Is(err, store.ErrBadTopicTag):
		writeErr(w, http.StatusBadRequest, "bad_tag", "a tag is 1..40 letters, digits, '-', '_' or '.'")
	case errors.Is(err, store.ErrTooManyTopicTags):
		writeErr(w, http.StatusBadRequest, "too_many_tags", "a message has at most 10 tags")
	case errors.Is(err, store.ErrAutoMessageTag):
		writeErr(w, http.StatusConflict, "auto_tag", "an automatic tag goes when its issue key leaves the message")
	case errors.Is(err, store.ErrNotFound), errors.Is(err, store.ErrBadTopicTask):
		writeErr(w, http.StatusNotFound, "not_found", "no such message")
	default:
		s.o.Log.Error().Err(err).Str("msg_id", msgID).Msg("message tags store")
		writeErr(w, http.StatusInternalServerError, "internal", "tags not stored")
	}
}
