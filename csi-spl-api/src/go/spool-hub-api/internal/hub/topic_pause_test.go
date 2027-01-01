package hub_test

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 179 row B2 (SPL-6770): PUT / DELETE /v1/topics/{task_id}/pause, the
// directive post (layer B1) and the box relay (layer B2) run one pause:
// the store row and its held issues, one notice in the topic, the
// topic_paused frame, the issue frames and comments, and the view fields.
// archiveEnv: HUM-8 is the tenant owner, HUM-9 an admin, everyone else a
// developer; pauseEnv adds the box-wui key the issue comments are signed
// with.

func pauseEnv(t *testing.T, mut ...func(*hub.Options)) *env {
	_, key, _ := ed25519.GenerateKey(nil)
	return archiveEnv(t, append([]func(*hub.Options){func(o *hub.Options) { o.WUIKey = key }}, mut...)...)
}

func pausePath(task string) string { return "/v1/topics/" + task + "/pause" }

// storedPause is the store's row for task.
func storedPause(t *testing.T, e *env, tid, task string) store.TopicPause {
	t.Helper()
	p, _, err := e.st.(store.TopicPauseStore).AnyTopicPaused(context.Background(), tid, task)
	if err != nil {
		t.Fatal(err)
	}
	return p
}

// topicBodies are the message bodies of task's thread as HUM-x reads it.
func topicBodies(t *testing.T, e *env, tid, as, task string) []string {
	t.Helper()
	code, out := call(t, e, tid, http.MethodGet, "/v1/view/topics/"+task, as, nil)
	if code != http.StatusOK {
		t.Fatalf("topic read: %d %v", code, out)
	}
	var bodies []string
	rows, _ := out["messages"].([]any)
	for _, r := range rows {
		env, _ := r.(map[string]any)["env"].(map[string]any)
		m, _ := env["msg"].(map[string]any)
		b, _ := m["body"].(string)
		bodies = append(bodies, b)
	}
	return bodies
}

func countContaining(bodies []string, want string) int {
	n := 0
	for _, b := range bodies {
		if strings.Contains(b, want) {
			n++
		}
	}
	return n
}

// listedRow is task's row on HUM-x's topic list.
func listedRow(t *testing.T, e *env, tid, as, task string) map[string]any {
	t.Helper()
	code, out := call(t, e, tid, http.MethodGet, "/v1/view/topics?roots=false", as, nil)
	if code != http.StatusOK {
		t.Fatalf("topics: %d %v", code, out)
	}
	rows, _ := out["topics"].([]any)
	for _, raw := range rows {
		if row, _ := raw.(map[string]any); row["task_id"] == task {
			return row
		}
	}
	t.Fatalf("%s not listed", task)
	return nil
}

