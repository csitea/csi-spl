package hub

import (
	"context"
	"encoding/json"
	"fmt"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// The agent action of scheduled tasks and its token cap (spec 187 v0.7
// sections 4.3 "Agent", 4.6 and 5.3 items 4 and 5, D1, D7, D11; row S5,
// SPL-7446). An agent run is the one run that outlives its tick:
//
//  1. at claim (taskRunRefusal), after the run cap: the D7 token cap, the
//     sum of this month's (UTC) agent-run tokens of the workspace (the
//     instance's for an instance task, D16). At 80 % the workspace gets
//     ONE notice in #scheduled-runs per month; at 100 % the run is
//     `skipped` `cap: tokens` and its task pauses `cap`. A fixed run never
//     reads it: only an agent run spends tokens (plan 2.4 N4 b);
//  2. the run (runTaskBody hands an agent task with matched objects here):
//     the agent is the named one when it is online, else the online agent
//     of the workspace seen most recently (the shared presence of
//     presence.go), else the run ends `failed` `no_agent` (D11); spec
//     121's budget may still refuse the turn (`failed` `token_quota`);
//  3. the prompt, with each matched object as a link and a 600-character
//     quote, goes to that agent as ONE `kind: task` message in the task's
//     topic in #scheduled-runs, signed box-wui with dispatchEnvelope and
//     stored with commitRowTyped, as spec 182's loopSend does; the run
//     stays `running` with its agent (store.TaskAgentRuns RunDispatched);
//  4. the agent's post in that topic (onSend, then S4's taskEventPost
//     hook) closes the run `ok`, its tokens read from the usage ledger of
//     the turn it closed (rdb 0171, meterTurn writes them before the
//     hook runs), and posts the result as HUB-0 with the answer quoted;
//  5. no answer within tasks.agent_run_timeout_min (default 30): the
//     ticker's sweep (taskAgentTimeouts) closes it `failed` `no_answer`.
//
// Of the answer and the timeout exactly one closes a run (CloseAgentRun
// writes only a running row), so the result is posted once.

// taskAgentQuoteMax is an object's quote in the prompt, in characters (4.3).
const taskAgentQuoteMax = 600

// taskAgentAnswerMax is the answer's quote in the result post.
const taskAgentAnswerMax = 2000

// taskAgentBodyRoom keeps the prompt under msg.MaxBodyBytes.
const taskAgentBodyRoom = msg.MaxBodyBytes - 2048

// taskAgentTimeoutKey is the instance setting of 5.1 and its default.
const (
	taskAgentTimeoutKey     = "tasks.agent_run_timeout_min"
	taskAgentTimeoutDefault = 30 * time.Minute
)

// taskAgentSweepBatch bounds the runs one tick times out.
const taskAgentSweepBatch = 100

// taskTokenNoticePct is the share of the D7 token cap that posts the notice.
const taskTokenNoticePct = 80

// taskAgentObjects are the objects an agent task may read: all of them.
var taskAgentObjects = []string{"message", "topic", "issue", "channel"}

func init() {
	taskActions["agent"] = taskAction{objects: taskAgentObjects} // no apply: runTaskBody hands it to taskAgentRun
	taskWriteHooks = append(taskWriteHooks, taskAgentTopicsWrote)
}

// ---- 1. the token cap (5.3 item 4) -------------------------------------------

// taskTokenRefusal is the D7 token cap of an agent run of t in tenant:
// "cap: tokens" at 100 % (the task pauses `cap`), else "". scope and level
// are the run cap's: the workspace's own, or the instance's (D16).
func (s *Server) taskTokenRefusal(ctx context.Context, t store.ScheduledTask, tenant, scope, level string, lim taskLimits, now time.Time) (string, error) {
	ar, ok := s.o.Store.(store.TaskAgentRuns)
	if !ok {
		return "", nil
	}
	_, month := store.BudgetWindows(now)
	used, err := ar.TaskTokensSince(ctx, scope, level, month)
	if err != nil {
		return "", err
	}
	if used*100 >= lim.TokensPerMonth*taskTokenNoticePct {
		s.taskTokenNotice(ctx, tenant, level, used, lim.TokensPerMonth, month)
	}
	if used < lim.TokensPerMonth {
		return "", nil
	}
	s.pauseTask(ctx, t, "cap")
	return "cap: tokens", nil
}

// taskTokenNotice posts the one 80 % notice of the month in tenant's
// #scheduled-runs: its id is seeded on (tenant, level, month), so a second
// post is a no-op insert, on any hub instance. An instance task's notice
// belongs in the instance workspace's channel (5.3 item 6), whose
// configuration is row S6's; until then it is the log line only.
func (s *Server) taskTokenNotice(ctx context.Context, tenant, level string, used, of int64, month time.Time) {
	log := s.o.Log.With().Str("tenant", tenant).Str("level", level).Int64("used", used).Int64("cap", of).Logger()
	if level == store.TaskLevelInstance || len(s.o.WUIKey) == 0 {
		log.Warn().Str("alert", "scheduled_tasks_tokens_low").Msg("scheduled task: token cap at 80 %")
		return
	}
	id := uid.FromSeed("scheduled-runs-tokens:" + tenant + ":" + level + ":" + month.Format("2006-01"))
	body := fmt.Sprintf("Scheduled tasks: AI tokens at %d %% of this month's cap\n\nThe agent runs of this workspace's "+
		"scheduled tasks have used %d of %d AI tokens this month (UTC). At 100 %% agent runs are skipped and their tasks "+
		"pause until the month rolls over; fixed actions go on.", taskPct(used, of), used, of)
	if err := s.postTaskNote(ctx, tenant, id, id, body, true); err != nil {
		log.Warn().Err(err).Msg("scheduled task: token notice")
	}
}

// taskPct is used as a whole percent of of (100 for a cap of 0).
func taskPct(used, of int64) int64 {
	if of <= 0 {
		return 100
	}
	return used * 100 / of
}

// ---- 2 and 3. the dispatch (4.3, D11) ----------------------------------------

// taskAgentPromptID is the prompt's msg id, seeded on the run (one per run).
func taskAgentPromptID(tenant, runID string) string {
	return uid.FromSeed("scheduled-agent:" + tenant + ":" + runID)
}

// taskAgentRun sends the prompt of rc's agent task over objs to one agent
// and leaves r running with its agent, or ends it failed with the reason.
func (s *Server) taskAgentRun(ctx context.Context, rc taskRunCtx, objs []taskObject, more bool, r *store.TaskRun) {
	ar, ok := s.o.Store.(store.TaskAgentRuns)
	if !ok || len(s.o.WUIKey) == 0 {
		r.Outcome, r.Error = "failed", "no_agent: this hub dispatches to no agent"
		return
	}
	from := s.taskAgentFrom(rc)
	pick, ok := s.taskAgentPick(ctx, rc, from)
	if !ok {
		r.Outcome, r.Error = "failed", "no_agent"
		return
	}
	topic := taskRunsTopic(rc.t.TaskID)
	if err := s.taskRunsCard(ctx, rc); err != nil {
		r.Outcome, r.Error = "failed", "prompt: "+err.Error()
		return
	}
	id := taskAgentPromptID(rc.tenant, r.RunID)
	if tok, _, detail := s.tokenBudget(ctx, rc.tenant, store.ChannelScheduledRuns, id); tok != "" {
		r.Outcome, r.Error = "failed", tok+": "+detail // spec 121 still applies (5.3 item 5)
		return
	}
	m := &msg.Message{V: s.writeVersion(), MsgID: id, TaskID: topic, TS: s.o.Now().UTC().Format(time.RFC3339),
		From: from, To: pick.agent, Kind: "task", Body: taskAgentPrompt(rc, *r, objs, more), Files: []msg.Attachment{}}
	if err := s.taskAgentStore(ctx, rc.tenant, pick, m); err != nil {
		r.Outcome, r.Error = "failed", "prompt: "+err.Error()
		return
	}
	r.Acted, r.AgentID = len(objs), pick.agent
	if err := ar.RunDispatched(ctx, *r); err != nil {
		r.Outcome, r.Error = "failed", "dispatch: "+err.Error()
		return
	}
	r.Outcome = "running"
}

// taskAgentStore signs and stores the prompt as loopStorePrompt does.
func (s *Server) taskAgentStore(ctx context.Context, tenant string, pick wuiSigning, m *msg.Message) error {
	if err := m.Validate(); err != nil {
		return err
	}
	env, err := s.dispatchEnvelope(pick.box, store.ChannelScheduledRuns, "", pick.pin, m)
	if err != nil {
		return err
	}
	_, err = s.commitRowTyped(ctx, tenant, env, m, 0, "")
	return err
}

// taskRunsCard opens rc's topic in #scheduled-runs (a no-op once open).
func (s *Server) taskRunsCard(ctx context.Context, rc taskRunCtx) error {
	topic := taskRunsTopic(rc.t.TaskID)
	card := rc.t.Name + "\n\nThe runs of the scheduled task \"" + rc.t.Name + "\": one reply per run."
	return s.postTaskNote(ctx, rc.tenant, topic, topic, card, true)
}

// taskAgentFrom is who the prompt is from: the task's owner (the prompt is
// the owner's instruction, 4.3), HUB-0 for an instance task.
func (s *Server) taskAgentFrom(rc taskRunCtx) string {
	if msg.ValidID(rc.actor.id) {
		return rc.actor.id
	}
	return s.humans.session(rc.tenant, rc.actor.id)
}

// taskAgentPick is D11's agent: the named agent when it is online, else
// the online agent seen most recently; each candidate passes a dispatch's
// checks (announced on one box, the box lock, the channel's box pins, the
// box and box-wui pins) as the owner, as loopTarget does.
func (s *Server) taskAgentPick(ctx context.Context, rc taskRunCtx, from string) (wuiSigning, bool) {
	cands := s.taskAgentsOnline(ctx, rc.tenant)
	if named := rc.t.Action.Agent; named != "" {
		slices.SortStableFunc(cands, func(a, b [2]string) int {
			return boolRank(a[0] != named) - boolRank(b[0] != named)
		})
	}
	c := &wuiConn{tenant: rc.tenant, from: from, member: rc.actor.id}
	for _, p := range cands {
		probe := msg.Message{TaskID: taskRunsTopic(rc.t.TaskID), From: from, To: p[0], Kind: "task"}
		box, pin, tok, _, _ := s.dispatchCheckIn(ctx, c, &probe, p[1], store.ChannelScheduledRuns)
		switch tok {
		case "":
			return wuiSigning{agent: p[0], box: box, pin: pin}, true
		case "wui_unpinned":
			return wuiSigning{}, false
		}
	}
	return wuiSigning{}, false
}

// boolRank is 1 for true, 0 for false.
func boolRank(b bool) int {
	if b {
		return 1
	}
	return 0
}

// taskAgentsOnline are the (agent, box) pairs of tenant online now (the
// shared presence, boxOnlineLocked), the box seen most recently first (a
// socket on this instance is seen now), then box and agent id. An agent
// its box reports as not running is left out.
func (s *Server) taskAgentsOnline(ctx context.Context, tenant string) [][2]string {
	boxes, err := s.o.Store.ViewBoxes(ctx, tenant)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Msg("scheduled task: agents online")
		return nil
	}
	now := s.o.Now()
	type seen struct {
		agent, box string
		at         time.Time
	}
	var out []seen
	s.mu.Lock()
	for _, b := range boxes {
		if b.BoxID == WUIBox || !s.boxOnlineLocked(tenant, b, now) {
			continue
		}
		at := b.LastHelloAt
		if s.boxes[[2]string{tenant, b.BoxID}] != nil {
			at = now
		}
		for _, a := range b.Agents {
			if run, said := b.Running[a]; isAgent(a) && (!said || run) {
				out = append(out, seen{a, b.BoxID, at})
			}
		}
	}
	s.mu.Unlock()
	sort.SliceStable(out, func(i, j int) bool {
		if !out[i].at.Equal(out[j].at) {
			return out[i].at.After(out[j].at)
		}
		if out[i].box != out[j].box {
			return out[i].box < out[j].box
		}
		return out[i].agent < out[j].agent
	})
	pairs := make([][2]string, len(out))
	for i, x := range out {
		pairs[i] = [2]string{x.agent, x.box}
	}
	return pairs
}

