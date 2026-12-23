package hub

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Move a topic to another channel and a message to another topic (SPL-1024,
// specs/045 contracts/move-v1.md).
//
// The owner, 2026-09-27: "a starter of a topic should be able to just drag it
// to a different channel, provided he has access to this channel", and
// "thread level msgs / cards should be draggable to a different topic". Who
// may is 041's rule (the author, the tenant owner, an admin); the target must
// be a channel the mover may post in. An agent's reply is wider (owner, t1
// ffc3b83c: "the humans should be able to move the bots msgs to a desired
// topic"): any member who reaches it may move it to another topic, or promote
// it; a human's reply, a topic and a merge keep 041's rule. An agent's DM
// message moves too, out of the DM into a channel topic, by the human it was
// sent to (and back home, the undo); a person's DM message never moves. These are the
// member-session browser routes; an agent moves a topic over its box socket
// (box_move.go), through the same storeTopicMove, and a message
// (box_message_move.go), through the same storeMessageMove.

const (
	topicMovedFrame   = "topic_moved"
	messageMovedFrame = "message_moved"
)

// moveRequest is the POST body: exactly one target.
type moveRequest struct {
	ToChannel string `json:"to_channel,omitempty"`
	ToTask    string `json:"to_task,omitempty"`
}

// moveRow is one resolved request on a row (contract §1 checks 1-6).
type moveRow struct {
	card    topicCard // t, from, m, st; may = the §3.4 author / owner / admin rule
	hum     string
	lobby   bool // the row is on the lobby task
	isCard  bool // the row opens its task (a topic's card)
	byAgent bool // the row's author is an agent (spec 061 id), not a person
	dmOut   bool // an agent's DM message to this caller: it may leave the DM
	refusal string
}

// resolveMove runs contract §1 checks 1-6 and works out check 7 for both
// kinds of move. ok=false means it answered.
func (s *Server) resolveMove(w http.ResponseWriter, r *http.Request, mutate bool) (moveRow, bool) {
	var mr moveRow
	t, hum, ok := s.humanTenant(w, r)
	if !ok {
		return mr, false
	}
	from, ok := s.editorID(r, t.ID)
	if !ok || hum == "" {
		writeForbidden(w, rbac.NotesSend, "moving a topic or a message needs a signed-in member session")
		return mr, false
	}
	perm := rbac.TopicsRead
	if mutate {
		if !billing.AllowsWrite(t.BillingStatus) {
			writeUnpaid(w)
			return mr, false
		}
		perm = rbac.NotesSend
	}
	if !s.permit(w, r, t.ID, hum, perm) {
		return mr, false
	}
	if mutate && !s.permit(w, r, t.ID, hum, rbac.TopicsManage) { // specs/077 G3
		return mr, false
	}
	id := strings.ToLower(r.PathValue("msg_id"))
	if !uuidRe.MatchString(id) {
		writeErr(w, http.StatusBadRequest, "bad_json", "msg_id must be a UUID")
		return mr, false
	}
	now := s.o.Now()
	m, err := s.o.Store.GetEditable(r.Context(), t.ID, id, now)
	var st store.CardState
	if err == nil {
		st, err = s.o.Store.CardState(r.Context(), t.ID, id, now)
	}
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "not_found", "no such message")
		return mr, false
	case err != nil:
		s.o.Log.Error().Err(err).Str("msg_id", id).Msg("move lookup")
		writeErr(w, http.StatusInternalServerError, "internal", "message unavailable")
		return mr, false
	}
	if !s.messageDoor(w, r, t.ID, m) {
		return mr, false
	}
	mr.card = topicCard{t: t, from: from, m: m, st: st, ownTask: m.TaskID}
	mr.hum = hum
	mr.lobby = s.o.LobbyTaskID != "" && m.TaskID == s.o.LobbyTaskID
	mr.isCard = st.IsParent == 1 && st.FirstOfTask && !mr.lobby
	mr.card.may = s.mayChangeTopic(r.Context(), t.ID, hum, from, m.FromID)
	mr.byAgent = agentid.IsAgent(m.FromID)
	mr.dmOut = m.Channel == "" && mr.byAgent && from != "" && from == m.ToID
	switch {
	case mr.lobby:
		mr.refusal = "lobby"
	case m.Channel == "":
		mr.refusal = "not_in_channel"
	case st.IssueTopic:
		mr.refusal = "issue_topic"
	}
	return mr, true
}

