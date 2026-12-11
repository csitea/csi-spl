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

// Spec 182 v0.18 (SPL-7654): silent loops hide prompt and non-blocker reply
// (0 visible posts, 0 unread), record runs in GET .../runs, and on a blocker
// reply reveal the prompt + show the reply (2 visible posts). Non-silent loops
// stay unchanged. Runs on store.Memory and, under SPOOL_TEST_PG_DSN, Postgres.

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

func (r *realLoopRig) agentSendKind(t *testing.T, kind, to, body string) string {
	t.Helper()
	res, err := action.SendCtx(context.Background(), r.a.cfg, action.SendArgs{
		From: "CLE-07", To: to, TaskID: r.task, Kind: kind, Body: body, ToBox: hub.WUIBox, Hub: r.a.c,
	})
	if err != nil {
		t.Fatalf("agent send (%s): %v", kind, err)
	}
	return res.MsgID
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

	// 1. Fire #1: human post triggers silent loop; seat replies kind "result"
	//    -> 0 extra visible posts beyond the human post, 0 unread change, run recorded as ok.
	r.wuiPost(t, w, uuidV4(), "", "trigger 1")
	r.wuiBarrier(t, w)
	afterTrigger1 := len(r.visibleRows(t))
	totalAfterTrigger1 := r.lobbyTotal(t)

	okReplyID := r.agentSendKind(t, "result", "ALL-0", "keep-alive ok 200")
	r.barrier(t)
	if got := len(r.visibleRows(t)); got != afterTrigger1 {
		t.Fatalf("after silent ok reply: visible=%d, want %d (hidden)", got, afterTrigger1)
	}
	if got := r.lobbyTotal(t); got != totalAfterTrigger1 {
		t.Fatalf("after silent ok reply: channel total=%d, want %d (no unread/count change)", got, totalAfterTrigger1)
	}
	code, runsOut := call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+loopID+"/runs", "HUM-1", nil)
	runs, _ := runsOut["runs"].([]any)
	if code != http.StatusOK || len(runs) != 1 {
		t.Fatalf("GET runs after ok: %d %v", code, runsOut)
	}
	run1 := runs[0].(map[string]any)
	if run1["outcome"] != "ok" || run1["shown"] != false || run1["reply_msg_id"] != okReplyID || run1["reply_text"] != "keep-alive ok 200" {
		t.Fatalf("run 1 mismatch: %v", run1)
	}

	// 2. Fire #2: human post triggers silent loop; seat replies kind "blocker"
	//    -> stored prompt revealed + blocker reply visible (+2 visible posts), run recorded as failed/shown.
	r.wuiPost(t, w, uuidV4(), "", "trigger 2")
	r.wuiBarrier(t, w)
	afterTrigger2 := len(r.visibleRows(t))
	totalAfterTrigger2 := r.lobbyTotal(t)

	failReplyID := r.agentSendKind(t, "blocker", "ALL-0", "keep-alive failed: 503 upstream")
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

	// 3. Fire #3: no reply past 30 min -> reported as no_reply, 0 extra visible posts.
	r.wuiPost(t, w, uuidV4(), "", "trigger 3")
	r.wuiBarrier(t, w)
	afterTrigger3 := len(r.visibleRows(t))
	r.skew.Store(int64(31 * time.Minute))
	if got := len(r.visibleRows(t)); got != afterTrigger3 {
		t.Fatalf("after silent timeout: visible=%d, want %d", got, afterTrigger3)
	}
	code, runsOut = call(t, r.e, r.tid, http.MethodGet, "/v1/topics/"+r.task+"/loops/"+loopID+"/runs", "HUM-1", nil)
	runs, _ = runsOut["runs"].([]any)
	if code != http.StatusOK || len(runs) != 3 || runs[0].(map[string]any)["outcome"] != "no_reply" {
		t.Fatalf("GET runs after timeout: %d %v", code, runsOut)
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

	r.agentSendKind(t, "result", "ALL-0", "all green")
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
