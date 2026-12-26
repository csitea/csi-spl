package hub

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Pause and resume the agents of a discussion (spec 179 v0.3.0, row B2,
// SPL-6770; the store is row B1, rdb 0297). The owner (HUM-10, prd msg
// 8f7feda6): "Pause all agents on this discussion. No need to stand by".
//
// PUT /v1/topics/{task_id}/pause, optional body {"reason": "<= 500 chars"},
// and DELETE /v1/topics/{task_id}/pause (resume) take the priority PUT's
// doors (topic_priority.go), in this order:
//   - a member session, billing, notes.send; a demo visitor never (403);
//   - the lobby container: 409 lobby_task (pause one of its topics);
//   - the read door: 404 for a topic the caller cannot read;
//   - "Who can archive topics" (mayArchiveByPolicy, the starter being the
//     opening card's author): 403 not_allowed, spec 179 3.1;
//   - an archived topic: 409 topic_archived.
//
// The post in the topic (owner_pause_word.go, layer B1) and a box relay
// (box_topic_pause.go, layer B2) run the same transaction, pauseTopic: the
// store write with its issues (SetTopicPaused), then, only when it changed
// something, one visible notice in the topic (6.2), the topic_paused frame
// to every open view of it (6.1), and the issue frames and comments
// (afterIssueFollow). A repeat is 200 with the stored row and writes none of
// them.

const (
	topicPausedFrame  = "topic_paused"
	topicPausedToken  = "topic_paused"
	topicPauseLobby   = "lobby_task"
	topicPauseBodyMax = 4 << 10
)

// errNoTopicPauses: the store keeps no pauses (a test double).
var errNoTopicPauses = errors.New("hub: the store keeps no topic pauses")

func (s *Server) routeTopicPause(mux *http.ServeMux) {
	mux.HandleFunc("PUT /v1/topics/{task_id}/pause", s.handleTopicPause)
	mux.HandleFunc("DELETE /v1/topics/{task_id}/pause", s.handleTopicPause)
	mux.HandleFunc("OPTIONS /v1/topics/{task_id}/pause", s.topicPreflight)
}

// topicPauseDo is one pause or resume: the workspace, the topic and its
// opening card (the fanout's audience), who (a HUM-<n>) and why.
type topicPauseDo struct {
	tenant string
	task   string
	card   store.EditableMessage
	by     string
	reason string
	paused bool
}

func (s *Server) handleTopicPause(w http.ResponseWriter, r *http.Request) {
	s.allowOrigin(w, r)
	var q topicPriorityReq
	ok := s.topicCaller(w, r, &q, "pausing a topic's agents") && s.pauseLobbyDoor(w, r) &&
		s.priorityDoor(w, r, &q) && s.pauseAllowed(w, r, q) && s.topicOpenDoor(w, r, q.t.ID, q.task, q.card.MsgID)
	if !ok {
		return
	}
	d := topicPauseDo{tenant: q.t.ID, task: q.task, card: q.card, by: q.from, paused: r.Method == http.MethodPut}
	if d.paused {
		if d.reason, ok = pauseReasonBody(w, r); !ok {
			return
		}
	}
	out, err := s.pauseTopic(r.Context(), d)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task", q.task).Msg("topic pause store")
		writeErr(w, http.StatusInternalServerError, "internal", "pause not stored")
		return
	}
	writeJSON(w, http.StatusOK, out)
}

// pauseLobbyDoor refuses the lobby, a container of many topics. false has
// answered 409.
func (s *Server) pauseLobbyDoor(w http.ResponseWriter, r *http.Request) bool {
	if s.o.LobbyTaskID != "" && strings.EqualFold(r.PathValue("task_id"), s.o.LobbyTaskID) {
		writeErr(w, http.StatusConflict, topicPauseLobby, "pause an individual topic, not the lobby container")
		return false
	}
	return true
}

// pauseAllowed is priorityAllowed's rule with the pause's words. false has
// answered 403.
func (s *Server) pauseAllowed(w http.ResponseWriter, r *http.Request, q topicPriorityReq) bool {
	if !s.mayPauseTopic(r.Context(), q.t, q.hum, q.from, q.card) {
		writeErr(w, http.StatusForbidden, "not_allowed", "this workspace does not let you pause or resume this topic's agents")
		return false
	}
	return true
}

// mayPauseTopic is "Who can archive topics" for hum (v:1 id from) on the
// topic whose opening card is card (spec 179 3.1): every door asks it.
func (s *Server) mayPauseTopic(ctx context.Context, t store.Tenant, hum, from string, card store.EditableMessage) bool {
	change := s.mayChangeTopic(ctx, t.ID, hum, from, card.FromID)
	return s.mayArchiveByPolicy(ctx, t.ID, hum, s.archivePolicy(t), change)
}