// The route, once each way: the body, the one notice, the frame, the issue
// on hold and back (wip as todo), the view fields, and a repeat that
// changes nothing. RED CONTROL: skip s.postPauseNotice in pauseTopic -> the
// notice count is 0, not 1.
func TestTopicPauseRoute(t *testing.T) {
	e := pauseEnv(t)
	tid, _ := e.tenant()
	T := uuidV4()
	putCard(t, e, tid, T, "", "HUM-1", hub.WUIBox, 1, time.Now().UTC())
	i := followIssue(t, e, tid, "HUM-1", T)
	watcher := dialMember(t, e, tid, "HUM-2", "HUM-2")
	wsjson.Write(context.Background(), watcher, map[string]string{"type": "subscribe", "task_id": T}) //nolint:errcheck
	readType(t, watcher, "subscribed")
	defer watcher.Close(websocket.StatusNormalClosure, "") //nolint:errcheck

	code, out := call(t, e, tid, http.MethodPut, pausePath(T), "HUM-1", map[string]any{"reason": "No need to stand by"})
	if code != http.StatusOK || out["paused"] != true || out["paused_by"] != "HUM-1" || out["pause_reason"] != "No need to stand by" || out["paused_at"] == "" {
		t.Fatalf("pause: %d %v", code, out)
	}
	if f := readType(t, watcher, "topic_paused"); f["task_id"] != T || f["paused"] != true || f["paused_by"] != "HUM-1" || f["channel"] != "lobby" {
		t.Fatalf("pause frame: %v", f)
	}
	issueFollowFrame(t, watcher, i.Number, "update", store.IssueOnHold)
	issueFollowNoteOnce(t, e, tid, "HUM-1", i.TaskID, T, "Put on hold (was wip)")
	if n := countContaining(topicBodies(t, e, tid, "HUM-2", T), "Agents paused on this discussion by @HUM-1"); n != 1 {
		t.Fatalf("%d pause notices, want 1", n)
	}
	if row := listedRow(t, e, tid, "HUM-2", T); row["paused"] != true || row["paused_by"] != "HUM-1" || row["pause_reason"] != "No need to stand by" {
		t.Fatalf("list row: %v", row)
	}
	if code, out := call(t, e, tid, http.MethodGet, "/v1/view/topics/"+T, "HUM-2", nil); code != http.StatusOK || out["paused"] != true || out["paused_by"] != "HUM-1" {
		t.Fatalf("topic read: %d paused %v by %v", code, out["paused"], out["paused_by"])
	}

	// A repeat: 200, the first pause kept, nothing posted or sent again
	// (the next topic_paused frame read below is the resume's).
	if code, out := call(t, e, tid, http.MethodPut, pausePath(T), "HUM-2", nil); code != http.StatusOK || out["paused_by"] != "HUM-1" {
		t.Fatalf("repeat pause: %d %v", code, out)
	}
	if n := countContaining(topicBodies(t, e, tid, "HUM-2", T), "Agents paused on this discussion"); n != 1 {
		t.Fatalf("a repeat pause posted again: %d notices", n)
	}

	if code, out := call(t, e, tid, http.MethodDelete, pausePath(T), "HUM-2", nil); code != http.StatusOK || out["paused"] != false || out["paused_by"] != nil {
		t.Fatalf("resume: %d %v", code, out)
	}
	if f := readType(t, watcher, "topic_paused"); f["paused"] != false || f["resumed_by"] != "HUM-2" || f["resumed_at"] == nil {
		t.Fatalf("resume frame: %v", f)
	}
	issueFollowFrame(t, watcher, i.Number, "update", store.IssueTodo)
	issueFollowNoteOnce(t, e, tid, "HUM-1", i.TaskID, T, "Restored to todo")
	if n := countContaining(topicBodies(t, e, tid, "HUM-2", T), "Agents resumed on this discussion by @HUM-2"); n != 1 {
		t.Fatalf("%d resume notices, want 1", n)
	}
	if row := listedRow(t, e, tid, "HUM-2", T); row["paused"] != false || row["paused_by"] != nil {
		t.Fatalf("list row after resume: %v", row)
	}
	if code, _ := call(t, e, tid, http.MethodDelete, pausePath(T), "HUM-2", nil); code != http.StatusOK {
		t.Fatalf("repeat resume: %d", code)
	}
	expectNoFrame(t, watcher, "topic_paused")
}

