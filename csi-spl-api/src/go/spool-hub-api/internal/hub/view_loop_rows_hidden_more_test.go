package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 182 section 5.2 (SPL-7689, R7 N1-N3 of SPL-7669): a topic loop's
// stored row (loop_id set) is left out of the issue History tab, the Flow
// (its events, the day fold's topic titles, the counts and the live push)
// and the discussion titles of GET /v1/view/issues{,/ref}, for a plain
// member who did not set the loop and for a demo_user. Rows are planted in
// loopStorePrompt's shape (topic_loop_fire.go): from the setter on box-wui
// to the agent on its box, kind task, is_parent 0, the topic's channel,
// "Loop prompt (background; set by @..." body. Memory, and Postgres under
// SPOOL_TEST_PG_DSN (PRE_PUSH_TIER=full).

const loopSecret2 = "LOOPLEAK7689"

// loopPrompt stores one loop prompt row in task (in channel), set by setter at at. The
// prompt mentions reader, as a quoted post may.
func loopPrompt(t *testing.T, e *env, tid, task, channel, setter, reader string, at time.Time) store.Message {
	t.Helper()
	body := "Loop prompt (background; set by @" + setter + ", every hour): " + loopSecret2 + " title\n\n" +
		loopSecret2 + " internal instruction\n\n> @" + reader + " quoted post"
	id := uuidV4()
	inner, _ := json.Marshal(map[string]any{"v": 1, "msg_id": id, "task_id": task, "from": setter, "to": "a-001",
		"kind": "task", "body": body, "files": []any{}})
	m := store.Message{TenantID: tid, MsgID: id, TaskID: task, Channel: channel, TS: at,
		FromBox: "box-wui", FromID: setter, ToBox: "box-a", ToID: "a-001", Kind: "task", Body: body,
		Files: []byte("[]"), Msg: inner, Env: []byte(`{"from_box":"box-wui","to_box":"box-a","msg":` + string(inner) + `,"sig":""}`),
		ReceivedAt: at, ExpiresAt: at.Add(30 * 24 * time.Hour), LoopID: uuidV4()}
	if _, err := e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	return m
}

// post stores a plain post of from in task and channel (isParent 1 opens it).
func post(t *testing.T, e *env, tid, task, channel, from, to, body string, isParent int, at time.Time) store.Message {
	t.Helper()
	id := uuidV4()
	inner, _ := json.Marshal(map[string]any{"v": 1, "msg_id": id, "task_id": task, "from": from, "to": to,
		"kind": "note", "body": body, "files": []any{}})
	m := store.Message{TenantID: tid, MsgID: id, TaskID: task, Channel: channel, TS: at,
		FromBox: "box-wui", FromID: from, ToBox: "box-wui", ToID: to, Kind: "note", Body: body,
		Files: []byte("[]"), Msg: inner, Env: []byte(`{"from_box":"box-wui","to_box":"box-wui","msg":` + string(inner) + `,"sig":""}`),
		ReceivedAt: at, ExpiresAt: at.Add(30 * 24 * time.Hour), IsParent: isParent}
	if _, err := e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	return m
}

// loopLeakRig: in workspace tid, dev sets the loops and files the issue,
// reader reads. watched is a topic the reader opened, then a loop fired in
// it; loopFirst opens with a loop prompt, then the agent's answer to the
// reader opens its card (is_parent 1: unread, not headless); the issue SPL-<n> links loopFirst and a loop fired in its own
// topic after a comment.
type loopLeakRig struct {
	e                  *env
	tid, dev, reader   string
	watched, loopFirst string
	issueRef           string
	loopMsgs           []store.Message
	answer, readerPost store.Message
	comment            store.Message
}