// pauseReasonBody reads the optional {"reason": "..."}; an empty body is no
// reason. false has answered 400.
func pauseReasonBody(w http.ResponseWriter, r *http.Request) (string, bool) {
	var in struct {
		Reason string `json:"reason"`
	}
	err := json.NewDecoder(http.MaxBytesReader(w, r.Body, topicPauseBodyMax)).Decode(&in)
	if (err != nil && !errors.Is(err, io.EOF)) || len([]rune(in.Reason)) > store.TopicPauseReasonMax {
		writeErr(w, http.StatusBadRequest, "bad_json", "body must be {} or {\"reason\": \"<at most 500 characters>\"}")
		return "", false
	}
	return in.Reason, true
}

// pauseTopic stores d and, when that changed anything, tells the topic, its
// open views and its issues. It answers the route's body.
func (s *Server) pauseTopic(ctx context.Context, d topicPauseDo) (map[string]any, error) {
	ps, ok := s.o.Store.(store.TopicPauseStore)
	if !ok {
		return nil, errNoTopicPauses
	}
	now := s.o.Now().UTC()
	st, err := ps.SetTopicPaused(ctx, d.tenant, d.task, d.by, d.reason, now, d.paused)
	if err != nil {
		return nil, err
	}
	out := topicPausedBody(d.task, st.Pause)
	if !st.Changed {
		return out, nil
	}
	s.pauseTopicAsks(ctx, ps, d.task, now, d.paused)
	s.pauseTopicLanes(ctx, ps, d.tenant, d.task, d.paused)
	s.o.Log.Info().Str("tenant", d.tenant).Str("task", d.task).Str("by", d.by).Bool("paused", d.paused).
		Int("issues", len(st.Followed)).Msg("topic pause")
	if err := s.postPauseNotice(ctx, d, now); err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", d.tenant).Str("task", d.task).Msg("topic pause: notice")
	}
	frame := withType(topicPausedFrame, d.card, out)
	if !d.paused {
		frame["resumed_by"], frame["resumed_at"] = d.by, rfc(now)
	}
	s.fanoutTopic(ctx, d.tenant, d.card, frame)
	s.afterIssueFollow(ctx, d.tenant, d.by, st.Followed)
	return out, nil
}

// topicPausedBody is {task_id, paused} plus, while paused, who, when and why
// (spec 179 6.1).
func topicPausedBody(task string, p store.TopicPause) map[string]any {
	out := map[string]any{"task_id": task, "paused": p.Paused()}
	if p.Paused() {
		out["paused_at"], out["paused_by"], out["pause_reason"] = rfc(p.PausedAt), p.PausedBy, p.Reason
	}
	return out
}

// pauseNoticeText is the visible post of spec 179 6.2.
func pauseNoticeText(d topicPauseDo, at time.Time) string {
	when := at.UTC().Format("2006-01-02 15:04") + " UTC"
	if !d.paused {
		return fmt.Sprintf("Agents resumed on this discussion by @%s (%s).", d.by, when)
	}
	why := ""
	if d.reason != "" {
		why = " — " + d.reason
	}
	return fmt.Sprintf("Agents paused on this discussion by @%s (%s)%s. Running agents stop cleanly and open issues move to on-hold.", d.by, when, why)
}

// postPauseNotice stores the notice as the acting person's reply in the
// topic, as a browser send with no agent fan-out stores it: from box-wui,
// the unsigned envelope, in the card's channel (channelMovePersonPost's
// shape). Its id is the transition's, so a retry stores it once.
func (s *Server) postPauseNotice(ctx context.Context, d topicPauseDo, at time.Time) error {
	op := "pause"
	if !d.paused {
		op = "resume"
	}
	id := uid.FromSeed("spool-topic-pause:" + d.tenant + ":" + d.task + ":" + op + ":" + at.Format(time.RFC3339Nano))
	return s.postTopicNotice(ctx, d, id, pauseNoticeText(d, at), at)
}

// postTopicNotice stores body as message id by d.by in d's topic.
func (s *Server) postTopicNotice(ctx context.Context, d topicPauseDo, id, body string, at time.Time) error {
	m := &msg.Message{V: s.writeVersion(), MsgID: id, TaskID: d.task, TS: at.Format(time.RFC3339),
		From: d.by, To: BroadcastID, Kind: "note", Body: body, Files: []msg.Attachment{}}
	if err := m.Validate(); err != nil {
		return err
	}
	inner, err := msg.Canonical(m)
	if err != nil {
		return err
	}
	env := &wire.Envelope{FromBox: WUIBox, ToBox: WUIBox, Channel: d.card.Channel, Msg: inner}
	_, err = s.commitRow(ctx, d.tenant, env, m, 0)
	return err
}