// taskAgentPrompt is the prompt: who set it and why it runs, the task's
// prompt, then each object as a link and a quote (4.3), within the body cap.
func taskAgentPrompt(rc taskRunCtx, r store.TaskRun, objs []taskObject, more bool) string {
	var b strings.Builder
	fmt.Fprintf(&b, "Scheduled task %q (run %s, %s %s), set by @%s.\n\n%s\n\nObjects (%d):\n",
		rc.t.Name, r.RunID, rc.t.TriggerKind, r.Cause, rc.t.OwnerID, strings.TrimSpace(rc.t.Action.Prompt), len(objs))
	for i, o := range objs {
		line := "\n- " + taskAgentObject(o)
		if b.Len()+len(line) > taskAgentBodyRoom {
			fmt.Fprintf(&b, "\n- and %d more", len(objs)-i)
			break
		}
		b.WriteString(line)
	}
	if more {
		fmt.Fprintf(&b, "\n\nMore than %d objects matched; the rest wait for the next run.", rc.t.MaxObjects)
	}
	b.WriteString("\n\nAnswer in this topic: your answer is the run's result.")
	return b.String()
}

// taskAgentObject is one object as a link and its quote.
func taskAgentObject(o taskObject) string {
	q := cutRunes(strings.Join(strings.Fields(o.Title), " "), taskAgentQuoteMax)
	switch o.Kind {
	case "topic":
		return fmt.Sprintf("[topic](/t/%s) in #%s: %s", o.ID, o.Channel, q)
	case "message":
		return fmt.Sprintf("[message](/m/%s) in #%s: %s", o.ID, o.Channel, q)
	case "issue":
		return fmt.Sprintf("[%s](/issues?issue=%s): %s", o.ID, o.ID, q)
	}
	return "#" + o.ID
}