func newLoopLeakRig(t *testing.T, e *env, tid, dev, reader string) loopLeakRig {
	t.Helper()
	now := time.Now().UTC().Truncate(time.Microsecond)
	r := loopLeakRig{e: e, tid: tid, dev: dev, reader: reader, watched: uuidV4(), loopFirst: uuidV4()}
	r.readerPost = post(t, e, tid, r.watched, store.ChannelLobby, reader, "a-001", "the reader's own topic", 1, now)
	r.loopMsgs = append(r.loopMsgs, loopPrompt(t, e, tid, r.watched, store.ChannelLobby, dev, reader, now.Add(time.Second)))
	r.loopMsgs = append(r.loopMsgs, loopPrompt(t, e, tid, r.loopFirst, store.ChannelLobby, dev, reader, now.Add(2*time.Second)))
	r.answer = post(t, e, tid, r.loopFirst, store.ChannelLobby, "a-001", reader, "@"+reader+" agent answer", 1, now.Add(3*time.Second))

	code, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "loop issue", "discussions": []string{r.loopFirst}})
	if code != http.StatusCreated {
		t.Fatalf("issue: %d %v", code, out)
	}
	iss, _ := out["issue"].(map[string]any)
	r.issueRef, _ = iss["key"].(string)
	issueTask, _ := iss["task_id"].(string)
	if r.issueRef == "" || issueTask == "" {
		t.Fatalf("issue key / task_id: %v", out)
	}
	r.comment = post(t, e, tid, issueTask, store.ChannelIssues, dev, "ALL-0", "a plain comment", 0, now.Add(4*time.Second))
	r.loopMsgs = append(r.loopMsgs, loopPrompt(t, e, tid, issueTask, store.ChannelIssues, dev, reader, now.Add(5*time.Second)))
	return r
}

// get is GET path as the rig's reader: 200, and the raw answer.
func (r loopLeakRig) get(t *testing.T, path string) (map[string]any, string) {
	t.Helper()
	code, out := call(t, r.e, r.tid, http.MethodGet, path, r.reader, nil)
	raw, _ := json.Marshal(out)
	if code != http.StatusOK {
		t.Fatalf("GET %s as %s: %d %s", path, r.reader, code, raw)
	}
	return out, string(raw)
}

// noLoop fails when raw carries the loop text or a loop row's msg id.
func (r loopLeakRig) noLoop(t *testing.T, what, raw string) {
	t.Helper()
	if strings.Contains(raw, loopSecret2) {
		t.Errorf("LEAK %s: %s reads loop prompt text: %s", what, r.reader, raw)
	}
	for _, m := range r.loopMsgs {
		if strings.Contains(raw, m.MsgID) {
			t.Errorf("LEAK %s: %s gets loop row %s: %s", what, r.reader, m.MsgID, raw)
		}
	}
}

// assertLoopRowsHiddenEverywhere runs every read of the rig as its reader.
func assertLoopRowsHiddenEverywhere(t *testing.T, r loopLeakRig) {
	t.Helper()
	// N1: the issue's History tab.
	_, raw := r.get(t, "/v1/view/issues/"+r.issueRef+"/history")
	r.noLoop(t, "issue history", raw)
	if !strings.Contains(raw, r.comment.MsgID) {
		t.Errorf("CONTROL issue history: the plain comment must be listed: %s", raw)
	}

	// N2: the Flow, its day fold and its counts.
	out, raw := r.get(t, "/v1/view/flow")
	r.noLoop(t, "flow", raw)
	if !strings.Contains(raw, r.answer.MsgID) {
		t.Errorf("CONTROL flow: the agent's answer must be listed: %s", raw)
	}
	if n := countOf(out, "unread", "total"); n != 1 {
		t.Errorf("LEAK flow counts: %s counts %v unread, want 1 (the answer only): %s", r.reader, n, raw)
	}
	if keys, _ := out["keys"].(map[string]any); keys["t:"+r.watched] != nil {
		t.Errorf("LEAK flow keys: the loop row counts on %s's own topic: %v", r.reader, keys)
	}
	_, raw = r.get(t, "/v1/view/flow?fold=day")
	r.noLoop(t, "flow fold=day", raw)
	if !strings.Contains(raw, "agent answer") {
		t.Errorf("CONTROL flow fold=day: the loop-first topic is titled by its answer: %s", raw)
	}

	// N3: the discussion titles of the single issue; the list carries the
	// links without titles, read for the loop text all the same.
	_, raw = r.get(t, "/v1/view/issues/"+r.issueRef)
	r.noLoop(t, "issue", raw)
	if !strings.Contains(raw, "agent answer") {
		t.Errorf("CONTROL issue: the loop-first discussion is titled by its answer: %s", raw)
	}
	_, raw = r.get(t, "/v1/view/issues")
	r.noLoop(t, "issues", raw)
}

// A plain member who did not set the loops.
func TestLoopRowsHiddenFromMemberHistoryFlowIssues(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	dev, reader := seat(t, e, tid, rbac.Developer), seat(t, e, tid, rbac.Developer)
	assertLoopRowsHiddenEverywhere(t, newLoopLeakRig(t, e, tid, dev, reader))
}

