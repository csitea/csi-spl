package hub_test

import (
	"context"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Spec 182 v0.18-v0.20 (SPL-7654): silent loops hide prompt and non-blocker
// reply (0 visible posts, 0 unread, 0 Flow events/keys, 0 tail fan-out). By
// default (W5/W6), the awaited seat's FIRST unmarked post after the prompt
// (inside or past the 30 min window, W2) is matched as the reply and clears
// awaiting so later posts stay visible (W3) and after_agent_reply never
// re-fires on its own answer; explicit reply_to == prompt_msg_id remains
// supported as a bonus (N1). Records no_target when no seat is online (W4),
// and on a blocker reply reveals the prompt + shows the reply (2 visible posts).
// Runs on store.Memory and, under SPOOL_TEST_PG_DSN, Postgres.

func (r *realLoopRig) visibleRows(t *testing.T) []store.ViewMsg {
	t.Helper()
	rows, err := r.st.ViewTopic(context.Background(), r.tid, store.TopicMsgQuery{
		TaskID: r.task, Limit: 50, Now: time.Now().Add(time.Duration(r.skew.Load())),
	})
	if err != nil {
		t.Fatalf("ViewTopic: %v", err)
	}
	return rows
}

func (r *realLoopRig) lobbyTotal(t *testing.T) int {
	t.Helper()
	stats, err := r.st.ViewChannelStats(context.Background(), r.tid, time.Now().Add(time.Duration(r.skew.Load())), nil, "", "")
	if err != nil {
		t.Fatalf("ViewChannelStats: %v", err)
	}
	for _, cs := range stats {
		if cs.ChannelID == store.ChannelLobby {
			return cs.Count
		}
	}
	t.Fatalf("lobby missing from ViewChannelStats: %+v", stats)
	return 0
}

func (r *realLoopRig) agentSendReply(t *testing.T, kind, to, body, replyTo string) string {
	t.Helper()
	res, err := action.SendCtx(context.Background(), r.a.cfg, action.SendArgs{
		From: "CLE-07", To: to, TaskID: r.task, Kind: kind, Body: body, ToBox: hub.WUIBox, ReplyTo: replyTo, Hub: r.a.c,
	})
	if err != nil {
		t.Fatalf("agent send (%s): %v", kind, err)
	}
	return res.MsgID
}

func (r *realLoopRig) flowOf(t *testing.T, member string) store.FlowPage {
	t.Helper()
	fe, ok := r.st.(store.FlowEvents)
	if !ok {
		t.Fatalf("%T does not implement store.FlowEvents", r.st)
	}
	p, err := fe.FlowRead(context.Background(), store.FlowQuery{
		Tenant: r.tid, Member: member, Limit: 50, Now: time.Now().Add(time.Duration(r.skew.Load())),
	})
	if err != nil {
		t.Fatalf("FlowRead(%s): %v", member, err)
	}
	return p
}

func (r *realLoopRig) newestRunPrompt(t *testing.T, loopID string) string {
	t.Helper()
	code, out := call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+loopID+"/runs", "HUM-1", nil)
	runs, _ := out["runs"].([]any)
	if code != http.StatusOK || len(runs) == 0 {
		t.Fatalf("GET runs for prompt id: %d %v", code, out)
	}
	pid, _ := runs[0].(map[string]any)["prompt_msg_id"].(string)
	if pid == "" {
		t.Fatalf("newest run missing prompt_msg_id: %v", runs[0])
	}
	return pid
}

