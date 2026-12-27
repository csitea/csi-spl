package hub

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Free up resources and Close lane on a discussion (spec 186 section 7.1.9,
// SPL-7064; the store is rdb 0356). The owner (HUM-10, t1 9eef3919, msg
// 2f513dab): "there should be also an explicit - free-up resources, which
// basiclly means that wheterver there is an opened agent it will be
// prompted to stop and save the discussino, but exit immediately and if he
// is not within a reasonable time - killed".
//
// PUT /v1/topics/{task_id}/free, body {} or {"scope": "all" | "lanes"}
// (default all), takes the pause's doors (topic_pause.go), in this order:
//   - a member session, billing, notes.send; a demo visitor never (403);
//   - the lobby container: 409 lobby_task;
//   - the read door: 404 for a topic the caller cannot read;
//   - "Who can archive topics": 403 not_allowed;
//   - an archived topic: 409 topic_archived;
//   - a paused topic: 409 topic_paused (the pause frees its agents already).
//
// It stores the request (a repeat is a new one, a fresh window) and posts
// one notice in the topic. The hub frees nothing itself: lane_op paused
// (box_lane_paused.go) answers the live lanes of a topic with a request
// younger than topicFreeWindow, and the box action do_spl_paused_seats_free
// tells each one to save and exit, and closes it after its drain.

const (
	topicFreeBodyMax = 1 << 10
	// topicFreeWindow is how long a request frees: twice the box's drain
	// backstop (PAUSED_DRAIN_MAX_MIN, 15 min), so a lane is closed by it,
	// and a lane placed on the topic later is never touched by an old one.
	topicFreeWindow = 30 * time.Minute
)

// errNoTopicFrees: the store keeps no free-up requests (a test double).
var errNoTopicFrees = errors.New("hub: the store keeps no free-up requests")

func (s *Server) routeTopicFree(mux *http.ServeMux) {
	mux.HandleFunc("PUT /v1/topics/{task_id}/free", s.handleTopicFree)
	mux.HandleFunc("OPTIONS /v1/topics/{task_id}/free", s.topicPreflight)
}

func (s *Server) handleTopicFree(w http.ResponseWriter, r *http.Request) {
	s.allowOrigin(w, r)
	var q topicPriorityReq
	ok := s.topicCaller(w, r, &q, "freeing a topic's agents") && s.pauseLobbyDoor(w, r) &&
		s.priorityDoor(w, r, &q) && s.freeAllowed(w, r, q) && s.topicOpenDoor(w, r, q.t.ID, q.task, q.card.MsgID) &&
		s.freeNotPausedDoor(w, r, q)
	if !ok {
		return
	}
	scope, ok := freeScopeBody(w, r)
	if !ok {
		return
	}
	out, err := s.freeTopic(r.Context(), q, scope, "")
	if err != nil {
		s.o.Log.Error().Err(err).Str("task", q.task).Msg("topic free store")
		writeErr(w, http.StatusInternalServerError, "internal", "free-up request not stored")
		return
	}
	writeJSON(w, http.StatusOK, out)
}

// freeAllowed is the pause's rule ("Who can archive topics") with the free
// words. false has answered 403.
func (s *Server) freeAllowed(w http.ResponseWriter, r *http.Request, q topicPriorityReq) bool {
	if !s.mayPauseTopic(r.Context(), q.t, q.hum, q.from, q.card) {
		writeErr(w, http.StatusForbidden, "not_allowed", "this workspace does not let you free this topic's agents")
		return false
	}
	return true
}

// freeNotPausedDoor refuses a paused topic: its pause frees its agents and
// a Resume restarts them, which a free-up must not undo. false has answered
// 409 (or 500).
func (s *Server) freeNotPausedDoor(w http.ResponseWriter, r *http.Request, q topicPriorityReq) bool {
	ps, ok := s.o.Store.(store.TopicPauseStore)
	if !ok {
		return true
	}
	_, paused, err := ps.AnyTopicPaused(r.Context(), q.t.ID, q.task)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task", q.task).Msg("topic free: pause read")
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return false
	}
	if paused {
		writeErr(w, http.StatusConflict, topicPausedToken, "this topic is paused: its agents are freed already; resume it first")
		return false
	}
	return true
}