var moveRefusals = map[string]string{
	"lobby":          "the lobby is one shared topic: nothing moves into or out of it",
	"not_in_channel": "only a channel's topics and messages move; a direct message stays where it is",
	"issue_topic":    "an issue's discussion stays with its issue",
	"not_a_card":     "only a topic's opening card moves a topic to another channel",
	"is_card":        "a topic's opening card moves with its whole topic: move the topic to another channel instead",
	"same_place":     "it is already there",
	"cycle":          "a message cannot move into its own thread",
}

// mayReply is who may move or promote a reply: 041's rule, or anyone at all
// when an agent wrote it (the read door and topics.manage already ran).
func (mr moveRow) mayReply() bool { return mr.card.may || mr.byAgent }

// replyRefusal is mr.refusal for a message move: an agent's DM message to the
// caller (dmOut) is not refused as not_in_channel - it may go to a channel
// topic. A promote and a topic move keep mr.refusal.
func (mr moveRow) replyRefusal() string {
	if mr.refusal == "not_in_channel" && mr.dmOut {
		return ""
	}
	return mr.refusal
}

// dmHome reports whether task is the DM an agent's message was moved out of,
// asked by the human it was sent to: the undo of a dmOut move.
func (mr moveRow) dmHome(task string) bool {
	mv := mr.card.m.Move
	return mr.byAgent && mv.Moved() && mv.FromChannel == "" && mv.FromTask == task &&
		mr.card.from != "" && mr.card.from == mr.card.m.ToID
}

func writeRefusal(w http.ResponseWriter, token string) {
	writeErr(w, http.StatusConflict, token, moveRefusals[token])
}

// postableChannel is the target door (spec 045 §3.4): the channel exists, is
// not deleted or reserved, and the caller may read it - the rdb 0028 answer
// for a members-only channel they are not in is the same 404 as a missing
// one. ok=false means it answered.
func (s *Server) postableChannel(w http.ResponseWriter, ctx context.Context, tenant, channel, hum string) bool {
	if ie := s.targetChannel(ctx, tenant, channel, func() (bool, error) {
		return s.canReadChannel(ctx, tenant, channel, hum)
	}); ie != nil {
		writeErr(w, ie.status, ie.token, ie.detail)
		return false
	}
	return true
}

// targetChannel is the target door for both movers: the channel exists, is
// not deleted or reserved, and may says the mover may post in it (a member's
// read door, or an agent's channel membership). Every no is unknown_channel.
func (s *Server) targetChannel(ctx context.Context, tenant, channel string, may func() (bool, error)) *issueErr {
	missing := &issueErr{http.StatusNotFound, "unknown_channel", "no channel " + channel + " in this tenant"}
	if channel == store.ChannelIssues { // SPL-9231: #issues is listed now, so say why
		return &issueErr{http.StatusConflict, tokenIssueTopicNeedsIssue, detailIssueTopicNeedsIssue}
	}
	if !store.ValidChannelID(channel) || channel == store.ChannelTasks {
		return missing
	}
	known, err := s.o.Store.ChannelKnown(ctx, tenant, channel)
	if err == nil && known {
		known, err = may()
	}
	switch {
	case err != nil:
		s.o.Log.Error().Err(err).Str("channel", channel).Msg("move target channel")
		return &issueErr{http.StatusInternalServerError, "internal", "channel lookup failed"}
	case !known:
		return missing
	}
	return nil
}