func assertFlowUnchanged(t *testing.T, label, member string, before, after store.FlowPage, hiddenMsgID, taskID string) {
	t.Helper()
	for _, ev := range after.Events {
		if ev.MsgID == hiddenMsgID {
			t.Fatalf("%s: W1 leak: hidden reply %s in %s FlowEvents: %+v", label, hiddenMsgID, member, ev)
		}
	}
	if len(after.Events) != len(before.Events) || after.Unread != before.Unread || after.Counts != before.Counts {
		t.Fatalf("%s: W1 leak for %s: events %d->%d unread %+v->%+v counts %+v->%+v",
			label, member, len(before.Events), len(after.Events), before.Unread, after.Unread, before.Counts, after.Counts)
	}
	if after.Keys["t:"+taskID] != before.Keys["t:"+taskID] || after.Keys["ch:lobby"] != before.Keys["ch:lobby"] {
		t.Fatalf("%s: W1 keys leak for %s: before=%v after=%v", label, member, before.Keys, after.Keys)
	}
}

func viewMsgBody(t *testing.T, v store.ViewMsg) string {
	t.Helper()
	e, err := wire.ParseEnvelope(v.Env)
	if err != nil {
		t.Fatalf("ParseEnvelope: %v", err)
	}
	in, err := e.Inner()
	if err != nil {
		t.Fatalf("Inner: %v", err)
	}
	return in.Body
}

