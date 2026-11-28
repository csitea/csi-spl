package hub

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// A priority 1..5 per discussion (spec 150 v1.0 section 3.3, row B3,
// SPL-4192; the table and the store are row B1, rdb 0214). 1 is the most
// urgent; a topic nobody set reads store.TopicPriorityDefault (3, spec 150 v1.1 D7).
//
// PUT /v1/topics/{task_id}/priority, body {"priority": 1..5} (panel D10):
//   - a member session only, billing and notes.send as for an archive; a
//     demo visitor never (403);
//   - the read door first: a caller who cannot read the topic gets 404, as
//     on GET /v1/view/topics/{task_id};
//   - then the workspace policy "Who can archive topics"
//     (mayArchiveByPolicy, panel D8): 403 not_allowed otherwise;
//   - 400 bad_json outside 1..5.
//
// The rows of GET /v1/view/topics carry the value as the store reads it in
// the list's own statement (TopicRow.Priority), GET /v1/view/topics/{task_id}
// as the fused door read takes it (topicPriorityStamp), so neither pays a
// round trip of its own (TestRoundTripsPerRequest). Every open view
// of the topic gets the live frame topic_priority through fanoutTopic, as
// an archive sends topic_archived.

const topicPriorityFrame = "topic_priority"

func (s *Server) routeTopicPriority(mux *http.ServeMux) {
	mux.HandleFunc("PUT /v1/topics/{task_id}/priority", s.handleTopicPriority)
	mux.HandleFunc("OPTIONS /v1/topics/{task_id}/priority", s.topicPreflight)
}

// topicPriorityReq is one resolved PUT: who asks and the topic's opening
// card (the fanout's audience and the starter policy's author).
type topicPriorityReq struct {
	t    store.Tenant
	hum  string
	from string // the caller's v:1 id, as editorID resolves it
	task string
	card store.EditableMessage
}

func (s *Server) handleTopicPriority(w http.ResponseWriter, r *http.Request) {
	s.allowOrigin(w, r)
	var q topicPriorityReq
	ok := s.priorityCaller(w, r, &q) && s.priorityDoor(w, r, &q) && s.priorityAllowed(w, r, q) &&
		s.topicOpenDoor(w, r, q.t.ID, q.task, q.card.MsgID) // SPL-4993
	if !ok {
		return
	}
	prio, ok := priorityBody(w, r)
	if !ok {
		return
	}
	ps, ok := s.o.Store.(store.TopicPriorityStore)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "priority not stored")
		return
	}
	row, err := ps.SetTopicPriority(r.Context(), q.t.ID, q.task, prio, q.from, s.o.Now().UTC()) // to the microsecond: an issue change in the same second must not read as newer
	switch {
	case errors.Is(err, store.ErrBadTopicPriority):
		writeErr(w, http.StatusBadRequest, "bad_json", "priority must be 1..5")
		return
	case errors.Is(err, store.ErrNotFound), errors.Is(err, store.ErrBadTopicTask):
		writeErr(w, http.StatusNotFound, "not_found", "no such topic")
		return
	case err != nil:
		s.o.Log.Error().Err(err).Str("task", q.task).Msg("topic priority store")
		writeErr(w, http.StatusInternalServerError, "internal", "priority not stored")
		return
	}
	s.o.Log.Info().Str("tenant", q.t.ID).Str("task", q.task).Str("by", q.from).Int("priority", row.Priority).Msg("topic priority")
	s.followTopicPriority(r.Context(), q.t.ID, q.task, q.from) // spec 150 3.4 item 4: its issues, then their lanes
	s.priorityToOperator(r.Context(), ps, q, row.Priority)
	out := map[string]any{"task_id": q.task, "priority": row.Priority, "set_by": row.SetBy, "set_at": rfc(row.SetAt)}
	s.fanoutTopic(r.Context(), q.t.ID, q.card, withType(topicPriorityFrame, q.card, out))
	writeJSON(w, http.StatusOK, out)
}

// priorityToOperator copies a chooser set into the operator workspace when
// the caller owns it and the topic is another workspace's (SPL-5905): the
// fleet's spawn queue lives in op and ranks an ask by op's own row for its
// discussion (store askListPriorities), so a t1 ask working for a csitea
// topic the owner set to 1 listed at 3. The rule is priorityOperatorTenant's
// (R7 W1 of SPL-5524): a workspace's own owner who does not own op sets the
// topic there and never reorders op's queue.
func (s *Server) priorityToOperator(ctx context.Context, ps store.TopicPriorityStore, q topicPriorityReq, prio int) {
	op := s.priorityOperatorTenant(ctx, q.t.ID, q.hum)
	if op == "" {
		return
	}
	if _, err := ps.SetTopicPriority(ctx, op, q.task, prio, q.from, s.o.Now().UTC()); err != nil {
		s.o.Log.Error().Err(err).Str("tenant", op).Str("task", q.task).Msg("topic priority: operator copy not stored")
		return
	}
	s.o.Log.Info().Str("tenant", op).Str("from_tenant", q.t.ID).Str("task", q.task).Str("by", q.from).Int("priority", prio).Msg("topic priority: operator copy")
}

// priorityOperatorTenant is op, the operator workspace, when member owns it
// and tenant is another workspace, because the fleet's spawn queue lives in
// op; "" otherwise. A non-operator workspace's owner never touches op.
func (s *Server) priorityOperatorTenant(ctx context.Context, tenant, member string) string {
	o, err := s.operatorTenant(ctx)
	if err != nil || o == "" || o == tenant || !s.operatorOwner(ctx, o, member) {
		return ""
	}
	return o
}