// ---- 4. the answer -----------------------------------------------------------

// taskAgentTopicList is one cached answer of taskAgentTopics.
type taskAgentTopicList struct {
	topics map[string]store.ScheduledTask
	at     time.Time
}

// taskAgentTopicLists caches, per (server, tenant), the #scheduled-runs
// topics of the agent tasks that run in the workspace; every task write
// drops it (taskAgentTopicsWrote), as taskEventLists.
var taskAgentTopicLists sync.Map

// taskAgentTopicsWrote drops the cached agent topics after a task write.
func taskAgentTopicsWrote(_ context.Context, s *Server, tenant string) {
	taskAgentTopicLists.Range(func(k, _ any) bool {
		if kk := k.([2]any); kk[0] == s && (tenant == "" || kk[1] == tenant) {
			taskAgentTopicLists.Delete(k)
		}
		return true
	})
}

// taskAgentTopicsCached is the fresh cached answer, ok false when none.
func (s *Server) taskAgentTopicsCached(tenant string) (map[string]store.ScheduledTask, bool) {
	v, ok := taskAgentTopicLists.Load([2]any{s, tenant})
	if !ok {
		return nil, false
	}
	l := v.(taskAgentTopicList)
	if s.o.Now().Sub(l.at) >= taskEventTTL {
		return nil, false
	}
	return l.topics, true
}