func TestTopicLoopSilentFlow(t *testing.T) {
	r := newRealLoopRig(t)
	r.a.c.Now = func() time.Time { return time.Now().Add(time.Duration(r.skew.Load())) }
	r.lobbyTopic(t)
	w := dialMember(t, r.e, r.tid, "Owner", "HUM-1")

	loopID := r.addLoop(t, map[string]any{
		"prompt":   "ping keep-alive endpoint",
		"triggers": []string{store.LoopAfterHumanReply},
		"silent":   true,
	})
	code, out := call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops", "HUM-1", nil)
	loops, _ := out["loops"].([]any)
	if code != http.StatusOK || len(loops) != 1 || loops[0].(map[string]any)["silent"] != true {
		t.Fatalf("GET loops silent: %d %v", code, out)
	}

	// 1. Fire #1 + W6 (unmarked first reply matches without --reply-to) + W1 (zero Flow leak) + W3 (later posts visible).
	r.wuiPost(t, w, uuidV4(), "", "trigger 1")
	r.wuiBarrier(t, w)
	_ = r.newestRunPrompt(t, loopID)
	visBeforeOK := len(r.visibleRows(t))
	totBeforeOK := r.lobbyTotal(t)
	flow1Before, flow2Before := r.flowOf(t, "HUM-1"), r.flowOf(t, "HUM-2")

	// Unmarked first reply by awaited seat (no --reply-to), addressing HUM-1 and @mentioning HUM-2.
	okReplyID := r.agentSendReply(t, "result", "HUM-1", "keep-alive ok 200 @HUM-2", "")
	assertFlowUnchanged(t, "silent ok to HUM-1 + @HUM-2", "HUM-1", flow1Before, r.flowOf(t, "HUM-1"), okReplyID, r.task)
	assertFlowUnchanged(t, "silent ok to HUM-1 + @HUM-2", "HUM-2", flow2Before, r.flowOf(t, "HUM-2"), okReplyID, r.task)
	r.barrier(t)
	if got := len(r.visibleRows(t)); got != visBeforeOK {
		t.Fatalf("after silent ok reply: visible=%d, want %d (hidden)", got, visBeforeOK)
	}
	if got := r.lobbyTotal(t); got != totBeforeOK {
		t.Fatalf("after silent ok reply: channel total=%d, want %d (no unread/count change)", got, totBeforeOK)
	}
	code, runsOut := call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+loopID+"/runs", "HUM-1", nil)
	runs, _ := runsOut["runs"].([]any)
	if code != http.StatusOK || len(runs) != 1 {
		t.Fatalf("GET runs after ok: %d %v", code, runsOut)
	}
	run1 := runs[0].(map[string]any)
	if run1["outcome"] != "ok" || run1["shown"] != false || run1["reply_msg_id"] != okReplyID || run1["reply_text"] != "keep-alive ok 200 @HUM-2" {
		t.Fatalf("run 1 mismatch: %v", run1)
	}

	// W3: later unmarked posts by the same seat stay VISIBLE after the wait is cleared.
	laterID := r.agentSendReply(t, "result", "ALL-0", "later real work in topic", "")
	r.barrier(t)
	if got := len(r.visibleRows(t)); got != visBeforeOK+1 {
		t.Fatalf("W3 later unmarked post: visible=%d, want %d (msg=%s)", got, visBeforeOK+1, laterID)
	}

	// 2. Fire #2: unmarked blocker reply -> reveals prompt + shows blocker (+2 visible).
	r.wuiPost(t, w, uuidV4(), "", "trigger 2")
	r.wuiBarrier(t, w)
	_ = r.newestRunPrompt(t, loopID)
	afterTrigger2 := len(r.visibleRows(t))
	totalAfterTrigger2 := r.lobbyTotal(t)

	failReplyID := r.agentSendReply(t, "blocker", "ALL-0", "keep-alive failed: 503 upstream", "")
	r.barrier(t)
	rows := r.visibleRows(t)
	if len(rows) != afterTrigger2+2 {
		t.Fatalf("after silent failure: visible=%d, want %d (prompt + reply)", len(rows), afterTrigger2+2)
	}
	revPrompt, failReply := rows[len(rows)-2], rows[len(rows)-1]
	if body := viewMsgBody(t, revPrompt); !strings.Contains(body, "ping keep-alive endpoint") || failReply.MsgID != failReplyID {
		t.Fatalf("revealed pair mismatch: prompt=%q reply=%s (want %s)", body, failReply.MsgID, failReplyID)
	}
	if got := r.lobbyTotal(t); got != totalAfterTrigger2+2 {
		t.Fatalf("after silent failure: channel total=%d, want %d", got, totalAfterTrigger2+2)
	}
	code, runsOut = call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+loopID+"/runs", "HUM-1", nil)
	runs, _ = runsOut["runs"].([]any)
	if code != http.StatusOK || len(runs) != 2 {
		t.Fatalf("GET runs after fail: %d %v", code, runsOut)
	}
	run2 := runs[0].(map[string]any)
	if run2["outcome"] != "failed" || run2["shown"] != true || run2["reply_msg_id"] != failReplyID || run2["prompt_msg_id"] != revPrompt.MsgID {
		t.Fatalf("run 2 mismatch: %v", run2)
	}

	// 3. Fire #3 + W2: after 30 min window, reported as no_reply; then a late unmarked ok reply
	//    is STILL hidden (0 visible, 0 Flow) and finishes the run as ok, and a post after it stays visible.
	r.wuiPost(t, w, uuidV4(), "", "trigger 3")
	r.wuiBarrier(t, w)
	_ = r.newestRunPrompt(t, loopID)
	afterTrigger3 := len(r.visibleRows(t))
	r.skew.Store(int64(31 * time.Minute))
	code, runsOut = call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+loopID+"/runs", "HUM-1", nil)
	runs, _ = runsOut["runs"].([]any)
	if code != http.StatusOK || len(runs) != 3 || runs[0].(map[string]any)["outcome"] != "no_reply" {
		t.Fatalf("GET runs after timeout: %d %v", code, runsOut)
	}
	flow1Late := r.flowOf(t, "HUM-1")
	lateOKID := r.agentSendReply(t, "result", "ALL-0", "late keep-alive ok 200", "")
	assertFlowUnchanged(t, "W2 late silent ok", "HUM-1", flow1Late, r.flowOf(t, "HUM-1"), lateOKID, r.task)
	r.barrier(t)
	if got := len(r.visibleRows(t)); got != afterTrigger3 {
		t.Fatalf("W2 late ok reply leaked: visible=%d, want %d", got, afterTrigger3)
	}
	code, runsOut = call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+loopID+"/runs", "HUM-1", nil)
	run3 := runsOut["runs"].([]any)[0].(map[string]any)
	if run3["outcome"] != "ok" || run3["shown"] != false || run3["reply_msg_id"] != lateOKID {
		t.Fatalf("W2 late run not finished ok: %v", run3)
	}
	_ = r.agentSendReply(t, "result", "ALL-0", "post after late silent ok", "")
	r.barrier(t)
	if got := len(r.visibleRows(t)); got != afterTrigger3+1 {
		t.Fatalf("post after late silent ok: visible=%d, want %d", got, afterTrigger3+1)
	}

	// 4. Fire #4: bonus explicit reply_to matching: wrong reply_to stays visible & leaves run running;
	//    matching reply_to = prompt4 hides the ok reply and finishes the run.
	r.wuiPost(t, w, uuidV4(), "", "trigger 4")
	r.wuiBarrier(t, w)
	prompt4 := r.newestRunPrompt(t, loopID)
	afterTrigger4 := len(r.visibleRows(t))
	_ = r.agentSendReply(t, "result", "ALL-0", "unrelated work with other reply_to", uuidV4())
	r.barrier(t)
	if got := len(r.visibleRows(t)); got != afterTrigger4+1 {
		t.Fatalf("bonus other reply_to: visible=%d, want %d", got, afterTrigger4+1)
	}
	code, runsOut = call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+loopID+"/runs", "HUM-1", nil)
	if code != http.StatusOK || runsOut["runs"].([]any)[0].(map[string]any)["outcome"] != "running" {
		t.Fatalf("bonus other reply_to finished run: %d %v", code, runsOut)
	}
	ok4 := r.agentSendReply(t, "result", "ALL-0", "explicit reply_to ok", prompt4)
	r.barrier(t)
	if got := len(r.visibleRows(t)); got != afterTrigger4+1 {
		t.Fatalf("bonus matching reply_to ok leaked: visible=%d, want %d", got, afterTrigger4+1)
	}
	code, runsOut = call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+loopID+"/runs", "HUM-1", nil)
	run4 := runsOut["runs"].([]any)[0].(map[string]any)
	if run4["outcome"] != "ok" || run4["shown"] != false || run4["reply_msg_id"] != ok4 {
		t.Fatalf("run 4 mismatch: %v", run4)
	}
}