// The doors before the policy: no session 403, the lobby 409 lobby_task, a
// topic the caller cannot read 404, an archived topic 409 topic_archived, a
// reason over 500 characters 400. Nothing is stored by any of them.
func TestTopicPauseDoors(t *testing.T) {
	e := pauseEnv(t)
	tid, _ := e.tenant()
	now := time.Now().UTC()
	T := uuidV4()
	card := putCard(t, e, tid, T, "", "HUM-1", hub.WUIBox, 1, now)
	putCard(t, e, tid, lobby, "", "HUM-1", hub.WUIBox, 1, now)
	dm := uuidV4()
	m := store.Message{TenantID: tid, MsgID: uuidV4(), TaskID: dm, IsParent: 1, TS: now, FromBox: hub.WUIBox, FromID: "HUM-1",
		ToBox: "box-b", ToID: "CLE-07", Kind: "note", Body: "a DM", Files: []byte(`[]`), Msg: []byte(`{"v":1}`),
		Env: []byte(`{"id":"x"}`), ReceivedAt: now, ExpiresAt: now.Add(time.Hour)}
	if _, err := e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		name, task, as string
		body           any
		code           int
		token          string
	}{
		{"no member session", T, "", nil, http.StatusForbidden, ""},
		{"the lobby", lobby, "HUM-1", nil, http.StatusConflict, "lobby_task"},
		{"a DM the caller is no end of", dm, "HUM-2", nil, http.StatusNotFound, "not_found"},
		{"no uuid", "not-a-uuid", "HUM-1", nil, http.StatusNotFound, "not_found"},
		{"a reason over 500", T, "HUM-1", map[string]any{"reason": strings.Repeat("x", 501)}, http.StatusBadRequest, "bad_json"},
	} {
		code, out := call(t, e, tid, http.MethodPut, pausePath(c.task), c.as, c.body)
		if code != c.code || (c.token != "" && out["error"] != c.token) {
			t.Fatalf("%s: %d %v, want %d %s", c.name, code, out, c.code, c.token)
		}
	}
	if code, out := call(t, e, tid, http.MethodPut, "/v1/messages/"+card+"/archive", "HUM-1", nil); code != http.StatusOK {
		t.Fatalf("archive: %d %v", code, out)
	}
	if code, out := call(t, e, tid, http.MethodPut, pausePath(T), "HUM-1", nil); code != http.StatusConflict || out["error"] != "topic_archived" {
		t.Fatalf("archived topic: %d %v", code, out)
	}
	for _, task := range []string{T, dm} {
		if storedPause(t, e, tid, task).Paused() {
			t.Fatalf("a refused pause stored %s", task)
		}
	}
}

// pauseRig is a topic HUM-1 started and a pinned box whose agent relays.
type pauseRig struct {
	e     *env
	tid   string
	task  string
	agent *box
}

func newPauseRig(t *testing.T, e *env, tid string) pauseRig {
	t.Helper()
	r := pauseRig{e: e, tid: tid, task: uuidV4(), agent: e.box(tid, "box-a", "GRK-03")}
	putCard(t, e, tid, r.task, "", "HUM-1", hub.WUIBox, 1, time.Now().UTC().Add(-time.Minute))
	e.pin(tid, r.agent)
	if _, err := r.agent.c.Sync(context.Background()); err != nil {
		t.Fatal(err)
	}
	return r
}

// post is member's browser post into the topic; its msg id. The token
// barrier after the ack means its after-ack steps (the directive) are done.
func (r pauseRig) post(t *testing.T, member, body string) string {
	t.Helper()
	c := dialMember(t, r.e, r.tid, member, member)
	defer c.Close(websocket.StatusNormalClosure, "") //nolint:errcheck
	id := uuidV4()
	wsjson.Write(context.Background(), c, map[string]any{"type": "send", "msg_id": id, "task_id": r.task, "kind": "note", //nolint:errcheck
		"body": body, "is_parent": 0, "channel": "lobby"})
	if ack := readType(t, c, "ack"); ack["type"] != "ack" {
		t.Fatalf("%s %q: %v", member, body, ack)
	}
	wsjson.Write(context.Background(), c, map[string]string{"type": "token"}) //nolint:errcheck
	readType(t, c, "token")
	return id
}

// relay is the box's topic-pause for cause.
func (r pauseRig) relay(cause string, pause bool) error {
	_, err := action.TopicPause(context.Background(), r.agent.cfg, action.TopicPauseArgs{TaskID: r.task, As: "GRK-03", Cause: cause, Resume: !pause, Hub: r.agent.c})
	return err
}