// taskAgentTopics is topic -> agent task for tenant: its own agent tasks
// and the instance's that run in it, in any state (a paused task's run in
// flight still takes its answer).
func (s *Server) taskAgentTopics(ctx context.Context, ts store.ScheduledTaskStore, tenant string) map[string]store.ScheduledTask {
	if l, ok := s.taskAgentTopicsCached(tenant); ok {
		return l
	}
	out := map[string]store.ScheduledTask{}
	for _, scope := range []string{tenant, ""} {
		l, err := ts.ListTasks(ctx, scope)
		if err != nil {
			s.o.Log.Warn().Err(err).Str("tenant", tenant).Msg("scheduled task: agent topics")
			return out // not cached: the next post reads again
		}
		for _, t := range l {
			if t.ActionKind == "agent" && (scope != "" || len(t.InstanceTenants) == 0 || slices.Contains(t.InstanceTenants, tenant)) {
				out[taskRunsTopic(t.TaskID)] = t
			}
		}
	}
	taskAgentTopicLists.Store([2]any{s, tenant}, taskAgentTopicList{out, s.o.Now()})
	return out
}

// taskAgentReplyPost is the answer hand-off of the stored-post hook
// (taskEventPost): an agent's post in an agent task's topic closes that
// task's running run of that agent. A warm cache that holds no such topic
// costs nothing; the rest runs off the request path.
func (s *Server) taskAgentReplyPost(tenant string, m *msg.Message) {
	ts := s.taskStore()
	if ts == nil || m == nil || !isAgent(m.From) {
		return
	}
	if l, ok := s.taskAgentTopicsCached(tenant); ok {
		if _, hit := l[m.TaskID]; !hit {
			return
		}
	}
	topic, id, from, body := m.TaskID, m.MsgID, m.From, m.Body
	s.taskEventGo(func(ctx context.Context) {
		s.taskAgentReply(ctx, ts, tenant, topic, id, from, body)
	})
}

