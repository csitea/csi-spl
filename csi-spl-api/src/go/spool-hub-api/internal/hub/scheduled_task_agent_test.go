package hub

import (
	"context"
	"crypto/ed25519"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 187 row S5 (SPL-7446): the agent action, the token cap, the answer
// hand-off and the timeout, over the S3 rig (store.Memory, or Postgres with
// SPOOL_TEST_PG_DSN). The cells of the build table (9, row S5) each have a
// test below.
//
// RED CONTROL (5.3 item 4, a fixed run spends no tokens): in
// scheduled_task_limits.go taskRunRefusal, drop the
// `if t.ActionKind == "agent"` guard around taskTokenRefusal, and
// TestScheduledTaskAgentTokenCap fails: the fixed run is `skipped`
// `cap: tokens` at 100 %.

// agentBox announces agents on box, pins it and marks it seen at seen
// (zero: never seen, so offline); box-wui is pinned once.
func (r *taskRig) agentBox(t *testing.T, box string, seen time.Time, agents ...string) {
	t.Helper()
	ctx := context.Background()
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := r.st.PutPin(ctx, r.tid, box, pub, false, r.clock(), r.clock()); err != nil {
		t.Fatal(err)
	}
	if err := r.st.SetRoster(ctx, r.tid, box, agents, r.clock()); err != nil {
		t.Fatal(err)
	}
	if !seen.IsZero() {
		if err := r.st.TouchBox(ctx, r.tid, box, seen); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := r.st.GetPin(ctx, r.tid, WUIBox); err != nil {
		if err := r.st.PutPin(ctx, r.tid, WUIBox, r.s.wuiPub(), false, r.clock(), r.clock()); err != nil {
			t.Fatal(err)
		}
	}
}

// agentTask saves an agent task over the topics of #ops naming agent; it is
// deleted when the test ends.
func (r *taskRig) agentTask(t *testing.T, agent string) store.ScheduledTask {
	t.Helper()
	return r.dropAtEnd(t, r.task(t, "HUM-1", "topic", []string{"ops"}, "", "agent",
		store.TaskActionSpec{Prompt: "Summarise these topics.", Agent: agent}))
}

// dropAtEnd deletes tk when the test ends. On Postgres every test shares one
// database and a tick claims the due tasks of every workspace, so a task left
// active is claimed by a later test's tick (TestScheduledTaskMissedTickRunsOnce
// then counts it).
func (r *taskRig) dropAtEnd(t *testing.T, tk store.ScheduledTask) store.ScheduledTask {
	t.Helper()
	t.Cleanup(func() {
		if err := r.ts.SetTaskState(context.Background(), r.tid, tk.TaskID, store.TaskDeleted, "", r.clock()); err != nil {
			t.Errorf("delete %s at the test end: %v", tk.TaskID, err)
		}
	})
	return tk
}

// runOf is tk's run runID as stored.
func (r *taskRig) runOf(t *testing.T, tk store.ScheduledTask, runID string) store.TaskRun {
	t.Helper()
	for _, run := range r.runsOf(t, tk) {
		if run.RunID == runID {
			return run
		}
	}
	t.Fatalf("no run %s", runID)
	return store.TaskRun{}
}

// seedRuns stores n finished runs of tk started now with tokens each.
func (r *taskRig) seedRuns(t *testing.T, tk store.ScheduledTask, n int, tokens int64) {
	t.Helper()
	for i := 0; i < n; i++ {
		r.n++
		run := store.TaskRun{TenantID: r.tid, TaskID: tk.TaskID, Cause: "seed-" + uid.Hex(6), Outcome: "ok",
			Tokens: tokens, StartedAt: r.clock()}
		if ok, err := r.ts.StartRun(context.Background(), run); !ok || err != nil {
			t.Fatalf("seed run: %v %v", ok, err)
		}
	}
}

// The prompt reaches the named agent as ONE task in the task's topic with
// the objects quoted; the run waits; the agent's answer closes it `ok`
// with the turn's tokens, and the result quotes the answer.
func TestScheduledTaskAgentNamedAnswers(t *testing.T) {
	r := newTaskRig(t)
	r.agentBox(t, "box-a", r.clock(), "c-001")
	r.agentBox(t, "box-b", r.clock().Add(-time.Second), "c-002")
	topic := r.post(t, "ops", "", "HUM-2", "the backup job failed twice tonight")
	tk := r.agentTask(t, "c-002")
	run := r.run(tk)
	if run.Outcome != "running" || run.AgentID != "c-002" || run.Matched != 1 || run.Acted != 1 {
		t.Fatalf("dispatched run %+v", run)
	}
	if got := r.runOf(t, tk, run.RunID); got.Outcome != "running" || got.AgentID != "c-002" || !got.EndedAt.IsZero() {
		t.Fatalf("stored while waiting: %+v", got)
	}
	prompt := r.reply(t, tk, taskAgentPromptID(r.tid, run.RunID))
	var tasks int
	for _, m := range r.replies(t, tk) {
		if m.Kind == "task" {
			tasks++
		}
	}
	if tasks != 1 || prompt.Kind != "task" || prompt.ToID != "c-002" || prompt.FromID != "HUM-1" ||
		!strings.Contains(prompt.Body, "Summarise these topics.") || !strings.Contains(prompt.Body, "/t/"+topic) ||
		!strings.Contains(prompt.Body, "the backup job failed twice tonight") {
		t.Fatalf("%d task messages; prompt %+v", tasks, prompt)
	}
	if mp, ok := r.st.(interface{ PutModelPrice(store.ModelPrice) }); ok { // Memory: price the turn the answer closes
		mp.PutModelPrice(store.ModelPrice{Provider: "anthropic", Model: "m", Kind: "llm_tokens_in", MicrosPerMillion: 1, Currency: "EUR", ValidFrom: r.clock().Add(-time.Hour)})
		mp.PutModelPrice(store.ModelPrice{Provider: "anthropic", Model: "m", Kind: "llm_tokens_out", MicrosPerMillion: 1, Currency: "EUR", ValidFrom: r.clock().Add(-time.Hour)})
		ref := store.TurnRef{TurnID: turnLedgerID(prompt.MsgID, "c-002"), ChannelID: store.ChannelScheduledRuns, AgentID: "c-002", At: r.clock()}
		if _, err := r.st.(store.UsageLedger).MeterTurn(context.Background(), r.tid, store.TurnUsage{TurnRef: ref,
			Provider: "anthropic", Model: "m", TokensIn: 900, TokensOut: 300}); err != nil {
			t.Fatal(err)
		}
	}
	r.hookPost(t, store.ChannelScheduledRuns, taskRunsTopic(tk.TaskID), "c-001", "not my run") // another agent: no answer
	if got := r.runOf(t, tk, run.RunID); got.Outcome != "running" {
		t.Fatalf("another agent's post closed the run: %+v", got)
	}
	answer := r.hookPost(t, store.ChannelScheduledRuns, taskRunsTopic(tk.TaskID), "c-002", "One failure: the backup job.")
	got := r.runOf(t, tk, run.RunID)
	if got.Outcome != "ok" || got.AgentID != "c-002" || got.EndedAt.IsZero() || got.ResultMsgID == "" {
		t.Fatalf("answered run %+v", got)
	}
	if _, mem := r.st.(*store.Memory); mem && got.Tokens != 1200 {
		t.Fatalf("tokens %d, want the turn's 1200", got.Tokens)
	}
	res := r.reply(t, tk, got.ResultMsgID)
	if res.FromID != PublicNoticeFrom || !strings.Contains(res.Body, "/m/"+answer) || !strings.Contains(res.Body, "One failure: the backup job.") {
		t.Fatalf("result post %+v", res)
	}
	r.hookPost(t, store.ChannelScheduledRuns, taskRunsTopic(tk.TaskID), "c-002", "a second answer")
	if again := r.runOf(t, tk, run.RunID); again.Outcome != "ok" || again.ResultMsgID != got.ResultMsgID {
		t.Fatalf("a second answer changed the run: %+v", again)
	}
}

// The named agent offline: the online agent seen most recently runs it and
// agent_id says which. None online: `failed` `no_agent` (D11).
func TestScheduledTaskAgentPick(t *testing.T) {
	r := newTaskRig(t)
	r.post(t, "ops", "", "HUM-2", "a topic")
	tk := r.agentTask(t, "c-002")
	r.agentBox(t, "box-b", time.Time{}, "c-002") // never seen: offline
	if run := r.run(tk); run.Outcome != "failed" || run.Error != "no_agent" {
		t.Fatalf("none online: %+v", run)
	}
	r.agentBox(t, "box-a", r.clock().Add(-20*time.Second), "c-001")
	r.agentBox(t, "box-c", r.clock().Add(-5*time.Second), "c-003")
	if run := r.run(tk); run.Outcome != "running" || run.AgentID != "c-003" {
		t.Fatalf("named offline: %+v, want the most recently seen c-003", run)
	}
}

// No answer within the timeout closes the run `failed` `no_answer` and
// posts it; an answer after that changes nothing.
func TestScheduledTaskAgentNoAnswer(t *testing.T) {
	r := newTaskRig(t)
	r.agentBox(t, "box-a", r.clock(), "c-001")
	r.post(t, "ops", "", "HUM-2", "a topic")
	tk := r.agentTask(t, "")
	run := r.run(tk)
	if run.Outcome != "running" {
		t.Fatalf("dispatch: %+v", run)
	}
	r.advance(29 * time.Minute)
	if n := r.s.taskAgentTimeouts(context.Background(), r.clock()); n != 0 {
		t.Fatalf("timed out %d runs before the timeout", n)
	}
	r.advance(2 * time.Minute)
	r.s.ScheduledTaskTickOnce(context.Background())
	got := r.runOf(t, tk, run.RunID)
	if got.Outcome != "failed" || got.Error != "no_answer" || got.AgentID != "c-001" || got.ResultMsgID == "" {
		t.Fatalf("timed out run %+v", got)
	}
	if body := r.reply(t, tk, got.ResultMsgID).Body; !strings.Contains(body, "No answer within 30 minutes") {
		t.Fatalf("result post: %s", body)
	}
	r.hookPost(t, store.ChannelScheduledRuns, taskRunsTopic(tk.TaskID), "c-001", "late answer")
	if again := r.runOf(t, tk, run.RunID); again.Outcome != "failed" {
		t.Fatalf("a late answer reopened the run: %+v", again)
	}
}

// At the run cap the next agent run is skipped `cap` (D7).
func TestScheduledTaskAgentRunCap(t *testing.T) {
	r := newTaskRig(t)
	r.agentBox(t, "box-a", r.clock(), "c-001")
	r.post(t, "ops", "", "HUM-2", "a topic")
	tk := r.agentTask(t, "")
	r.seedRuns(t, tk, store.TaskRunsPerDayDefault, 0)
	if run := r.run(tk); run.Outcome != "skipped" || run.Error != "cap" {
		t.Fatalf("at the run cap: %+v, want skipped cap", run)
	}
}

// At 100 % of the token cap an agent run is skipped and its task pauses
// `cap`; a fixed run of the same workspace still runs (it spends no
// tokens, 5.3 item 4).
func TestScheduledTaskAgentTokenCap(t *testing.T) {
	r := newTaskRig(t)
	r.agentBox(t, "box-a", r.clock(), "c-001")
	r.post(t, "ops", "", "HUM-2", "a topic")
	tk := r.agentTask(t, "")
	fixed := r.dropAtEnd(t, r.task(t, "HUM-1", "topic", []string{"ops"}, "", "notify", store.TaskActionSpec{Mention: []string{"HUM-2"}}))
	r.seedRuns(t, tk, 1, store.TaskTokensPerMonthDefault)
	if run := r.run(tk); run.Outcome != "skipped" || run.Error != "cap: tokens" {
		t.Fatalf("agent run at 100 %%: %+v", run)
	}
	cur, err := r.ts.GetTask(context.Background(), r.tid, tk.TaskID)
	if err != nil || cur.State != store.TaskPaused || cur.PausedReason != "cap" {
		t.Fatalf("task after the cap: %+v %v", cur, err)
	}
	if run := r.run(fixed); run.Outcome != "ok" {
		t.Fatalf("fixed run at 100 %%: %+v, want ok", run)
	}
}

// At 80 % of the token cap the workspace gets ONE notice in
// #scheduled-runs, however many agent runs follow.
func TestScheduledTaskAgentTokenNoticeOnce(t *testing.T) {
	r := newTaskRig(t)
	r.agentBox(t, "box-a", r.clock(), "c-001")
	r.post(t, "ops", "", "HUM-2", "a topic")
	tk := r.agentTask(t, "")
	r.seedRuns(t, tk, 1, store.TaskTokensPerMonthDefault*8/10)
	for i := 0; i < 3; i++ {
		if run := r.run(tk); run.Outcome != "running" {
			t.Fatalf("run %d at 80 %%: %+v", i+1, run)
		}
	}
	_, month := store.BudgetWindows(r.clock())
	id := uid.FromSeed("scheduled-runs-tokens:" + r.tid + ":" + store.TaskLevelWorkspace + ":" + month.Format("2006-01"))
	rows, err := r.st.ViewTopic(context.Background(), r.tid, store.TopicMsgQuery{TaskID: id, Limit: 10, Now: r.clock()})
	if err != nil || len(rows) != 1 {
		t.Fatalf("notice topic rows %d %v, want 1", len(rows), err)
	}
	note, _ := r.card(t, id)
	if note.Channel != store.ChannelScheduledRuns || note.FromID != PublicNoticeFrom || !strings.Contains(note.Body, "80 %") {
		t.Fatalf("notice %+v", note)
	}
}