// doors is whether each door paused the topic for member: the route, the
// directive post, the relay of member's post (routeOnly: the route alone,
// the rest read false). The topic is resumed after each, so the next door
// starts unpaused.
func (r pauseRig) doors(t *testing.T, member string, routeOnly bool) [3]bool {
	t.Helper()
	ps := r.e.st.(store.TopicPauseStore)
	var got [3]bool
	try := func(i int, door func()) {
		door()
		got[i] = storedPause(t, r.e, r.tid, r.task).Paused()
		if _, err := ps.SetTopicPaused(context.Background(), r.tid, r.task, "HUM-8", "", time.Now(), false); err != nil {
			t.Fatal(err)
		}
	}
	try(0, func() {
		code, out := call(t, r.e, r.tid, http.MethodPut, pausePath(r.task), member, nil)
		if code != http.StatusOK && (code != http.StatusForbidden || out["error"] != "not_allowed") {
			t.Fatalf("%s route: %d %v, want 200 or 403 not_allowed", member, code, out)
		}
	})
	if routeOnly {
		return got
	}
	try(1, func() { r.post(t, member, "Pause all agents on this discussion. No need to stand by") })
	try(2, func() {
		err := r.relay(r.post(t, member, "could the agents stop on this one"), true)
		if err != nil && !strings.Contains(err.Error(), "not_allowed") {
			t.Fatalf("%s relay: %v, want ok or not_allowed", member, err)
		}
	})
	return got
}

func setArchivePolicy(t *testing.T, e *env, tid, policy string) {
	t.Helper()
	if err := e.st.(store.TenantSettings).SetTenantConfig(context.Background(), tid, store.TenantConfigPatch{TopicArchivePolicy: &policy}); err != nil {
		t.Fatal(err)
	}
}

// Spec 179 3.1, owner Q1 C: "Who can archive topics" decides, on all three
// doors alike. HUM-1 started the topic, HUM-2 is a plain member, HUM-9 an
// admin, HUM-8 the owner; the demo workspace is starter whatever its row.
// In the demo workspace only the route is tried: a post there needs a live
// demo visit (demo_expired otherwise), and the directive and the relay read
// the same mayPauseTopic.
// RED CONTROL: return true from mayPauseTopic -> under admins HUM-2's
// route, directive and relay each pause the topic and the admins row fails.
func TestTopicPausePolicyAllDoors(t *testing.T) {
	all, none := [3]bool{true, true, true}, [3]bool{}
	for _, c := range []struct {
		policy string
		demo   bool
		want   map[string][3]bool
	}{
		{store.ArchivePolicyEveryone, false, map[string][3]bool{"HUM-2": all, "HUM-1": all}},
		{store.ArchivePolicyAdmins, false, map[string][3]bool{"HUM-2": none, "HUM-1": none, "HUM-9": all, "HUM-8": all}},
		{store.ArchivePolicyStarter, false, map[string][3]bool{"HUM-2": none, "HUM-1": all, "HUM-9": all}},
		{store.ArchivePolicyEveryone, true, map[string][3]bool{"HUM-2": none, "HUM-1": {true}, "HUM-9": {true}}}, // demo: starter
	} {
		name := c.policy
		if c.demo {
			name = "demo workspace"
		}
		t.Run(name, func(t *testing.T) {
			var e *env
			var tid string
			if c.demo {
				b := make([]byte, 4)
				rand.Read(b) //nolint:errcheck
				tid = "t" + hex.EncodeToString(b)
				e = pauseEnv(t, func(o *hub.Options) { o.DemoWorkspace = tid })
				pub, _, _ := ed25519.GenerateKey(nil)
				if err := e.st.CreateTenant(context.Background(), store.Tenant{ID: tid, RootPubKey: pub}); err != nil {
					t.Fatal(err)
				}
			} else {
				e = pauseEnv(t)
				tid, _ = e.tenant()
			}
			setArchivePolicy(t, e, tid, c.policy)
			r := newPauseRig(t, e, tid)
			for member, want := range c.want {
				if got := r.doors(t, member, c.demo); got != want {
					t.Errorf("%s: route, directive, relay paused %v, want %v", member, got, want)
				}
			}
		})
	}
}