// W5 + W6 probe (c-022 TestReviewProbeSilentUnmarkedAnswerRefires):
// A silent after_agent_reply loop must fire the exact same number of times as a
// non-silent one on 4 unmarked seat replies (2 fires: fire, answer, fire, answer),
// never re-firing on its own answer. Also verifies that an explicit non-matching
// reply_to still clears Awaiting==From in loopAwaited (W5 guard).
// RED CONTROL: revert findAwaitedSilentRun (or loopAwaited's Awaiting==From fallback)
// and silent fires jumps to 4 instead of 2.
func TestReviewProbeSilentUnmarkedAnswerRefires(t *testing.T) {
	run := func(t *testing.T, silent bool, replyToEach func() string) (fires int, visibleDelta int, runsCount int) {
		t.Helper()
		r := newRealLoopRig(t)
		r.lobbyTopic(t)
		loopID := r.addLoop(t, map[string]any{
			"prompt":   "after-reply check",
			"triggers": []string{store.LoopAfterAgentReply},
			"silent":   silent,
		})
		baseVis := len(r.visibleRows(t))
		for i := range 4 {
			r.agentSendReply(t, "result", "ALL-0", "seat reply "+string(rune('1'+i)), replyToEach())
			r.barrier(t)
		}
		code, out := call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops", "HUM-1", nil)
		if code != http.StatusOK {
			t.Fatalf("GET loops: %d %v", code, out)
		}
		loops := out["loops"].([]any)
		fires = int(loops[0].(map[string]any)["fires_in_hour"].(float64))
		visibleDelta = len(r.visibleRows(t)) - baseVis
		code, rOut := call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+loopID+"/runs", "HUM-1", nil)
		if code != http.StatusOK {
			t.Fatalf("GET runs: %d %v", code, rOut)
		}
		runsCount = len(rOut["runs"].([]any))
		return fires, visibleDelta, runsCount
	}

	t.Run("unmarked_4_replies_parity", func(t *testing.T) {
		nonSilentFires, nonSilentVis, _ := run(t, false, func() string { return "" })
		silentFires, silentVis, silentRuns := run(t, true, func() string { return "" })
		if nonSilentFires != 2 || silentFires != nonSilentFires {
			t.Fatalf("W5/W6 fire count mismatch: non-silent=%d silent=%d (want both 2)", nonSilentFires, silentFires)
		}
		if nonSilentVis != 4 || silentVis != 2 {
			t.Fatalf("visible delta mismatch: non-silent=%d (want 4), silent=%d (want 2: 2 triggers visible, 2 ok answers hidden)", nonSilentVis, silentVis)
		}
		if silentRuns != 2 {
			t.Fatalf("silent runs=%d, want 2", silentRuns)
		}
	})

	t.Run("unmatched_reply_to_still_clears_wait", func(t *testing.T) {
		silentFires, silentVis, _ := run(t, true, uuidV4)
		if silentFires != 2 {
			t.Fatalf("W5 loopAwaited guard failed: silent fires=%d with non-matching reply_to, want 2", silentFires)
		}
		if silentVis != 4 {
			t.Fatalf("explicit non-matching reply_to posts should stay visible: got %d, want 4", silentVis)
		}
	})
}