// POST /v1/messages/{msg_id}/move (contract §2, §3).
func (s *Server) handleMove(w http.ResponseWriter, r *http.Request) {
	s.allowOrigin(w, r)
	mr, ok := s.resolveMove(w, r, true)
	if !ok {
		return
	}
	var body moveRequest
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<10))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&body); err != nil || (body.ToChannel == "") == (body.ToTask == "") {
		writeErr(w, http.StatusBadRequest, "bad_json", "body must be {to_channel} or {to_task}")
		return
	}
	if body.ToChannel != "" {
		s.moveTopic(w, r, mr, store.NormalizeChannel(strings.ToLower(strings.TrimPrefix(body.ToChannel, "#"))))
		return
	}
	s.moveMessage(w, r, mr, strings.ToLower(body.ToTask))
}

// moveTopic is contract §2: the card's whole topic to channel ch.
func (s *Server) moveTopic(w http.ResponseWriter, r *http.Request, mr moveRow, ch string) {
	c := mr.card
	switch {
	case mr.refusal != "":
		writeRefusal(w, mr.refusal)
		return
	case !mr.isCard:
		writeRefusal(w, "not_a_card")
		return
	case !c.may:
		writeErr(w, http.StatusForbidden, "not_allowed", "only the author, the tenant owner or an admin may move this topic")
		return
	case ch == store.ChannelLobby:
		writeRefusal(w, "lobby")
		return
	case ch == c.m.Channel:
		writeRefusal(w, "same_place")
		return
	}
	if !s.postableChannel(w, r.Context(), c.t.ID, ch, mr.hum) {
		return
	}
	out, ie := s.storeTopicMove(r.Context(), c.t.ID, c.m, ch, c.from, "")
	if ie != nil {
		writeErr(w, ie.status, ie.token, ie.detail)
		return
	}
	writeJSON(w, http.StatusOK, out)
}

// storeTopicMove is the write every topic move shares, the browser's and an
// agent's: the store move, the log line, the answer and the topic_moved
// frame. by is the mover (moved_by); actingFor the HUM-* an agent acts for
// ("" = none), logged beside it.
func (s *Server) storeTopicMove(ctx context.Context, tenant string, m store.EditableMessage, ch, by, actingFor string) (map[string]any, *issueErr) {
	now := s.o.Now().UTC().Truncate(time.Second)
	res, err := s.o.Store.MoveTopic(ctx, tenant, m.MsgID, m.TaskID, ch, by, now)
	if ie := s.moveStoreErr(err, m.MsgID); ie != nil {
		return nil, ie
	}
	ev := s.o.Log.Info().Str("tenant", tenant).Str("msg_id", m.MsgID).Str("by", by).Str("from_channel", m.Channel).
		Str("channel", ch).Int("rows", len(res.MsgIDs))
	if actingFor != "" {
		ev = ev.Str("acting_for", actingFor)
	}
	ev.Msg("topic moved")
	out := map[string]any{"kind": "topic", "msg_id": m.MsgID, "task_id": m.TaskID, "channel": ch,
		"from_channel": m.Channel, "moved": res.Moved, "moved_by": by, "moved_at": rfc(now),
		"msg_ids": res.MsgIDs, "undo": map[string]string{"to_channel": m.Channel}}
	to := m
	to.Channel = ch
	s.fanoutMove(ctx, tenant, m, to, moveFrame(topicMovedFrame, out))
	return out, nil
}

