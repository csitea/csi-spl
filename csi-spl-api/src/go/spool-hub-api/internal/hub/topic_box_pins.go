package hub

import (
	"errors"
	"net/http"
	"slices"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// A discussion's own box pins (spec 164 section 11.3, row D2; the table and
// store are D1, rdb 0448).
//
//	GET /v1/topics/{task_id}/box-pins                      (the topic's read door)
//	PUT /v1/topics/{task_id}/box-pins {"box_pins": [...]}  (tenant.settings)
//
// A PUT is refused, in this order: a topic that does not exist or that the
// setter cannot read, 404 unknown_topic; no tenant.settings, 403 forbidden; a
// box not pinned to the workspace or revoked, 400 unknown_box; a box outside
// a pinned channel's list, 400 topic_box_outside_channel (owner QD2, msg
// 80ecfc2d: "Only on boxes that are in both lists"). A demo or visitor role
// (no channels.edit) is 403 before any of them. A discussion in a
// default channel may be pinned (QD1). "box_pins": [] clears the pin.
// The readers route by it through boxPinsFor (channels.go, row D3).

func (s *Server) routeTopicBoxPins(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/topics/{task_id}/box-pins", s.handleGetTopicBoxPins)
	mux.HandleFunc("PUT /v1/topics/{task_id}/box-pins", s.handlePutTopicBoxPins)
	mux.HandleFunc("OPTIONS /v1/topics/{task_id}/box-pins", s.channelBoxPinsPreflight)
}

// topicPinsReq is one resolved request: the topic, its channel ("" = none)
// and that channel's pins.
type topicPinsReq struct {
	tenant, hum, task, channel string
	channelPins                []string
}

// effectiveBoxPins is the list a discussion runs on (spec 164 11.1): the
// channel's when the topic has none, the topic's when the channel has none,
// else the boxes in both. nil = any box; empty and not nil = no box, the two
// lists share none, so a reader must not take len 0 as "unpinned".
func effectiveBoxPins(channel, topic []string) []string {
	switch {
	case len(topic) == 0 && len(channel) == 0:
		return nil
	case len(topic) == 0:
		return channel
	case len(channel) == 0:
		return topic
	}
	both := []string{}
	for _, b := range topic {
		if slices.Contains(channel, b) {
			both = append(both, b)
		}
	}
	return both
}

// topicPinsDoor resolves the caller and the topic through its read door. The
// lobby is a container of topics, not one: pinning it would pin #lobby.
// false = it answered.
func (s *Server) topicPinsDoor(w http.ResponseWriter, r *http.Request) (q topicPinsReq, ok bool) {
	s.allowOrigin(w, r)
	w.Header().Set("Cache-Control", "no-store")
	t, hum, ok := s.humanTenant(w, r)
	if !ok {
		return q, false
	}
	if hum == "" && s.o.ViewDoor != ViewDoorOff {
		writeErr(w, http.StatusUnauthorized, "view_door", "a member session is required")
		return q, false
	}
	// As channelDoor: a demo or visitor session is refused every write before
	// anything is looked up (TestDemoRouteWalk, TestVisitorRouteWalk).
	if r.Method != http.MethodGet && !s.permit(w, r, t.ID, hum, rbac.ChannelsEdit) {
		return q, false
	}
	q = topicPinsReq{tenant: t.ID, hum: hum, task: strings.ToLower(r.PathValue("task_id"))}
	may, found := false, false
	var err error
	if uuidRe.MatchString(q.task) && !strings.EqualFold(q.task, s.o.LobbyTaskID) {
		may, found, err = s.canReadTopic(r.Context(), q.tenant, q.task, hum)
	}
	if err != nil {
		s.o.Log.Error().Err(err).Str("task", q.task).Msg("topic box pins door")
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return q, false
	}
	if !found || !may {
		writeErr(w, http.StatusNotFound, "unknown_topic", "no such topic")
		return q, false
	}
	return q, true
}

// topicPinsChannel reads the topic's channel and its pins into q. false = it
// answered.
func (s *Server) topicPinsChannel(w http.ResponseWriter, r *http.Request, q *topicPinsReq) bool {
	var err error
	if q.channel, err = s.o.Store.TopicChannel(r.Context(), q.tenant, q.task); err == nil {
		q.channelPins, err = s.channelBoxPins(r.Context(), q.tenant, q.channel)
	}
	if err != nil {
		s.o.Log.Error().Err(err).Str("task", q.task).Msg("topic box pins channel")
		writeErr(w, http.StatusInternalServerError, "internal", "channel box pins unavailable")
	}
	return err == nil
}

// writeTopicBoxPins answers the stored pins of q's topic; no list is null.
func (s *Server) writeTopicBoxPins(w http.ResponseWriter, r *http.Request, q topicPinsReq) bool {
	boxes, err := s.o.Store.GetTopicBoxPins(r.Context(), q.tenant, q.task)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "topic box pins unavailable")
		return false
	}
	writeJSON(w, http.StatusOK, map[string]any{"task_id": q.task, "channel": q.channel,
		"box_pins": boxList(boxes), "is_pinned": len(boxes) > 0, "channel_box_pins": boxList(q.channelPins),
		"effective": boxList(effectiveBoxPins(q.channelPins, boxes))})
	return true
}