func TestTopicLoopSilentNoTarget(t *testing.T) {
	r := newRealLoopRig(t)
	// Open a lobby topic with NO agent post and NO announced agent in the topic.
	w := dialMember(t, r.e, r.tid, "Owner", "HUM-1")
	r.task = uuidV4()
	putCard(t, r.e, r.tid, r.task, "", "HUM-1", hub.WUIBox, 1, time.Now().UTC().Add(-time.Minute))

	loopID := r.addLoop(t, map[string]any{
		"prompt":   "silent check without seat",
		"triggers": []string{store.LoopAfterHumanReply},
		"silent":   true,
	})
	r.wuiPost(t, w, uuidV4(), "", "trigger with no target seat")
	r.wuiBarrier(t, w)

	code, runsOut := call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+loopID+"/runs", "HUM-1", nil)
	runs, _ := runsOut["runs"].([]any)
	if code != http.StatusOK || len(runs) != 1 {
		t.Fatalf("W4 no_target runs: %d %v, want 1 run", code, runsOut)
	}
	nt := runs[0].(map[string]any)
	if nt["outcome"] != "no_target" || nt["shown"] != false || nt["agent_id"] != "" || nt["prompt_text"] != "silent check without seat" {
		t.Fatalf("W4 no_target run mismatch: %v", nt)
	}
	if _, hasPrompt := nt["prompt_msg_id"]; hasPrompt {
		t.Fatalf("W4 no_target run should omit prompt_msg_id: %v", nt)
	}
}