// taskAgentReply closes the running run of the task whose topic is topic
// when from is its agent: `ok`, with the answer as its result.
func (s *Server) taskAgentReply(ctx context.Context, ts store.ScheduledTaskStore, tenant, topic, id, from, body string) {
	t, ok := s.taskAgentTopics(ctx, ts, tenant)[topic]
	if !ok {
		return
	}
	runs, err := ts.ListRuns(ctx, tenant, t.TaskID, 10)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("task", t.TaskID).Msg("scheduled task: agent answer")
		return
	}
	for _, r := range runs {
		if r.Outcome == "running" && r.AgentID == from {
			s.taskAgentClose(ctx, t, r, "ok", "", &taskAgentAnswer{id, body})
			return
		}
	}
}

// taskAgentAnswer is the agent's post that answered a run.
type taskAgentAnswer struct{ msgID, body string }

// taskAgentClose ends the running agent run r of t once (CloseAgentRun),
// with its tokens from the ledger when it was answered, then posts the
// result and keeps the task's fail streak (finishTaskRun).
func (s *Server) taskAgentClose(ctx context.Context, t store.ScheduledTask, r store.TaskRun, outcome, reason string, ans *taskAgentAnswer) {
	ar, ok := s.o.Store.(store.TaskAgentRuns)
	if !ok {
		return
	}
	r.Outcome, r.Error, r.EndedAt = outcome, reason, s.o.Now().UTC()
	if ans != nil {
		r.Tokens = s.taskAgentTokens(ctx, r)
	}
	if len(s.o.WUIKey) > 0 {
		r.ResultMsgID = uid.FromSeed("scheduled-run:" + r.TenantID + ":" + r.RunID)
	}
	closed, err := ar.CloseAgentRun(ctx, r)
	if err != nil || !closed {
		if err != nil {
			s.o.Log.Warn().Err(err).Str("task", t.TaskID).Str("run", r.RunID).Msg("scheduled task: close agent run")
		}
		return
	}
	if r.ResultMsgID != "" {
		body := taskAgentResult(t, r, ans, s.taskAgentTimeout(ctx))
		if err := s.postTaskNote(ctx, r.TenantID, taskRunsTopic(t.TaskID), r.ResultMsgID, body, false); err != nil {
			s.o.Log.Warn().Err(err).Str("task", t.TaskID).Msg("scheduled task: agent result post")
		}
	}
	s.finishTaskRun(ctx, t, &r)
}