// boxList is boxes as JSON's [], never null.
func boxList(boxes []string) []string {
	if boxes == nil {
		return []string{}
	}
	return boxes
}

func (s *Server) handleGetTopicBoxPins(w http.ResponseWriter, r *http.Request) {
	if q, ok := s.topicPinsDoor(w, r); ok && s.topicPinsChannel(w, r, &q) {
		s.writeTopicBoxPins(w, r, q)
	}
}

func (s *Server) handlePutTopicBoxPins(w http.ResponseWriter, r *http.Request) {
	q, ok := s.topicPinsDoor(w, r)
	if !ok {
		return
	}
	// Read after the door: a topic the caller cannot read is 404, never 403.
	if a, err := s.access(r.Context(), q.hum, q.tenant); q.hum == "" || err != nil || !a.Can(rbac.TenantSettings) {
		writeForbidden(w, rbac.TenantSettings, "your role in this tenant does not grant "+rbac.TenantSettings)
		return
	}
	var body channelBoxPinsBody
	if !decodeMembers(w, r, &body) {
		return
	}
	if body.BoxPins == nil {
		writeErr(w, http.StatusBadRequest, "bad_json", "box_pins is required ([] clears the pin)")
		return
	}
	boxes, ok := s.channelBoxPinList(w, r, q.tenant, *body.BoxPins)
	if !ok || !s.topicPinsChannel(w, r, &q) {
		return
	}
	for _, b := range boxes {
		if len(q.channelPins) > 0 && !slices.Contains(q.channelPins, b) {
			writeErr(w, http.StatusBadRequest, "topic_box_outside_channel", "box "+b+" is not one of the boxes #"+q.channel+" is pinned to")
			return
		}
	}
	switch err := s.o.Store.SetTopicBoxPins(r.Context(), q.tenant, q.task, boxes, q.hum); {
	case errors.Is(err, store.ErrNotFound): // a box was removed since the check above
		writeErr(w, http.StatusBadRequest, "unknown_box", "a box was removed from this workspace")
		return
	case err != nil:
		s.o.Log.Error().Err(err).Str("task", q.task).Msg("topic box pins store")
		writeErr(w, http.StatusInternalServerError, "internal", "topic box pins not stored")
		return
	}
	if s.writeTopicBoxPins(w, r, q) {
		s.o.Log.Info().Str("tenant", q.tenant).Str("task", q.task).Strs("boxes", boxes).Str("by", q.hum).Msg("tenant.topic_box_pins")
	}
}