// moveMessage is contract §3: a reply (and its thread) into topic task.
func (s *Server) moveMessage(w http.ResponseWriter, r *http.Request, mr moveRow, task string) {
	c := mr.card
	switch {
	case !uuidRe.MatchString(task):
		writeErr(w, http.StatusBadRequest, "bad_json", "to_task must be a UUID")
		return
	case mr.replyRefusal() != "":
		writeRefusal(w, mr.replyRefusal())
		return
	case mr.isCard:
		writeRefusal(w, "is_card")
		return
	case !mr.mayReply():
		writeErr(w, http.StatusForbidden, "not_allowed", "only the author, the tenant owner or an admin may move a person's message")
		return
	case task == c.m.TaskID:
		writeRefusal(w, "same_place")
		return
	case s.o.LobbyTaskID != "" && task == s.o.LobbyTaskID:
		writeRefusal(w, "lobby")
		return
	}
	if !s.topicOpenDoor(w, r, c.t.ID, task) { // SPL-4954
		return
	}
	now := s.o.Now()
	var card store.TaskCard
	var ok bool
	if mr.dmHome(task) {
		card, ok = s.dmHomeTarget(w, r, mr, task, now)
	} else {
		card, ok = s.moveTarget(w, r, mr, task, now, "move")
	}
	if !ok {
		return
	}
	out, ie := s.storeMessageMove(r.Context(), c.t.ID, c.m, task, card, c.from, "")
	if ie != nil {
		writeErr(w, ie.status, ie.token, ie.detail)
		return
	}
	writeJSON(w, http.StatusOK, out)
	s.moveNotice(r.Context(), c.t.ID, c.m, task, card.Channel, c.from)
}

// storeMessageMove is the write every message move shares, the browser's and
// an agent's (box_message_move.go): the store move under the target's card,
// the log line, the answer and the message_moved frame. by is the mover
// (moved_by); actingFor the HUM-* an agent acts for ("" = none), logged
// beside it. The caller sends the move notice after its answer.
func (s *Server) storeMessageMove(ctx context.Context, tenant string, m store.EditableMessage, task string, card store.TaskCard, by, actingFor string) (map[string]any, *issueErr) {
	at := s.o.Now().UTC().Truncate(time.Second)
	res, err := s.o.Store.MoveMessage(ctx, tenant, store.MoveMessageReq{MsgID: m.MsgID, ToTask: task,
		ToChannel: card.Channel, By: by, At: at, NotBefore: card.ReceivedAt.Add(time.Millisecond)})
	if errors.Is(err, store.ErrMoveCycle) {
		return nil, &issueErr{http.StatusConflict, "cycle", moveRefusals["cycle"]}
	}
	if ie := s.moveStoreErr(err, m.MsgID); ie != nil {
		return nil, ie
	}
	ev := s.o.Log.Info().Str("tenant", tenant).Str("msg_id", m.MsgID).Str("by", by).Str("from_task", m.TaskID).
		Str("task_id", task).Int("rows", len(res.MsgIDs))
	if actingFor != "" {
		ev = ev.Str("acting_for", actingFor)
	}
	ev.Msg("message moved")
	out := map[string]any{"kind": "message", "msg_id": m.MsgID, "task_id": task, "from_task": m.TaskID,
		"channel": card.Channel, "from_channel": m.Channel, "moved": res.Moved, "moved_by": by,
		"moved_at": rfc(at), "received_at": rfc(res.ReceivedAt), "msg_ids": res.MsgIDs,
		"undo": map[string]string{"to_task": m.TaskID}}
	to := m
	to.Channel, to.TaskID = card.Channel, task
	s.fanoutMove(ctx, tenant, m, to, moveFrame(messageMovedFrame, out))
	return out, nil
}

// moveStored answers a store error; ok=true when there was none.
func (s *Server) moveStored(w http.ResponseWriter, err error, msgID string) bool {
	if ie := s.moveStoreErr(err, msgID); ie != nil {
		writeErr(w, ie.status, ie.token, ie.detail)
		return false
	}
	return true
}

// moveStoreErr is a move store error as an answer; nil when there was none.
func (s *Server) moveStoreErr(err error, msgID string) *issueErr {
	switch {
	case err == nil:
		return nil
	case errors.Is(err, store.ErrNotFound):
		return &issueErr{http.StatusNotFound, "not_found", "no such message"}
	case errors.Is(err, store.ErrConflict):
		return &issueErr{http.StatusConflict, "too_deep", "this topic nests deeper than a move will walk"}
	default:
		s.o.Log.Error().Err(err).Str("msg_id", msgID).Msg("move store")
		return &issueErr{http.StatusInternalServerError, "internal", "move not stored"}
	}
}

