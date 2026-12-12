package hub

import (
	"context"
	"errors"
	"net/http"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Close and Discard a discussion (spec 186 section 7.1.9 definitions 3 and 4,
// SPL-7064). The owner (HUM-10, t1 9eef3919, poll 2aa904ee, answer msg
// be784a9c): Close = A, "Archive + Free up now, no new state"; Discard as
// proposed: the topic's open, queued and paused spawn asks declined, its open linked
// issues diss, then Close.
//
// PUT /v1/topics/{task_id}/close and PUT /v1/topics/{task_id}/discard, no
// body, take Free up's doors (topic_free.go) except the paused one (an
// archive lifts a pause, and the free request then frees the agents):
//   - a member session, billing, notes.send; a demo visitor never (403);
//   - the lobby container: 409 lobby_task;
//   - the read door: 404 for a topic the caller cannot read;
//   - "Who can archive topics": 403 not_allowed;
//   - an archived topic: 409 topic_archived;
//   - an issue's discussion: 409 issue_topic (archived with its issue, as
//     the archive route refuses it).
//
// Then, in this order: Discard declines the asks (reason "discussion
// discarded by <by>"); a Free up resources request (scope all) is stored
// with its notice, worded for the act; the opening card is archived with
// everything an archive does (archiveCard: the pause lifted, the loops
// paused, the linked issues diss). Answer 200 {task_id, act, archived_at,
// requested_at, declined}.

// The acts of a close request (freeTopic's act).
const (
	topicActClose   = "close"
	topicActDiscard = "discard"
)

func (s *Server) routeTopicClose(mux *http.ServeMux) {
	mux.HandleFunc("PUT /v1/topics/{task_id}/close", s.handleTopicClose)
	mux.HandleFunc("OPTIONS /v1/topics/{task_id}/close", s.topicPreflight)
	mux.HandleFunc("PUT /v1/topics/{task_id}/discard", s.handleTopicDiscard)
	mux.HandleFunc("OPTIONS /v1/topics/{task_id}/discard", s.topicPreflight)
}

func (s *Server) handleTopicClose(w http.ResponseWriter, r *http.Request) {
	s.topicClose(w, r, topicActClose)
}

func (s *Server) handleTopicDiscard(w http.ResponseWriter, r *http.Request) {
	s.topicClose(w, r, topicActDiscard)
}

func (s *Server) topicClose(w http.ResponseWriter, r *http.Request, act string) {
	s.allowOrigin(w, r)
	var q topicPriorityReq
	ok := s.topicCaller(w, r, &q, act+" a topic") && s.pauseLobbyDoor(w, r) &&
		s.priorityDoor(w, r, &q) && s.closeAllowed(w, r, q, act) && s.topicOpenDoor(w, r, q.t.ID, q.task, q.card.MsgID) &&
		s.closeNotIssueDoor(w, r, q)
	if !ok {
		return
	}
	ctx := r.Context()
	declined := 0
	if act == topicActDiscard {
		n, err := s.declineDiscussionAsks(ctx, q.t.ID, q.hum, q.task, q.from)
		if err != nil {
			s.o.Log.Error().Err(err).Str("task", q.task).Int("declined", n).Msg("topic discard: asks")
			writeErr(w, http.StatusInternalServerError, "internal", "spawn requests not declined; the topic is unchanged")
			return
		}
		declined = n
	}
	out, err := s.freeTopic(ctx, q, store.TopicFreeAll, act)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task", q.task).Msg("topic close: free store")
		writeErr(w, http.StatusInternalServerError, "internal", "free-up request not stored; the topic is not archived")
		return
	}
	st, err := s.archiveCard(ctx, q.t.ID, q.card, q.from, q.task, true, false)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task", q.task).Msg("topic close: archive")
		writeErr(w, http.StatusInternalServerError, "internal", "agents freed, but the topic is not archived")
		return
	}
	out["act"], out["declined"] = act, declined
	if !st.ArchivedAt.IsZero() {
		out["archived_at"] = rfc(st.ArchivedAt)
	}
	writeJSON(w, http.StatusOK, out)
}

// closeAllowed is the archive rule ("Who can archive topics", as the pause
// and free-up read it). false has answered 403.
func (s *Server) closeAllowed(w http.ResponseWriter, r *http.Request, q topicPriorityReq, act string) bool {
	if !s.mayPauseTopic(r.Context(), q.t, q.hum, q.from, q.card) {
		writeErr(w, http.StatusForbidden, "not_allowed", "this workspace does not let you "+act+" this topic")
		return false
	}
	return true
}

// closeNotIssueDoor refuses an issue's discussion, as the archive route's
// cardOpening does. false has answered 409 (or 500).
func (s *Server) closeNotIssueDoor(w http.ResponseWriter, r *http.Request, q topicPriorityReq) bool {
	st, err := s.o.Store.CardState(r.Context(), q.t.ID, q.card.MsgID, s.o.Now())
	if err != nil {
		s.o.Log.Error().Err(err).Str("task", q.task).Msg("topic close: card state")
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return false
	}
	if st.IssueTopic {
		writeErr(w, http.StatusConflict, "issue_topic", "an issue's discussion is archived with its issue, not here")
		return false
	}
	return true
}

// declineDiscussionAsks declines every open, queued or paused ask of the discussion
// task in the operator workspace (store.DiscardableAsks), by by, and answers
// how many. No operator workspace, no ask store, or a caller who may not
// touch op's queue (discardOperatorTenant): 0. An ask another writer closed
// first (ErrConflict) or that left the gate (ErrAskHeld, ErrAskRole) is
// skipped, not an error.
func (s *Server) declineDiscussionAsks(ctx context.Context, tenant, member, task, by string) (int, error) {
	ds, ok := s.o.Store.(store.AskDiscussionFleets)
	if !ok {
		return 0, nil
	}
	op, err := s.discardOperatorTenant(ctx, tenant, member)
	if err != nil || op == "" {
		return 0, err
	}
	fleets, err := ds.FleetsWithDiscussionAsks(ctx, op, task)
	if err != nil {
		return 0, err
	}
	n := 0
	for _, fleet := range fleets {
		as, err := s.o.Store.ListFleetAsks(ctx, op, fleet, "", false, s.o.Now())
		if err != nil {
			return n, err
		}
		for _, a := range store.DiscardableAsks(as, task) {
			u := store.AskUpdate{Fleet: fleet, AskID: a.AskID, Op: store.AskDecline, By: by, Reason: "discussion discarded by " + by}
			_, err := s.o.Store.UpdateFleetAsk(ctx, op, u, WUIBox, s.o.Now())
			switch {
			case err == nil:
				n++
			case errors.Is(err, store.ErrConflict), errors.Is(err, store.ErrAskHeld), errors.Is(err, store.ErrAskRole), errors.Is(err, store.ErrNotFound):
			default:
				return n, err
			}
		}
	}
	s.o.Log.Info().Str("task", task).Str("by", by).Int("declined", n).Msg("topic discard: asks declined")
	return n, nil
}

// discardOperatorTenant is op, the operator workspace, when the topic is op's
// own (the caller passed op's archive rule) or member owns op; "" otherwise.
// It is priorityOperatorTenant's rule (R7 W1 of SPL-7064): a member of
// another workspace whose topic carries one of op's discussion ids never
// declines op's spawn asks.
func (s *Server) discardOperatorTenant(ctx context.Context, tenant, member string) (string, error) {
	op, err := s.operatorTenant(ctx)
	if err != nil || op == "" {
		return "", err
	}
	if op != tenant && !s.operatorOwner(ctx, op, member) {
		return "", nil
	}
	return op, nil
}
