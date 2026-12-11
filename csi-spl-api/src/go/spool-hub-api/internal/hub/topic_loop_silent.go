package hub

import (
	"context"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Silent discussion loops (spec 182 v0.18 section 11, SPL-7654; owner HUM-10,
// t1 10cc6d04 msgs 29cd2d38, a4aa81ae, 1fdd5076, 25a79506 poll 43e23c20 A).
//
// A silent loop hides both its fired prompt and the seat's non-blocker reply
// via messages.loop_id (all nine places of spec 182 §5.2) and records each run
// in topic_loop_runs for GET /v1/topics/{task_id}/loops/{loop_id}/runs.
// When the seat's awaited reply carries kind == "blocker" (failure), the stored
// prompt is revealed (messages.loop_id -> NULL + fanoutWUI) and the blocker
// reply is stored visibly as usual (one post each).

func topicLoopSilentHint(promptMsgID string) string {
	return "Silent loop (prompt " + promptMsgID + "): your next reply in this topic stays hidden unless you send kind blocker, which reveals both this prompt and your reply in the topic."
}

// loopRunStore returns the store's TopicLoopRunStore, or nil when unsupported.
func (s *Server) loopRunStore() store.TopicLoopRunStore {
	rs, _ := s.o.Store.(store.TopicLoopRunStore)
	return rs
}

// loopSilentRecordStart records a newly fired silent run in topic_loop_runs.
func (s *Server) loopSilentRecordStart(ctx context.Context, l store.TopicLoop, m *msg.Message, agent string, now time.Time) {
	rs := s.loopRunStore()
	if rs == nil {
		return
	}
	r := store.TopicLoopRun{
		RunID: m.MsgID, LoopID: l.LoopID, TaskID: l.TaskID, AgentID: agent,
		PromptMsgID: m.MsgID, StartedAt: now, Outcome: store.LoopRunRunning, PromptText: l.Prompt,
	}
	if _, err := rs.AddTopicLoopRun(ctx, l.TenantID, r); err != nil {
		s.o.Log.Error().Err(err).Str("loop_id", l.LoopID).Str("msg_id", m.MsgID).Msg("topic loop: silent run not recorded")
	}
}

// loopSilentRecordNoTarget records a skipped silent fire when no announced
// target seat is available (spec 182 v0.19 section 11, W4).
func (s *Server) loopSilentRecordNoTarget(ctx context.Context, l store.TopicLoop, ev loopEvent, now time.Time) {
	rs := s.loopRunStore()
	if rs == nil {
		return
	}
	c := s.loopCause(ctx, l, ev, now)
	runID := loopPromptID(l, c)
	r := store.TopicLoopRun{
		RunID: runID, LoopID: l.LoopID, TaskID: l.TaskID,
		StartedAt: now, FinishedAt: now, Outcome: store.LoopRunNoTarget, PromptText: l.Prompt,
	}
	if _, err := rs.AddTopicLoopRun(ctx, l.TenantID, r); err != nil {
		s.o.Log.Error().Err(err).Str("loop_id", l.LoopID).Str("run_id", runID).Msg("topic loop: no_target run not recorded")
	}
}

// silentReplyMatch holds the silent run answered by a seat's incoming reply.
type silentReplyMatch struct {
	run    store.TopicLoopRun
	failed bool
}

// silentReplyTarget returns the message id f replies to (reply_to, else turn_id).
func silentReplyTarget(f wire.Frame) string {
	if id := strings.ToLower(strings.TrimSpace(f.ReplyTo)); id != "" {
		return id
	}
	return strings.ToLower(strings.TrimSpace(f.TurnID))
}

// topicLoopSilentPrepare inspects an incoming box send BEFORE commitRowTyped
// (read-only; zero store probes when the tenant has no loops).
//
// Matching order (spec 182 v0.20 W5/W6/W2/W3/N1):
//  1. Bonus explicit match: when the send frame carries reply_to (or turn_id),
//     match via FindRunningTopicLoopRun on prompt_msg_id == reply_to for
//     (tenant, task_id, agent_id = m.From). A non-matching explicit reply_to
//     stays visible and does not hide the post.
//  2. Default unmarked match (empty reply_to/turn_id): match the silent `on`
//     loop of m.TaskID awaiting m.From (l.Awaiting == m.From, inside or past
//     the 30 min await window for W2 late replies) whose newest run is still
//     `running` for m.From (earliest started run first when multiple silent
//     loops await the same seat). Because the first reply clears l.Awaiting,
//     later posts by m.From in the topic stay visible (W3).
func (s *Server) topicLoopSilentPrepare(ctx context.Context, tenant string, f wire.Frame, env *wire.Envelope, m *msg.Message) (context.Context, silentReplyMatch) {
	ls, rs := s.loopStore(), s.loopRunStore()
	if ls == nil || rs == nil || !isAgentReply(env, m) || !uuidRe.MatchString(m.TaskID) || !s.topicLoopsMaybe(ctx, ls, tenant) {
		return ctx, silentReplyMatch{}
	}
	var (
		run store.TopicLoopRun
		ok  bool
	)
	if replyTo := silentReplyTarget(f); replyTo != "" {
		if !uuidRe.MatchString(replyTo) {
			return ctx, silentReplyMatch{}
		}
		var err error
		run, ok, err = rs.FindRunningTopicLoopRun(ctx, tenant, m.TaskID, replyTo, m.From)
		if err != nil {
			s.o.Log.Error().Err(err).Str("tenant", tenant).Str("task_id", m.TaskID).Str("reply_to", replyTo).Msg("topic loop: silent prepare read")
			return ctx, silentReplyMatch{}
		}
	} else {
		run, ok = s.findAwaitedSilentRun(ctx, ls, rs, tenant, m.TaskID, m.From)
	}
	if !ok {
		return ctx, silentReplyMatch{}
	}
	failed := m.Kind == blockerKind
	if !failed {
		ctx = withLoopID(ctx, run.LoopID)
	}
	return ctx, silentReplyMatch{run: run, failed: failed}
}

func (s *Server) findAwaitedSilentRun(ctx context.Context, ls store.TopicLoopStore, rs store.TopicLoopRunStore, tenant, taskID, agentID string) (store.TopicLoopRun, bool) {
	loops, err := ls.TopicLoopsOn(ctx, tenant, taskID)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", tenant).Str("task_id", taskID).Msg("topic loop: silent awaited read")
		return store.TopicLoopRun{}, false
	}
	var best store.TopicLoopRun
	found := false
	for _, l := range loops {
		if !l.Silent || l.Awaiting != agentID {
			continue
		}
		runs, err := rs.ListTopicLoopRuns(ctx, tenant, taskID, l.LoopID, 1)
		if err != nil {
			s.o.Log.Error().Err(err).Str("tenant", tenant).Str("loop_id", l.LoopID).Msg("topic loop: silent run peek")
			continue
		}
		if len(runs) == 0 || runs[0].Outcome != store.LoopRunRunning || runs[0].AgentID != agentID {
			continue
		}
		if r := runs[0]; !found || r.StartedAt.Before(best.StartedAt) || (r.StartedAt.Equal(best.StartedAt) && r.RunID < best.RunID) {
			best, found = r, true
		}
	}
	return best, found
}

// topicLoopSilentFinish runs after commitRowTyped inserts the seat's reply.
// On ok (non-blocker): marks the run ok, clears awaiting, and returns true so
// boxSendStored skips firing any loop on the hidden reply.
// On failed (blocker): reveals the run's stored prompt, marks the run failed
// (shown=true), and returns false so boxSendStored runs loopAwaited (Q10 A +
// N4 B) and lets non-after_agent_reply triggers (e.g. blocker_posted) see it.
func (s *Server) topicLoopSilentFinish(ctx context.Context, tenant string, sm silentReplyMatch, m *msg.Message) bool {
	if sm.run.RunID == "" {
		return false
	}
	now := s.o.Now().UTC()
	s.finishOneSilentRun(ctx, sm.run, sm.failed, m, now)
	return !sm.failed
}

func (s *Server) finishOneSilentRun(ctx context.Context, target store.TopicLoopRun, failed bool, m *msg.Message, now time.Time) {
	outcome := store.LoopRunOK
	if failed {
		outcome = store.LoopRunFailed
	}
	if rs := s.loopRunStore(); rs != nil {
		f := store.TopicLoopRunFinish{
			RunID: target.RunID, LoopID: target.LoopID, AgentID: m.From, Outcome: outcome, Shown: failed,
			ReplyMsgID: m.MsgID, ReplyText: m.Body, At: now,
		}
		run, ok, err := rs.FinishTopicLoopRun(ctx, target.TenantID, f)
		if err != nil {
			s.o.Log.Error().Err(err).Str("loop_id", target.LoopID).Str("run_id", target.RunID).Msg("topic loop: silent run not finished")
		} else if failed && ok && run.PromptMsgID != "" {
			s.revealSilentPrompt(ctx, rs, target.TenantID, target.LoopID, run.PromptMsgID)
		}
	}
	if ls := s.loopStore(); !failed && ls != nil {
		if err := ls.SetTopicLoopAwaiting(ctx, target.TenantID, target.LoopID, "", time.Time{}); err != nil {
			s.o.Log.Error().Err(err).Str("loop_id", target.LoopID).Msg("topic loop: silent awaiting not cleared")
		}
	}
}

func (s *Server) revealSilentPrompt(ctx context.Context, rs store.TopicLoopRunStore, tenant, loopID, promptMsgID string) {
	row, revealed, err := rs.RevealTopicLoopMessage(ctx, tenant, promptMsgID)
	if err != nil {
		s.o.Log.Error().Err(err).Str("loop_id", loopID).Str("msg_id", promptMsgID).Msg("topic loop: prompt not revealed")
		return
	}
	if revealed {
		s.fanoutWUI(ctx, row)
	}
}

// loopRunJSON formats one TopicLoopRun for GET /v1/topics/{task_id}/loops/{loop_id}/runs.
// A running run past topicLoopAwait (30 min) is reported as "no_reply".
func (s *Server) loopRunJSON(r store.TopicLoopRun, now time.Time) map[string]any {
	outcome := r.Outcome
	if outcome == store.LoopRunRunning && !now.Before(r.StartedAt.Add(topicLoopAwait)) {
		outcome = "no_reply"
	}
	out := map[string]any{
		"run_id":      r.RunID,
		"loop_id":     r.LoopID,
		"task_id":     r.TaskID,
		"agent_id":    r.AgentID,
		"started_at":  rfc(r.StartedAt),
		"outcome":     outcome,
		"shown":       r.Shown,
		"prompt_text": r.PromptText,
		"reply_text":  r.ReplyText,
	}
	if r.PromptMsgID != "" {
		out["prompt_msg_id"] = r.PromptMsgID
	}
	if r.ReplyMsgID != "" {
		out["reply_msg_id"] = r.ReplyMsgID
	}
	if !r.FinishedAt.IsZero() {
		out["finished_at"] = rfc(r.FinishedAt)
	}
	return out
}

func (s *Server) handleTopicLoopRunsGet(w http.ResponseWriter, r *http.Request) {
	s.allowOrigin(w, r)
	t, hum, ok := s.humanTenant(w, r)
	if !ok {
		return
	}
	from, _ := s.editorID(r, t.ID)
	q := topicPriorityReq{t: t, hum: hum, from: from}
	if hum == "" || !s.priorityDoor(w, r, &q) {
		if hum == "" {
			writeErr(w, http.StatusNotFound, "not_found", "no such topic")
		}
		return
	}
	ls, ok := s.loopStoreOr501(w)
	if !ok {
		return
	}
	rs, ok := ls.(store.TopicLoopRunStore)
	if !ok {
		writeErr(w, http.StatusNotImplemented, "not_implemented", "this hub's store keeps no loop run history")
		return
	}
	loopID := strings.ToLower(r.PathValue("loop_id"))
	if !s.topicHasLoop(r.Context(), w, ls, t.ID, q.task, loopID) {
		return
	}
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	runs, err := rs.ListTopicLoopRuns(r.Context(), t.ID, q.task, loopID, limit)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task", q.task).Str("loop_id", loopID).Msg("topic loop runs read")
		writeErr(w, http.StatusInternalServerError, "internal", "loop runs unavailable")
		return
	}
	now := s.o.Now().UTC()
	out := make([]map[string]any, 0, len(runs))
	for _, run := range runs {
		out = append(out, s.loopRunJSON(run, now))
	}
	writeJSON(w, http.StatusOK, map[string]any{"task_id": q.task, "loop_id": loopID, "runs": out})
}

func (s *Server) topicHasLoop(ctx context.Context, w http.ResponseWriter, ls store.TopicLoopStore, tenant, taskID, loopID string) bool {
	loops, err := ls.TopicLoops(ctx, tenant, taskID)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task", taskID).Msg("topic loops read")
		writeErr(w, http.StatusInternalServerError, "internal", "loops unavailable")
		return false
	}
	for _, l := range loops {
		if l.LoopID == loopID {
			return true
		}
	}
	writeErr(w, http.StatusNotFound, "not_found", "no such loop")
	return false
}