// The relay acts only for a person's post in that topic: an agent's post,
// a post of another topic and an unknown id pause nothing; a person's post
// pauses with paused_by that person, and resume lifts it.
func TestTopicPauseRelayNeedsAPersonsPost(t *testing.T) {
	e := pauseEnv(t)
	tid, _ := e.tenant()
	r := newPauseRig(t, e, tid)
	ctx := context.Background()
	agentPost, err := action.SendCtx(ctx, r.agent.cfg, action.SendArgs{From: "GRK-03", To: hub.BroadcastID, ToBox: hub.WUIBox,
		TaskID: r.task, Kind: "note", Body: "pause this", Hub: r.agent.c})
	if err != nil {
		t.Fatal(err)
	}
	other := r
	other.task = uuidV4()
	putCard(t, e, tid, other.task, "", "HUM-1", hub.WUIBox, 1, time.Now().UTC().Add(-time.Minute))
	otherPost := other.post(t, "HUM-1", "a post elsewhere")
	for _, c := range []struct{ name, cause, token string }{
		{"an agent's post", agentPost.MsgID, "not_allowed"},
		{"a post of another topic", otherPost, "bad_frame"},
		{"no such message", uuidV4(), "not_found"},
	} {
		if err := r.relay(c.cause, true); err == nil || !strings.Contains(err.Error(), c.token) {
			t.Fatalf("%s: %v, want %s", c.name, err, c.token)
		}
	}
	if storedPause(t, e, tid, r.task).Paused() {
		t.Fatal("a refused relay paused the topic")
	}
	cause := r.post(t, "HUM-2", "the agents should stop here for now")
	if err := r.relay(cause, true); err != nil {
		t.Fatal(err)
	}
	if p := storedPause(t, e, tid, r.task); !p.Paused() || p.PausedBy != "HUM-2" {
		t.Fatalf("relayed pause: %+v, want paused by HUM-2", p)
	}
	if err := r.relay(cause, false); err != nil || storedPause(t, e, tid, r.task).Paused() {
		t.Fatalf("relayed resume: %v", err)
	}
}

// Spec 179 7.2: archiving a paused topic lifts the pause first, so its held
// issue is closed from the status it had (wip as todo, as a resume) and an
// unarchive reopens it there, never onhold. RED CONTROL: drop the
// pauseBeforeArchive call in handleArchiveTopic -> the issue stays onhold
// through the archive and the unarchive.
func TestTopicArchiveAfterPauseKeepsStatus(t *testing.T) {
	e := pauseEnv(t)
	tid, _ := e.tenant()
	ctx := context.Background()
	T := uuidV4()
	card := putCard(t, e, tid, T, "", "HUM-1", hub.WUIBox, 1, time.Now().UTC())
	i := followIssue(t, e, tid, "HUM-1", T)
	is := e.st.(store.Issues)
	status := func() string {
		t.Helper()
		got, err := is.GetIssue(ctx, tid, i.Number)
		if err != nil {
			t.Fatal(err)
		}
		return got.Status
	}
	if code, out := call(t, e, tid, http.MethodPut, pausePath(T), "HUM-1", nil); code != http.StatusOK {
		t.Fatalf("pause: %d %v", code, out)
	}
	if s := status(); s != store.IssueOnHold {
		t.Fatalf("paused: issue %s, want onhold", s)
	}
	if code, out := call(t, e, tid, http.MethodPut, "/v1/messages/"+card+"/archive", "HUM-1", nil); code != http.StatusOK {
		t.Fatalf("archive: %d %v", code, out)
	}
	if storedPause(t, e, tid, T).Paused() {
		t.Fatal("the archive left the topic paused")
	}
	if s := status(); s != store.IssueDiss {
		t.Fatalf("archived: issue %s, want diss", s)
	}
	if code, out := call(t, e, tid, http.MethodDelete, "/v1/messages/"+card+"/archive", "HUM-1", nil); code != http.StatusOK {
		t.Fatalf("unarchive: %d %v", code, out)
	}
	if s := status(); s != store.IssueTodo {
		t.Fatalf("unarchived: issue %s, want todo (it was wip; the pause closed its lane)", s)
	}
}

