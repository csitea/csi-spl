package hub_test

import (
	"context"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
)

// Spec 179 5.2 row 1 (row B2, SPL-6770): while a discussion is paused, a box
// send a person would read in it - to ALL-0, to a HUM-*, or a DM whose --ref
// is the topic - is refused with topic_paused and stored nowhere; an
// agent-to-agent note on the paused task id is still sent, a person's
// browser post still acks, and a resume lets the agent post again.
// RED CONTROL: return nil from sendTopicRefusal's topicPausedRefusal call
// (ws.go onSend's pause step) -> the ALL-0 post is stored and this fails.
func TestBoxSendRefusedWhenTopicPaused(t *testing.T) {
	e := archiveEnv(t)
	tid, _ := e.tenant()
	ctx, now := context.Background(), time.Now().UTC()
	task := uuidV4()
	putCard(t, e, tid, task, "", "HUM-1", hub.WUIBox, 1, now)
	agent, peer := e.box(tid, "box-a", "GRK-03"), e.box(tid, "box-b", "CLE-07")
	for _, b := range []*box{peer, agent} {
		e.pin(tid, b)
		if _, err := b.c.Sync(ctx); err != nil {
			t.Fatal(err)
		}
	}
	send := func(to, toBox, onTask, ref string) (action.SendResult, error) {
		return action.SendCtx(ctx, agent.cfg, action.SendArgs{From: "GRK-03", To: to, ToBox: toBox, TaskID: onTask,
			Kind: "note", Body: "a report " + uuidV4(), Ref: ref, Hub: agent.c})
	}
	sent := func(what, to, toBox, onTask, ref string) {
		t.Helper()
		out, err := send(to, toBox, onTask, ref)
		if err != nil {
			t.Fatalf("%s: %v", what, err)
		}
		if !has(t, e, tid, out.MsgID) {
			t.Fatalf("%s: %s not stored", what, out.MsgID)
		}
	}
	sent("before the pause, a post to everyone", hub.BroadcastID, hub.WUIBox, task, "")

	if code, out := call(t, e, tid, http.MethodPut, "/v1/topics/"+task+"/pause", "HUM-1", map[string]any{"reason": "hold"}); code != http.StatusOK || out["paused"] != true {
		t.Fatalf("pause: %d %v", code, out)
	}
	for _, c := range []struct{ name, to, toBox, task, ref string }{
		{"a post to everyone", hub.BroadcastID, hub.WUIBox, task, ""},
		{"a reply to a person", "HUM-1", hub.WUIBox, task, ""},
		{"a DM to a person about the topic (--ref)", "HUM-1", hub.WUIBox, uuidV4(), task},
	} {
		out, err := send(c.to, c.toBox, c.task, c.ref)
		if err == nil || !strings.Contains(err.Error(), "topic_paused") {
			t.Fatalf("%s: want topic_paused, got %+v %v", c.name, out, err)
		}
		if out.MsgID != "" && has(t, e, tid, out.MsgID) {
			t.Fatalf("%s: the refused send %s was stored", c.name, out.MsgID)
		}
	}
	// Agent to agent on the paused task id: the PAUSED note, a lane's report.
	sent("an agent-to-agent note on the paused task", "CLE-07", "box-b", task, "")
	// A person keeps talking.
	w := dialWUI(t, e, tid, "HUM-1")
	w.send(map[string]any{"type": "send", "msg_id": uuidV4(), "task_id": task, "kind": "note", "body": "still here", "is_parent": 0, "channel": "lobby"})
	if f := w.readAny("ack", "error"); f.Type != "ack" || !has(t, e, tid, f.MsgID) {
		t.Fatalf("a person's post in the paused topic: %+v", f)
	}

	if code, out := call(t, e, tid, http.MethodDelete, "/v1/topics/"+task+"/pause", "HUM-1", nil); code != http.StatusOK || out["paused"] != false {
		t.Fatalf("resume: %d %v", code, out)
	}
	sent("after the resume, a post to everyone", hub.BroadcastID, hub.WUIBox, task, "")
}