func TestTopicLoopSilentTwoLoops(t *testing.T) {
	r := newRealLoopRig(t)
	r.lobbyTopic(t)
	w := dialMember(t, r.e, r.tid, "Owner", "HUM-1")

	l1 := r.addLoop(t, map[string]any{
		"prompt":   "silent loop one",
		"triggers": []string{store.LoopAfterHumanReply},
		"silent":   true,
	})
	l2 := r.addLoop(t, map[string]any{
		"prompt":   "silent loop two",
		"triggers": []string{store.LoopAfterHumanReply},
		"silent":   true,
	})
	r.wuiPost(t, w, uuidV4(), "", "trigger both")
	r.wuiBarrier(t, w)
	p1, p2 := r.newestRunPrompt(t, l1), r.newestRunPrompt(t, l2)
	vis := len(r.visibleRows(t))

	// N1: reply to P1 finishes ONLY L1 (hidden); L2 stays running.
	ok1 := r.agentSendReply(t, "result", "ALL-0", "loop one ok", p1)
	r.barrier(t)
	if got := len(r.visibleRows(t)); got != vis {
		t.Fatalf("N1 reply to P1 visible=%d, want %d", got, vis)
	}
	_, out1 := call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+l1+"/runs", "HUM-1", nil)
	_, out2 := call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+l2+"/runs", "HUM-1", nil)
	if out1["runs"].([]any)[0].(map[string]any)["outcome"] != "ok" || out1["runs"].([]any)[0].(map[string]any)["reply_msg_id"] != ok1 {
		t.Fatalf("N1 loop 1 not finished ok: %v", out1)
	}
	if out2["runs"].([]any)[0].(map[string]any)["outcome"] != "running" {
		t.Fatalf("N1 loop 2 wrongly finished by P1 reply: %v", out2)
	}

	// Reply blocker to P2 reveals ONLY P2 + blocker; L1 stays ok/hidden.
	fail2 := r.agentSendReply(t, "blocker", "ALL-0", "loop two failed", p2)
	r.barrier(t)
	rows := r.visibleRows(t)
	if len(rows) != vis+2 || rows[len(rows)-2].MsgID != p2 || rows[len(rows)-1].MsgID != fail2 {
		t.Fatalf("N1 blocker on P2 revealed wrong rows: len=%d want %d", len(rows), vis+2)
	}
	_, out2 = call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+l2+"/runs", "HUM-1", nil)
	if out2["runs"].([]any)[0].(map[string]any)["outcome"] != "failed" || out2["runs"].([]any)[0].(map[string]any)["shown"] != true {
		t.Fatalf("N1 loop 2 not finished failed: %v", out2)
	}

	// Unmarked two-loop flow: 2nd trigger fires both again; 2 unmarked ok replies finish both (1 each, hidden),
	// and a 3rd unmarked post stays visible.
	r.wuiPost(t, w, uuidV4(), "", "trigger both unmarked")
	r.wuiBarrier(t, w)
	vis2 := len(r.visibleRows(t))
	_ = r.agentSendReply(t, "result", "ALL-0", "unmarked ok A", "")
	_ = r.agentSendReply(t, "result", "ALL-0", "unmarked ok B", "")
	r.barrier(t)
	if got := len(r.visibleRows(t)); got != vis2 {
		t.Fatalf("two loops unmarked ok replies leaked: visible=%d, want %d", got, vis2)
	}
	_, out1 = call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+l1+"/runs", "HUM-1", nil)
	_, out2 = call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+l2+"/runs", "HUM-1", nil)
	if out1["runs"].([]any)[0].(map[string]any)["outcome"] != "ok" || out2["runs"].([]any)[0].(map[string]any)["outcome"] != "ok" {
		t.Fatalf("two loops unmarked replies did not finish both: l1=%v l2=%v", out1, out2)
	}
	_ = r.agentSendReply(t, "result", "ALL-0", "third unmarked visible post", "")
	r.barrier(t)
	if got := len(r.visibleRows(t)); got != vis2+1 {
		t.Fatalf("third unmarked post after both finished: visible=%d, want %d", got, vis2+1)
	}
}

func TestTopicLoopNonSilentUnchanged(t *testing.T) {
	r := newRealLoopRig(t)
	r.lobbyTopic(t)
	w := dialMember(t, r.e, r.tid, "Owner", "HUM-1")

	loopID := r.addLoop(t, map[string]any{
		"prompt":   "status update",
		"triggers": []string{store.LoopAfterHumanReply},
	})
	r.wuiPost(t, w, uuidV4(), "", "check status")
	r.wuiBarrier(t, w)
	afterTrigger := len(r.visibleRows(t))

	r.agentSendReply(t, "result", "ALL-0", "all green", "")
	r.barrier(t)
	// Non-silent loop: reply IS shown (+1), prompt stays hidden.
	if got := len(r.visibleRows(t)); got != afterTrigger+1 {
		t.Fatalf("non-silent reply: visible=%d, want %d", got, afterTrigger+1)
	}
	code, runsOut := call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+loopID+"/runs", "HUM-1", nil)
	runs, _ := runsOut["runs"].([]any)
	if code != http.StatusOK || len(runs) != 0 {
		t.Fatalf("non-silent loop recorded silent runs: %d %v", code, runsOut)
	}
}