// operatorOwner: member owns op, the operator workspace (its owner's role,
// or the business owner's member row). Only such a member orders the
// agents' work: op's queue (priorityOperatorTenant) and op's issues
// (linkedSetPriorities, SPL-5933).
func (s *Server) operatorOwner(ctx context.Context, op, member string) bool {
	return s.workspaceOwner(ctx, op, member) || s.channelMoveOwner(ctx, op, member)
}

// priorityCaller is who may ask: the member session, billing, then the
// notes.send permit (cardCaller's rule for a mutation). false has answered.
func (s *Server) priorityCaller(w http.ResponseWriter, r *http.Request, q *topicPriorityReq) bool {
	return s.topicCaller(w, r, q, "setting a topic's priority")
}

// topicCaller is priorityCaller for any topic write; what names the write in
// the refusal (the pause shares it, topic_pause.go).
func (s *Server) topicCaller(w http.ResponseWriter, r *http.Request, q *topicPriorityReq, what string) bool {
	t, hum, ok := s.humanTenant(w, r)
	if !ok {
		return false
	}
	from, ok := s.editorID(r, t.ID)
	if !ok || hum == "" {
		writeForbidden(w, rbac.NotesSend, what+" needs a signed-in member session")
		return false
	}
	if !billing.AllowsWrite(t.BillingStatus) {
		writeUnpaid(w)
		return false
	}
	// A demo visitor does not reorder the demo workspace's work (specs/077
	// FR-003: every mutating route refuses a demo_user unless decided).
	if s.isDemoVisitor(r.Context(), t.ID, hum) {
		writeErr(w, http.StatusForbidden, "demo_read_only", "a demo visit reads topics but does not reorder them")
		return false
	}
	q.t, q.hum, q.from = t, hum, from
	return s.permit(w, r, t.ID, hum, rbac.NotesSend)
}

// priorityDoor is the read door of the topic (canReadTopic): a topic the
// caller cannot read does not exist, 404, never 403. It then loads the
// topic's opening card. false has answered.
func (s *Server) priorityDoor(w http.ResponseWriter, r *http.Request, q *topicPriorityReq) bool {
	q.task = strings.ToLower(r.PathValue("task_id"))
	if !uuidRe.MatchString(q.task) {
		writeErr(w, http.StatusNotFound, "not_found", "no such topic")
		return false
	}
	may, found, err := s.canReadTopic(r.Context(), q.t.ID, q.task, q.hum)
	if err == nil && found && may {
		q.card, found, err = s.openingCard(r.Context(), q.t.ID, q.task)
	}
	switch {
	case err != nil:
		s.o.Log.Error().Err(err).Str("task", q.task).Msg("topic priority door")
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return false
	case !found || !may:
		writeErr(w, http.StatusNotFound, "not_found", "no such topic")
		return false
	}
	return true
}

// openingCard is the topic's oldest stored message as an editable row.
func (s *Server) openingCard(ctx context.Context, tenant, task string) (store.EditableMessage, bool, error) {
	now := s.o.Now()
	rows, err := s.o.Store.ViewTopic(ctx, tenant, store.TopicMsgQuery{TaskID: task, Limit: 1, Now: now})
	if err != nil || len(rows) == 0 {
		return store.EditableMessage{}, false, err
	}
	m, err := s.o.Store.GetEditable(ctx, tenant, rows[0].MsgID, now)
	if errors.Is(err, store.ErrNotFound) {
		return m, false, nil
	}
	return m, err == nil, err
}

// priorityAllowed applies "Who can archive topics" (panel D8): the starter
// policy's author is the opening card's. false has answered 403.
func (s *Server) priorityAllowed(w http.ResponseWriter, r *http.Request, q topicPriorityReq) bool {
	change := s.mayChangeTopic(r.Context(), q.t.ID, q.hum, q.from, q.card.FromID)
	if !s.mayArchiveByPolicy(r.Context(), q.t.ID, q.hum, s.archivePolicy(q.t), change) {
		writeErr(w, http.StatusForbidden, "not_allowed", "this workspace does not let you set this topic's priority")
		return false
	}
	return true
}

// priorityBody reads {"priority": 1..5}; false has answered 400.
func priorityBody(w http.ResponseWriter, r *http.Request) (int, bool) {
	var in struct {
		Priority *int `json:"priority"`
	}
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<10))
	if err := dec.Decode(&in); err != nil || in.Priority == nil ||
		*in.Priority < store.TopicPriorityMin || *in.Priority > store.TopicPriorityMax {
		writeErr(w, http.StatusBadRequest, "bad_json", "body must be {\"priority\": 1..5}")
		return 0, false
	}
	return *in.Priority, true
}

// topicPriorityStamp sets one topic read's priority: door is the value the
// fused door read took in the page's batch (Postgres, no round trip of its
// own); 0 = not read there, so it is read here. false has answered 500.
func (s *Server) topicPriorityStamp(w http.ResponseWriter, r *http.Request, tenant string, door int, body *topicBody) bool {
	body.Priority = store.TopicPriorityDefault
	if door != 0 {
		body.Priority = door
		return true
	}
	ps, ok := s.o.Store.(store.TopicPriorityStore)
	if !ok {
		return true
	}
	got, err := ps.TopicPriorities(r.Context(), tenant, []string{body.TaskID})
	if err != nil {
		s.o.Log.Error().Err(err).Str("task", body.TaskID).Msg("topic priority")
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return false
	}
	if p, ok := got[body.TaskID]; ok {
		body.Priority = p
	}
	return true
}