// Spec 179 (SPL-7075, CSI-139, CSI-144): pausing a topic removes each of its
// queued asks from the spawn queue (state "paused": no position, not in the
// queue view nor in Monitoring > Lanes); unpausing queues them all over by
// their priority (enqueued_at = the unpause time, dragged rank cleared). RED
// CONTROL on origin/master: pausing leaves the asks "queued" in the line.
func TestTopicPausePausesAndRejoinsQueue(t *testing.T) {
	now := fixtureAt()
	_, key, _ := ed25519.GenerateKey(nil)
	r := newWSLanesRig(t, func(o *hub.Options) {
		o.WUIKey = key
		o.Now = func() time.Time { return now }
	})
	ctx := context.Background()
	box := r.opBox.id
	addAsk := func(topic, disc, summary string, offset time.Duration, queue bool) string {
		t.Helper()
		id := uuidV4()
		at := now.Add(offset)
		if _, _, err := r.e.st.PutFleetAsk(ctx, r.op, store.FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task",
			From: "c-002@" + box, Topic: topic, Discussion: disc, Summary: summary}, box, at); err != nil {
			t.Fatal(err)
		}
		if queue {
			if _, err := r.e.st.UpdateFleetAsk(ctx, r.op, store.AskUpdate{Fleet: "main", AskID: id, Op: store.AskQueue,
				By: "c-001@" + box, Placement: "claude:c002-lane-" + id[:8], Class: "feature", IssueKey: "SPL-1"}, box, at.Add(time.Second)); err != nil {
				t.Fatal(err)
			}
		}
		return id
	}
	ask1 := addAsk(r.t1, r.t1, "w1 paused ask 1", -10*time.Minute, true)
	ask2 := addAsk("dispatch-"+r.t1[:8], r.t1, "w1 paused ask 2 (dispatch-<t8>)", -9*time.Minute, true)
	askLive := addAsk(r.t2, r.t2, "w2 live ask", -8*time.Minute, true)
	askOpen := addAsk(r.t1, r.t1, "w1 open ask (not queued)", -7*time.Minute, false)
	askHand := addAsk(r.t1, r.t1, "w1 ask paused by hand (SPL-9351)", -6*time.Minute, true)
	if _, err := r.e.st.UpdateFleetAsk(ctx, r.op, store.AskUpdate{Fleet: "main", AskID: askHand, Op: store.AskPause, By: "c-001@" + box}, box, now); err != nil {
		t.Fatal(err)
	}
	if _, err := r.e.st.(store.FleetAskOrder).SetFleetAskPriority(ctx, r.op, store.AskPrioritySet{Fleet: "main", AskID: ask1, By: "HUM-1", Priority: 1}, now); err != nil {
		t.Fatal(err)
	}

	// Before pause: ask1 is 1/3, ask2 is 2/3, askLive is 3/3.
	if code, out := call(t, r.e, r.w1, http.MethodPut, pausePath(r.t1), r.w1Admin, nil); code != http.StatusOK {
		t.Fatalf("pause w1 topic: %d %v", code, out)
	}
	listed, err := r.e.st.ListFleetAsks(ctx, r.op, "main", "orch", false, now)
	if err != nil {
		t.Fatal(err)
	}
	byID := map[string]store.FleetAsk{}
	for _, a := range listed {
		byID[a.AskID] = a
	}
	if byID[ask1].State != "paused" || byID[ask1].Position != 0 || byID[ask2].State != "paused" || byID[ask2].Position != 0 {
		t.Fatalf("after pause: ask1=(%s,pos=%d) ask2=(%s,pos=%d), want state=paused position=0",
			byID[ask1].State, byID[ask1].Position, byID[ask2].State, byID[ask2].Position)
	}
	if byID[askLive].State != "queued" || byID[askLive].Position != 1 || byID[askLive].QueueLen != 1 {
		t.Fatalf("after pause: askLive=(%s,%d/%d), want queued 1/1", byID[askLive].State, byID[askLive].Position, byID[askLive].QueueLen)
	}
	if byID[askOpen].State != "open" {
		t.Fatalf("after pause: askOpen=%s, want open", byID[askOpen].State)
	}

	// Removed from the queue: neither the queue view nor the Lanes views list them.
	code, rawBody := call(t, r.e, r.op, http.MethodGet, fleetLanesPath, r.admin, nil)
	if code != http.StatusOK {
		t.Fatalf("fleet-lanes: %d %v", code, rawBody)
	}
	rawJSON, _ := json.Marshal(rawBody)
	var opLanes queuedLanesView
	if err := json.Unmarshal(rawJSON, &opLanes); err != nil {
		t.Fatal(err)
	}
	laneStates := map[string]string{}
	for _, l := range opLanes.Lanes {
		if l.AskID != "" {
			laneStates[l.AskID] = l.State
		}
	}
	if laneStates[ask1] != "" || laneStates[ask2] != "" || laneStates[askLive] != "queued" {
		t.Fatalf("fleet-lanes states: %v", laneStates)
	}
	qCode, qBody := call(t, r.e, r.op, http.MethodGet, fleetQueuePath, r.admin, nil)
	if qCode != http.StatusOK {
		t.Fatalf("fleet-queue: %d %v", qCode, qBody)
	}
	qJSON, _ := json.Marshal(qBody)
	var qv queueView
	if err := json.Unmarshal(qJSON, &qv); err != nil {
		t.Fatal(err)
	}
	if qv.Total != 1 || len(qv.Rows) != 1 {
		t.Fatalf("fleet-queue total=%d len=%d, want total=1 len=1", qv.Total, len(qv.Rows))
	}
	w1Lanes, _ := wsLanes(t, r, r.w1, r.w1Admin, http.StatusOK)
	if len(w1Lanes.Lanes) != 0 {
		t.Fatalf("w1 view/lanes after pause: %+v", w1Lanes.Lanes)
	}

	// Queue another live ask while r.t1 is paused, then unpause at now+5m.
	askLater := addAsk(r.t2, r.t2, "w2 later ask", -2*time.Minute, true)
	unpauseAt := now.Add(5 * time.Minute)
	now = unpauseAt
	if code, out := call(t, r.e, r.w1, http.MethodDelete, pausePath(r.t1), r.w1Admin, nil); code != http.StatusOK {
		t.Fatalf("unpause w1 topic: %d %v", code, out)
	}
	listed, err = r.e.st.ListFleetAsks(ctx, r.op, "main", "orch", false, now)
	if err != nil {
		t.Fatal(err)
	}
	for _, a := range listed {
		byID[a.AskID] = a
	}
	if byID[ask1].State != "queued" || !byID[ask1].EnqueuedAt.Equal(unpauseAt) || byID[ask2].State != "queued" || !byID[ask2].EnqueuedAt.Equal(unpauseAt) {
		t.Fatalf("after unpause: ask1=(%s,%v) ask2=(%s,%v), want queued at %v", byID[ask1].State, byID[ask1].EnqueuedAt, byID[ask2].State, byID[ask2].EnqueuedAt, unpauseAt)
	}
	if byID[askHand].State != "paused" {
		t.Fatalf("after unpause: the ask paused by hand is %s, want paused", byID[askHand].State)
	}
	// by priority: ask1 (priority 1) leads the line, ask2 (default 3) follows the older 3 rows
	if byID[ask1].Position != 1 || byID[askLive].Position != 2 || byID[askLater].Position != 3 || byID[ask2].Position != 4 {
		t.Fatalf("re-queue order after unpause: live=%d later=%d ask1=%d ask2=%d, want ask1 1, live 2, later 3, ask2 4",
			byID[askLive].Position, byID[askLater].Position, byID[ask1].Position, byID[ask2].Position)
	}
}