// freeScopeBody reads {} or {"scope": "all" | "lanes"}; an empty body is
// all. false has answered 400.
func freeScopeBody(w http.ResponseWriter, r *http.Request) (string, bool) {
	var in struct {
		Scope string `json:"scope"`
	}
	err := json.NewDecoder(http.MaxBytesReader(w, r.Body, topicFreeBodyMax)).Decode(&in)
	if in.Scope == "" {
		in.Scope = store.TopicFreeAll
	}
	if (err != nil && !errors.Is(err, io.EOF)) || (in.Scope != store.TopicFreeAll && in.Scope != store.TopicFreeLanes) {
		writeErr(w, http.StatusBadRequest, "bad_json", `body must be {} or {"scope": "all" | "lanes"}`)
		return "", false
	}
	return in.Scope, true
}

// freeTopic stores the request and posts its notice; act names what asked
// for it: "" (Free up / Close lane), topicActClose or topicActDiscard
// (topic_close.go), which words the notice. It answers the route's body.
func (s *Server) freeTopic(ctx context.Context, q topicPriorityReq, scope, act string) (map[string]any, error) {
	fs, ok := s.o.Store.(store.TopicFreeStore)
	if !ok {
		return nil, errNoTopicFrees
	}
	now := s.o.Now().UTC()
	f, err := fs.SetTopicFree(ctx, q.t.ID, q.task, scope, q.from, now)
	if err != nil {
		return nil, err
	}
	s.o.Log.Info().Str("tenant", q.t.ID).Str("task", q.task).Str("by", q.from).Str("scope", scope).Msg("topic free")
	if err := s.postFreeNotice(ctx, q, f, act); err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", q.t.ID).Str("task", q.task).Msg("topic free: notice")
	}
	return map[string]any{"task_id": f.TaskID, "scope": f.Scope, "requested_at": rfc(f.RequestedAt), "requested_by": f.RequestedBy}, nil
}

// freeNoticeText is the visible post of a free-up request.
func freeNoticeText(f store.TopicFree, act string) string {
	when := f.RequestedAt.UTC().Format("2006-01-02 15:04") + " UTC"
	what := "Resources of this discussion freed"
	switch {
	case act == topicActClose:
		what = "Discussion closed (archived)"
	case act == topicActDiscard:
		what = "Discussion discarded (its open and queued spawn requests declined, archived)"
	case f.Scope == store.TopicFreeLanes:
		what = "Lanes of this discussion closed"
	}
	return fmt.Sprintf("%s by @%s (%s). Running agents save their work and stop; one still running after 15 minutes is closed. Nothing restarts them.", what, f.RequestedBy, when)
}

// postFreeNotice stores the notice as the acting person's reply in the
// topic, as postPauseNotice does. Its id is the request's, so a retry
// stores it once.
func (s *Server) postFreeNotice(ctx context.Context, q topicPriorityReq, f store.TopicFree, act string) error {
	at := f.RequestedAt
	id := uid.FromSeed("spool-topic-free:" + q.t.ID + ":" + q.task + ":" + f.Scope + act + ":" + at.UTC().Format(time.RFC3339Nano))
	m := &msg.Message{V: s.writeVersion(), MsgID: id, TaskID: q.task, TS: at.UTC().Format(time.RFC3339),
		From: q.from, To: BroadcastID, Kind: "note", Body: freeNoticeText(f, act), Files: []msg.Attachment{}}
	if err := m.Validate(); err != nil {
		return err
	}
	inner, err := msg.Canonical(m)
	if err != nil {
		return err
	}
	env := &wire.Envelope{FromBox: WUIBox, ToBox: WUIBox, Channel: q.card.Channel, Msg: inner}
	_, err = s.commitRow(ctx, q.t.ID, env, m, 0)
	return err
}
