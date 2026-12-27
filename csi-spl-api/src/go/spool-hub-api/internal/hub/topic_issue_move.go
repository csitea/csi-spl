package hub

import (
	"context"
	"encoding/json"
	"net/http"
	"net/url"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Re-incarnate a discussion (spec 034, section "Re-incarnate a discussion",
// SPL-8900; owner HUM-10, t1 35d083a3): the open issues of the old topic
// move to its re-incarnation. Two doors, one rule (moveOpenIssues):
//
//   - POST /v1/topics/{task_id}/issues/move {"to": "<topic id or /t/ link>"}
//     for a member who writes issues (issueWriter, as the discussion link
//     route);
//   - the agent issue op move-open (from=<old>&to=<new>), for the seat the
//     desk places: `spool issue move-open --from <old> --to <new>`.
//
// The reader must open both topics; the target must be live and its opening
// post must link the old topic (/t/<old>), as a re-incarnation's gist does,
// so issues never move into an unrelated topic.
//
// The owner's answers (poll 75fe30e5, msg 72b18601): the old topic's loops
// move too (answer 3 B), after its issues, in a second statement; the old
// topic is then archived by the seat (answer 4 B, `spool archive`), never by
// this route.

// moveOpenIssues moves tenant's open issues of topic from to topic to for
// actor (a HUM-* or an agent id) and answers {moved: [keys], to}. Their queue
// rows go with them (relinkAsks).
func (s *Server) moveOpenIssues(ctx context.Context, tenant, actor, from, to string) (map[string]any, *issueErr) {
	mv, ok := s.o.Store.(store.IssueDiscussionMover)
	if !ok {
		return nil, &issueErr{http.StatusServiceUnavailable, "unavailable", "this hub keeps no issue discussions"}
	}
	if from == to {
		return nil, &issueErr{http.StatusBadRequest, "same_topic", "the new topic must differ from the old one"}
	}
	if ie := s.moveDoor(ctx, tenant, actor, from, to); ie != nil {
		return nil, ie
	}
	nums, err := mv.MoveOpenIssueDiscussions(ctx, tenant, from, to, actor, s.o.Now())
	if ie := storeIssueErr(err); ie != nil {
		return nil, ie
	}
	keys := []string{}
	for _, n := range nums {
		if key := s.fanoutMovedIssue(ctx, tenant, n); key != "" {
			keys = append(keys, key)
		}
	}
	asks := s.relinkAsks(ctx, tenant, from, to, keys)
	loops := 0
	if lm, ok := s.o.Store.(store.TopicLoopMover); ok {
		if loops, err = lm.MoveTopicLoops(ctx, tenant, from, to); err != nil {
			return nil, s.moveFailed(err, from)
		}
	}
	s.o.Log.Info().Str("tenant", tenant).Str("from", from).Str("to", to).Str("by", actor).Int("moved", len(nums)).Int("loops", loops).Int("asks", len(asks)).Msg("topic open issues and loops moved")
	return map[string]any{"moved": keys, "loops_moved": loops, "asks_moved": len(asks), "to": to}, nil
}

// moveDoor: from is a topic the reader may read (else 404, as a missing
// one); to is a live topic the reader may read whose opening post links from.
func (s *Server) moveDoor(ctx context.Context, tenant, actor, from, to string) *issueErr {
	reader := actor
	if !humanIDRe.MatchString(reader) {
		reader = "" // an agent: the tenant's topics, as its sends
	}
	for _, task := range []string{from, to} {
		ok, found, err := s.canReadTopic(ctx, tenant, task, reader)
		if err != nil {
			return s.moveFailed(err, task)
		}
		if !found || !ok {
			return &issueErr{http.StatusNotFound, "not_found", "no such topic: " + task}
		}
	}
	gone, err := s.o.Store.AnyTopicArchived(ctx, tenant, s.o.LobbyTaskID, []string{to})
	if err != nil {
		return s.moveFailed(err, to)
	}
	if gone {
		return &issueErr{http.StatusConflict, "target_not_live", "the new topic is archived"}
	}
	card, found, err := s.openingCard(ctx, tenant, to)
	if err != nil {
		return s.moveFailed(err, to)
	}
	if !found || !strings.Contains(strings.ToLower(card.Body), "/t/"+from) {
		return &issueErr{http.StatusConflict, "not_reincarnation", "the new topic's opening post does not link the old topic (/t/" + from + ")"}
	}
	return nil
}

func (s *Server) moveFailed(err error, task string) *issueErr {
	s.o.Log.Error().Err(err).Str("task", task).Msg("topic open issues move")
	return &issueErr{http.StatusInternalServerError, "internal", "issues not moved"}
}

// fanoutMovedIssue tells every open tab the issue's new links; its key.
func (s *Server) fanoutMovedIssue(ctx context.Context, tenant string, n int) string {
	is, ie := s.issueStore()
	if ie != nil {
		return ""
	}
	i, err := is.GetIssue(ctx, tenant, n)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Int("issue", n).Msg("moved issue read")
		return ""
	}
	out := toIssueJSON(i, s.storeGetter(ctx, tenant))
	if links := s.tenantDiscussionLinks(ctx, tenant); links != nil {
		out.Discussions = linksJSON(links[n])
	}
	s.fanoutIssue(ctx, tenant, map[string]any{"type": issueFrame, "op": "update", "issue": out})
	return out.Key
}

// handleTopicIssueMove is POST /v1/topics/{task_id}/issues/move
// {"to": "<topic id or /t/ link>"}: 200 {moved, to}.
func (s *Server) handleTopicIssueMove(w http.ResponseWriter, r *http.Request) {
	t, actor, ok := s.issueWriter(w, r)
	if !ok {
		return
	}
	var body struct {
		To string `json:"to"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&body); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_request", "body must be {\"to\": \"<topic id>\"}")
		return
	}
	from := strings.ToLower(r.PathValue("task_id"))
	to, ok := discussionRef(body.To)
	if !uuidRe.MatchString(from) || !ok || !uuidRe.MatchString(to) {
		writeErr(w, http.StatusBadRequest, "bad_request", "task_id and to must be topic ids (or a /t/<topic id> link)")
		return
	}
	out, ie := s.moveOpenIssues(r.Context(), t.ID, actor, from, to)
	if ie != nil {
		writeIssueErr(w, ie)
		return
	}
	writeJSON(w, http.StatusOK, out)
}

// agentMoveOpenIssues is the agent issue op move-open: from=<uuid>&to=<uuid>.
func (s *Server) agentMoveOpenIssues(ctx context.Context, tenant, as, query string) (any, *issueErr) {
	q, err := url.ParseQuery(query)
	if err != nil {
		return nil, badIssue("query must be URL query form: from=<uuid>&to=<uuid>")
	}
	from, to := strings.ToLower(q.Get("from")), strings.ToLower(q.Get("to"))
	if t, ok := discussionRef(to); ok {
		to = t
	}
	if !uuidRe.MatchString(from) || !uuidRe.MatchString(to) {
		return nil, badIssue("from and to must be topic ids")
	}
	return s.moveOpenIssues(ctx, tenant, as, from, to)
}