// Spec 179 5.2 row 9 (SPL-7075, CSI-144; owner HUM-10, 2026-12-03: "the
// selected lane MUST NOT be in the queued as the discussion has been
// archived"): archiving a topic takes its queued asks out of the queue at
// once, paused or not; the archive of a paused topic lifts the pause but
// never re-queues them; the unarchive queues them all over by priority.
// RED CONTROL: a-912's archive path (pauseTopicAsks(..., false) in
// pauseBeforeArchive, no archiveTopicAsks) leaves the asks queued.
func TestTopicArchiveTakesAsksOutOfQueue(t *testing.T) {
	now := fixtureAt()
	_, key, _ := ed25519.GenerateKey(nil)
	r := newWSLanesRig(t, func(o *hub.Options) {
		o.WUIKey = key
		o.Now = func() time.Time { return now }
	})
	ctx := context.Background()
	box := r.opBox.id
	addAsk := func(topic, summary string, offset time.Duration, prio int) string {
		t.Helper()
		id := uuidV4()
		at := now.Add(offset)
		if _, _, err := r.e.st.PutFleetAsk(ctx, r.op, store.FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task",
			From: "c-002@" + box, Topic: topic, Discussion: topic, Summary: summary}, box, at); err != nil {
			t.Fatal(err)
		}
		if _, err := r.e.st.UpdateFleetAsk(ctx, r.op, store.AskUpdate{Fleet: "main", AskID: id, Op: store.AskQueue,
			By: "c-001@" + box, Placement: "claude:c002-lane-" + id[:8], Class: "feature", IssueKey: "SPL-1"}, box, at.Add(time.Second)); err != nil {
			t.Fatal(err)
		}
		if _, err := r.e.st.(store.FleetAskOrder).SetFleetAskPriority(ctx, r.op, store.AskPrioritySet{Fleet: "main", AskID: id, By: "HUM-1", Priority: prio}, at.Add(time.Second)); err != nil {
			t.Fatal(err)
		}
		return id
	}
	ask1 := addAsk(r.t1, "w1 ask (priority 1)", -10*time.Minute, 1)
	addAsk(r.t2, "w2 live ask (priority 3)", -8*time.Minute, 3)
	state := func(step string, wantState string, wantPos int) {
		t.Helper()
		as, err := r.e.st.ListFleetAsks(ctx, r.op, "main", "orch", false, now)
		if err != nil {
			t.Fatal(err)
		}
		for _, a := range as {
			if a.AskID == ask1 && (a.State != wantState || a.Position != wantPos) {
				t.Fatalf("%s: ask1 = (%s, pos %d), want (%s, pos %d)", step, a.State, a.Position, wantState, wantPos)
			}
		}
	}
	arch := func(method string) {
		t.Helper()
		if code, out := call(t, r.e, r.w1, method, "/v1/messages/"+r.t1+"/archive", r.w1Admin, nil); code != http.StatusOK {
			t.Fatalf("%s archive: %d %v", method, code, out)
		}
	}
	arch(http.MethodPut)
	state("archive", "paused", 0)
	now = now.Add(time.Minute)
	arch(http.MethodDelete)
	state("unarchive", "queued", 1)
	// a paused topic archived: the pause is lifted, the asks stay out
	if code, out := call(t, r.e, r.w1, http.MethodPut, pausePath(r.t1), r.w1Admin, nil); code != http.StatusOK {
		t.Fatalf("pause: %d %v", code, out)
	}
	state("pause", "paused", 0)
	now = now.Add(time.Minute)
	arch(http.MethodPut)
	state("archive of a paused topic", "paused", 0)
	now = now.Add(time.Minute)
	arch(http.MethodDelete)
	state("unarchive after a paused archive", "queued", 1)
	if a, err := r.e.st.ListFleetAsks(ctx, r.op, "main", "orch", false, now); err != nil || len(a) != 2 {
		t.Fatalf("asks = %d, err %v", len(a), err)
	}
}