// moveFrame is the answer as a frame: the type added, undo and kind left out.
// The move, merge and promote answers all go through it.
func moveFrame(typ string, out map[string]any) map[string]any {
	f := map[string]any{"type": typ}
	for k, v := range out {
		if k != "undo" && k != "kind" {
			f[k] = v
		}
	}
	return f
}

// GET /v1/view/messages/{msg_id}/move (contract §4).
func (s *Server) handleViewMove(w http.ResponseWriter, r *http.Request) {
	r = r.WithContext(store.WithMemo(r.Context()))
	s.allowOrigin(w, r)
	w.Header().Set("Cache-Control", "no-store")
	mr, ok := s.resolveMove(w, r, false)
	if !ok {
		return
	}
	m := mr.card.m
	out := map[string]any{"msg_id": m.MsgID, "task_id": m.TaskID, "channel": m.Channel, "is_card": mr.isCard,
		"can_move": canMove(mr)}
	if m.Move.Moved() {
		out["moved_from_channel"] = m.Move.FromChannel
		if m.Move.FromTask != "" {
			out["moved_from_task"] = m.Move.FromTask
		}
	}
	if mr.refusal != "" {
		out["refusal"] = mr.refusal
	}
	writeJSON(w, http.StatusOK, out)
}

// canMove is the view's can_move: check 8 for this caller plus check 7 for
// the row (a card by 041's rule, a reply by mayReply).
func canMove(mr moveRow) bool {
	if mr.isCard {
		return mr.card.may && mr.refusal == ""
	}
	return mr.mayReply() && mr.replyRefusal() == ""
}

// dmHomeTarget is moveTarget for the undo of a dmOut move: the DM the row came
// from, which the caller may still read and which still opens with a card. It
// has no channel, so none of the channel checks apply. ok=false = answered.
func (s *Server) dmHomeTarget(w http.ResponseWriter, r *http.Request, mr moveRow, task string, now time.Time) (store.TaskCard, bool) {
	c := mr.card
	switch ok, found, err := s.canReadTopic(r.Context(), c.t.ID, task, mr.hum); {
	case err != nil:
		s.o.Log.Error().Err(err).Str("task_id", task).Msg("move dm home topic")
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return store.TaskCard{}, false
	case !found || !ok:
		writeErr(w, http.StatusNotFound, "not_found", "no such topic")
		return store.TaskCard{}, false
	}
	card, err := s.o.Store.TaskCard(r.Context(), c.t.ID, task, now)
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeRefusal(w, "not_a_card")
		return store.TaskCard{}, false
	case err != nil:
		s.o.Log.Error().Err(err).Str("task_id", task).Msg("move dm home card")
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return store.TaskCard{}, false
	case card.Channel != "": // no longer a DM: the ordinary target checks
		return s.moveTarget(w, r, mr, task, now, "move")
	}
	return card, true
}

// fanoutMove sends frame to every browser socket that was shown the row at
// its old place or is shown it at its new one (041's fanoutTopic, twice).
func (s *Server) fanoutMove(ctx context.Context, tenant string, from, to store.EditableMessage, frame map[string]any) {
	pf := parties{from.FromID, from.FromBox, from.ToID, from.ToBox}
	oldMembers := s.channelMemberSet(ctx, tenant, from.Channel)
	// A reply moved within its channel, or a promote, keeps the channel: one
	// members read serves both ends (perf round 4 G1; wants only reads it).
	newMembers := oldMembers
	if to.Channel != from.Channel {
		newMembers = s.channelMemberSet(ctx, tenant, to.Channel)
	}
	s.mu.Lock()
	var targets []*wuiConn
	for c := range s.wui {
		if c.tenant != tenant {
			continue
		}
		if c.wants(from.TaskID, from.Channel, pf, oldMembers) || c.wants(from.MsgID, from.Channel, pf, oldMembers) ||
			c.wants(to.TaskID, to.Channel, pf, newMembers) || c.wants(to.MsgID, to.Channel, pf, newMembers) {
			targets = append(targets, c)
		}
	}
	s.mu.Unlock()
	targets = s.dropHiddenConns(ctx, tenant, from.MsgID, targets) // specs/077 T016
	// SPL-8295 R7 W2: the frame carries the message's text
	targets = s.dropSystemFenced(ctx, tenant, targets)
	if len(targets) == 0 {
		return
	}
	b, err := encodeFrame(frame)
	if err != nil {
		return
	}
	for _, c := range targets {
		c.writeRaw(ctx, b) //nolint:errcheck
	}
}