// taskAgentTokens is the tokens of the turn the answer closed: the ledger
// rows meterTurn wrote for (prompt, agent); 0 when none are metered.
func (s *Server) taskAgentTokens(ctx context.Context, r store.TaskRun) int64 {
	ul, ok := s.o.Store.(store.UsageLedger)
	if !ok {
		return 0
	}
	l, err := ul.TurnLedger(ctx, r.TenantID, turnLedgerID(taskAgentPromptID(r.TenantID, r.RunID), r.AgentID))
	if err != nil || !l.Metered() {
		return 0
	}
	return l.Tokens
}

// taskAgentResult is the HUB-0 result of an agent run (6.1).
func taskAgentResult(t store.ScheduledTask, r store.TaskRun, ans *taskAgentAnswer, timeout time.Duration) string {
	head := fmt.Sprintf("Run of %s (%s %s): %s, matched %d, sent to @%s.", t.Name, t.TriggerKind, r.Cause, r.Outcome, r.Matched, r.AgentID)
	if ans == nil {
		return head + fmt.Sprintf("\n\nNo answer within %d minutes (%s).", int(timeout/time.Minute), r.Error)
	}
	quote := "> " + strings.ReplaceAll(cutRunes(strings.TrimSpace(ans.body), taskAgentAnswerMax), "\n", "\n> ")
	return head + fmt.Sprintf("\n\nThe [answer](/m/%s), %d tokens:\n\n%s", ans.msgID, r.Tokens, quote)
}

// ---- 5. the timeout (4.6) ----------------------------------------------------

// taskAgentTimeout is tasks.agent_run_timeout_min of the instance (5.1),
// 30 minutes when unset or not a positive number.
func (s *Server) taskAgentTimeout(ctx context.Context) time.Duration {
	ts := s.taskStore()
	if ts == nil {
		return taskAgentTimeoutDefault
	}
	raw, ok, err := ts.HubSetting(ctx, taskAgentTimeoutKey)
	var n int
	if err != nil || !ok || json.Unmarshal(raw, &n) != nil || n <= 0 {
		return taskAgentTimeoutDefault
	}
	return time.Duration(n) * time.Minute
}

// taskAgentTimeouts closes `failed` `no_answer` every agent run still
// running past the timeout (the ticker's sweep); it answers how many.
func (s *Server) taskAgentTimeouts(ctx context.Context, now time.Time) int {
	ar, ok := s.o.Store.(store.TaskAgentRuns)
	ts := s.taskStore()
	if !ok || ts == nil {
		return 0
	}
	runs, err := ar.RunningAgentRuns(ctx, now.Add(-s.taskAgentTimeout(ctx)), taskAgentSweepBatch)
	if err != nil {
		if !stopped(ctx, &s.o.Log, "scheduled task: agent timeouts", "", "", err) { // SPL-8721
			s.o.Log.Warn().Err(err).Msg("scheduled task: agent timeouts")
		}
		return 0
	}
	for _, r := range runs {
		owner := r.TenantID
		if r.Level == store.TaskLevelInstance {
			owner = ""
		}
		t, err := ts.GetTask(ctx, owner, r.TaskID)
		if err != nil {
			t = store.ScheduledTask{TenantID: owner, TaskID: r.TaskID, Level: r.Level, Name: r.TaskID}
		}
		s.taskAgentClose(ctx, t, r, "failed", "no_answer", nil)
	}
	return len(runs)
}