// A demo_user of the demo workspace: the reads are GETs it may call.
func TestLoopRowsHiddenFromDemoUserHistoryFlowIssues(t *testing.T) {
	e, demo := demoEnv(t)
	dev, visitor := seat(t, e, demo, rbac.Developer), seat(t, e, demo, rbac.DemoUser)
	if visitor == dev {
		t.Fatalf("seats: developer %s and demo_user %s must differ", dev, visitor)
	}
	assertLoopRowsHiddenEverywhere(t, newLoopLeakRig(t, e, demo, dev, visitor))
}

// N4, defence in depth: the DM view's pointers (the setter's own channel
// lines to the agent) and the Archive view list no loop row, even one
// planted as an archived card (is_parent 1). Memory and Postgres.
func TestLoopRowsHiddenFromDMPointersAndArchive(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	dev, reader := seat(t, e, tid, rbac.Developer), seat(t, e, tid, rbac.Developer)
	now := time.Now().UTC().Truncate(time.Microsecond)
	task := uuidV4()
	tag := post(t, e, tid, task, store.ChannelLobby, dev, "a-001", "@a-001 a plain tag", 1, now)
	loop := loopPrompt(t, e, tid, task, store.ChannelLobby, dev, reader, now.Add(time.Second))
	card := loopPrompt(t, e, tid, uuidV4(), store.ChannelLobby, dev, reader, now.Add(2*time.Second))
	plain := post(t, e, tid, uuidV4(), store.ChannelLobby, reader, "ALL-0", "a plain archived card", 1, now.Add(3*time.Second))
	arch, ok := e.st.(interface {
		SetArchived(ctx context.Context, tenantID, msgID, by string, at time.Time, archived bool) (store.CardState, error)
	})
	if !ok {
		t.Fatal("store has no SetArchived")
	}
	for _, id := range []string{card.MsgID, plain.MsgID} {
		if _, err := arch.SetArchived(context.Background(), tid, id, dev, now.Add(4*time.Second), true); err != nil {
			t.Fatal(err)
		}
	}
	// The planted card is a loop row: a loop row stored as a card (is_parent 1).
	r := loopLeakRig{e: e, tid: tid, reader: dev, loopMsgs: []store.Message{loop, card}}
	_, raw := r.get(t, "/v1/view/topics?dm=true&limit=50&per_topic=5&peer=a-001@box-a")
	r.noLoop(t, "dm pointers", raw)
	if !strings.Contains(raw, tag.MsgID) {
		t.Errorf("CONTROL dm pointers: the setter's plain tag must be a pointer: %s", raw)
	}
	for _, as := range []string{reader, dev} {
		r.reader = as
		_, raw = r.get(t, "/v1/view/archived")
		r.noLoop(t, "archived", raw)
		if !strings.Contains(raw, plain.MsgID) {
			t.Errorf("CONTROL archived: the plain card must be listed for %s: %s", as, raw)
		}
	}
}

// N3 on GET /v1/view/lanes: a lane on a loop-first topic is titled by the
// topic's first post, never the prompt, for the workspace admin (the route
// is admin-only; a developer, a demo_user too, is 403).
func TestLoopRowsHiddenFromLaneTitles(t *testing.T) {
	r := newWSLanesRig(t)
	now := time.Now().UTC().Truncate(time.Microsecond)
	task := uuidV4()
	loop := loopPrompt(t, r.e, r.w1, task, store.ChannelLobby, r.w1Dev, r.w1Admin, now.Add(-2*time.Minute))
	post(t, r.e, r.w1, task, store.ChannelLobby, "a-001", r.w1Admin, "agent answer", 1, now.Add(-time.Minute))
	laneAt(t, r.fleetTokensRig, "c-601", r.opBox.id, task, "", now.Add(-time.Minute))
	v, raw := wsLanes(t, r, r.w1, r.w1Admin, http.StatusOK)
	lr := loopLeakRig{reader: r.w1Admin, loopMsgs: []store.Message{loop}}
	lr.noLoop(t, "lanes", raw)
	found := false
	for _, l := range v.Lanes {
		if l.AgentID == "c-601" {
			found = true
			if l.TopicTitle != "agent answer" {
				t.Errorf("CONTROL lanes: the loop-first topic is titled %q, want its first post %q", l.TopicTitle, "agent answer")
			}
		}
	}
	if !found {
		t.Errorf("CONTROL lanes: c-601 on the loop-first topic must be listed: %s", raw)
	}
}