// topicPauseStamp sets one topic read's pause: fused = the page's batch read
// the door (Postgres), and p is its pause, no round trip of its own; else it
// is read here. false has answered 500.
func (s *Server) topicPauseStamp(w http.ResponseWriter, r *http.Request, tenant string, fused bool, p store.TopicPause, body *topicBody) bool {
	if ps, ok := s.o.Store.(store.TopicPauseStore); ok && !fused {
		var err error
		if p, _, err = ps.AnyTopicPaused(r.Context(), tenant, body.TaskID); err != nil {
			s.o.Log.Error().Err(err).Str("task", body.TaskID).Msg("topic pause")
			writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
			return false
		}
	}
	f := pauseFields(p)
	body.Paused, body.PausedAt, body.PausedBy, body.PauseReason = &f.Paused, f.PausedAt, f.PausedBy, f.PauseReason
	return true
}

// pauseBeforeArchive lifts the pause of card's topic before by archives it
// (spec 179 7.2): the resume puts each held issue back first (wip as todo,
// as any resume), so the archive closes it from that status and an
// unarchive reopens it there, never leaving it stuck onhold. The archive's
// own follow comments on the issues; the open views get topic_paused false.
func (s *Server) pauseBeforeArchive(ctx context.Context, tenant string, card store.EditableMessage, by string) {
	ps, ok := s.o.Store.(store.TopicPauseStore)
	task := strings.ToLower(card.TaskID)
	if !ok || !uuidRe.MatchString(task) || strings.EqualFold(task, s.o.LobbyTaskID) {
		return
	}
	if _, paused, err := ps.AnyTopicPaused(ctx, tenant, task); err != nil || !paused {
		return
	}
	now := s.o.Now().UTC()
	st, err := ps.SetTopicPaused(ctx, tenant, task, by, "", now, false)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Str("task", task).Msg("archive: pause not lifted")
		return
	}
	// its asks stay out of the queue: the archive keeps them paused (archiveTopicAsks)
	s.pauseTopicLanes(ctx, ps, tenant, task, false) // its lanes are live again, for lane_op archived to release
	s.o.Log.Info().Str("tenant", tenant).Str("task", task).Str("by", by).Int("issues", len(st.Followed)).Msg("archive lifts topic pause")
	frame := withType(topicPausedFrame, card, map[string]any{"task_id": task, "paused": false, "resumed_by": by, "resumed_at": rfc(now)})
	s.fanoutTopic(ctx, tenant, card, frame)
}

// archiveTopicAsks: an archived topic's queued spawn asks leave the queue at
// once (state paused), and its unarchive queues them all over by priority,
// unless the topic still reads paused (spec 179 5.2 row 9; SPL-7075,
// CSI-144: "the selected lane MUST NOT be in the queued as the discussion
// has been archived"). A row whose issue has another live discussion goes
// there first, and a note by by names both kinds (relinkArchivedAsks).
// Called after the archive write took.
func (s *Server) archiveTopicAsks(ctx context.Context, tenant string, card store.EditableMessage, by string, archive bool) {
	ps, ok := s.o.Store.(store.TopicPauseStore)
	task := strings.ToLower(card.TaskID)
	if !ok || !uuidRe.MatchString(task) || strings.EqualFold(task, s.o.LobbyTaskID) {
		return
	}
	at := s.o.Now().UTC()
	if archive {
		note := s.relinkArchivedAsks(ctx, tenant, task)
		s.pauseTopicAsks(ctx, ps, task, at, true)
		s.postQueueNote(ctx, tenant, card, by, note, at)
		return
	}
	if _, paused, err := ps.AnyTopicPaused(ctx, tenant, task); err == nil && !paused {
		s.pauseTopicAsks(ctx, ps, task, at, false)
	}
}

func (s *Server) pauseTopicAsks(ctx context.Context, ps store.TopicPauseStore, task string, at time.Time, paused bool) {
	op, err := s.operatorTenant(ctx)
	if err != nil || op == "" {
		return
	}
	n, err := ps.PauseTopicAsks(ctx, op, task, at, paused)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("task", task).Bool("paused", paused).Msg("topic pause: asks")
		return
	}
	if n > 0 {
		s.o.Log.Info().Str("task", task).Bool("paused", paused).Int("asks", n).Msg("topic pause: asks")
	}
}