func TestTopicLoopSilentPermissionsAndDemo(t *testing.T) {
	r := newRealLoopRig(t)
	r.lobbyTopic(t)
	loopID := r.addLoop(t, map[string]any{
		"prompt":   "quiet health check",
		"triggers": []string{store.LoopEveryHour},
		"silent":   true,
	})
	if code, _ := call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+uuidV4()+"/runs", "HUM-1", nil); code != http.StatusNotFound {
		t.Fatalf("unknown loop runs: got %d, want 404", code)
	}
	ctx := context.Background()
	policy := store.ArchivePolicyAdmins
	if err := r.st.(store.TenantSettings).SetTenantConfig(ctx, r.tid, store.TenantConfigPatch{TopicArchivePolicy: &policy}); err != nil {
		t.Fatalf("SetTenantConfig: %v", err)
	}
	if code, _ := call(t, r.e, r.tid, http.MethodPut, "/v1/topics/"+r.task+"/loops/"+loopID, "HUM-2", map[string]any{"silent": false}); code != http.StatusForbidden {
		t.Fatalf("dev toggle silent under admins: got %d, want 403", code)
	}
	if code, _ := call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+loopID+"/runs", "HUM-2", nil); code != http.StatusOK {
		t.Fatalf("dev read runs: got %d, want 200", code)
	}
	// Real demo workspace: demo visitor reads loops (may_edit=false) and runs (200),
	// and is refused on writes with 403 demo_read_only.
	e, demo := demoEnv(t)
	admin, visitor := seat(t, e, demo, rbac.Admin), seat(t, e, demo, rbac.DemoUser)
	taskID := uuidV4()
	dCard := store.Message{
		TenantID: demo, MsgID: taskID, TaskID: taskID, Channel: store.ChannelLobby, IsParent: 1,
		FromBox: hub.WUIBox, FromID: admin, ToBox: hub.WUIBox, ToID: "ALL-0", Kind: "msg", Body: "demo topic",
		Files: []byte(`[]`), Msg: []byte(`{"v":1}`), EnvSig: "sig", Env: []byte(`{"v":1}`),
		TS: time.Now().UTC(), ReceivedAt: time.Now().UTC(), ExpiresAt: time.Now().UTC().Add(time.Hour),
	}
	if _, err := e.st.InsertMessage(ctx, dCard); err != nil {
		t.Fatalf("demo seed topic: %v", err)
	}
	code, added := call(t, e, demo, http.MethodPost, "/v1/topics/"+taskID+"/loops", admin, map[string]any{
		"prompt": "demo silent", "triggers": []string{store.LoopEveryHour}, "silent": true,
	})
	if code != http.StatusCreated {
		t.Fatalf("demo admin add loop: %d %v", code, added)
	}
	dLoopID := added["loop_id"].(string)
	code, out := call(t, e, demo, http.MethodGet, "/v1/topics/"+taskID+"/loops", visitor, nil)
	if code != http.StatusOK || out["may_edit"] != false {
		t.Fatalf("demo GET loops: %d %v, want 200 may_edit=false", code, out)
	}
	if code, _ := call(t, e, demo, http.MethodGet, "/v1/topics/"+taskID+"/loops/"+dLoopID+"/runs", visitor, nil); code != http.StatusOK {
		t.Fatalf("demo GET runs: got %d, want 200", code)
	}
	if code, out := call(t, e, demo, http.MethodPut, "/v1/topics/"+taskID+"/loops/"+dLoopID, visitor, map[string]any{"silent": false}); code != http.StatusForbidden || out["error"] != "demo_read_only" {
		t.Fatalf("demo PUT silent: %d %v, want 403 demo_read_only", code, out)
	}
}