// movePreflight answers CORS preflight for POST /v1/messages/{msg_id}/move.
// No new request header (a new header is a new preflight; see 032).
func (s *Server) movePreflight(w http.ResponseWriter, r *http.Request) {
	if s.allowOrigin(w, r) {
		h := w.Header()
		h.Set("Access-Control-Allow-Methods", "POST")
		h.Set("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Locale")
		h.Set("Access-Control-Max-Age", corsMaxAge)
	}
	w.WriteHeader(http.StatusNoContent)
}

// moveTarget runs the target-topic checks a message move and a topic merge
// share: the human may read the topic, it opens with a card in a channel, it
// is not an issue topic nor the lobby, and the human may post in its channel.
// what names the operation in the error log. ok=false means it answered.
func (s *Server) moveTarget(w http.ResponseWriter, r *http.Request, mr moveRow, task string, now time.Time, what string) (store.TaskCard, bool) {
	c := mr.card
	switch ok, found, err := s.canReadTopic(r.Context(), c.t.ID, task, mr.hum); {
	case err != nil:
		s.o.Log.Error().Err(err).Str("task_id", task).Msg(what + " target topic")
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return store.TaskCard{}, false
	case !found || !ok:
		writeErr(w, http.StatusNotFound, "not_found", "no such topic")
		return store.TaskCard{}, false
	}
	card, err := s.o.Store.TaskCard(r.Context(), c.t.ID, task, now)
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeRefusal(w, "not_a_card")
		return store.TaskCard{}, false
	case err != nil:
		s.o.Log.Error().Err(err).Str("task_id", task).Msg(what + " target card")
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return store.TaskCard{}, false
	case card.Channel == "":
		writeRefusal(w, "not_in_channel")
		return store.TaskCard{}, false
	case card.IssueTopic:
		writeRefusal(w, "issue_topic")
		return store.TaskCard{}, false
	case card.Channel == store.ChannelLobby:
		writeRefusal(w, "lobby")
		return store.TaskCard{}, false
	}
	if !s.postableChannel(w, r.Context(), c.t.ID, card.Channel, mr.hum) {
		return store.TaskCard{}, false
	}
	return card, true
}

// undoRows checks an undo payload a merge and a promote share: from_task is a
// UUID, the caller may undo (the author / owner / admin rule), and msg_ids
// holds 1..maxUndoRows ids. It returns from_task and the ids lower-cased,
// dropping any that is not a UUID. what names the operation in the refusal.
// ok=false means it answered.
func undoRows(w http.ResponseWriter, may bool, fromTask string, msgIDs []string, what string) (string, []string, bool) {
	from := strings.ToLower(fromTask)
	switch {
	case !uuidRe.MatchString(from):
		writeErr(w, http.StatusBadRequest, "bad_json", "undo.from_task must be a UUID")
		return "", nil, false
	case !may:
		writeErr(w, http.StatusForbidden, "not_allowed", "only the author, the tenant owner or an admin may undo this "+what)
		return "", nil, false
	case len(msgIDs) == 0 || len(msgIDs) > maxUndoRows:
		writeErr(w, http.StatusBadRequest, "bad_json", "undo.msg_ids is empty or too long")
		return "", nil, false
	}
	ids := make([]string, 0, len(msgIDs))
	for _, id := range msgIDs {
		if lid := strings.ToLower(id); uuidRe.MatchString(lid) {
			ids = append(ids, lid)
		}
	}
	return from, ids, true
}
