package hub_test

import (
	"context"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// SPL-8651 (reflection 2026-12-19 row 1, owner msgs 7d64e662 and 7975f38d:
// "ignore this discussion it was arhived"): a box send that asks a ```poll in
// an archived topic, or under one, is refused with topic_archived and stored
// nowhere; an agent's plain report still lands there (spec 041 §3.1), and a
// poll in a live topic still asks.
// RED CONTROL: return nil from sendTopicRefusal's archivedPollRefusal call
// (topic_paused_input.go) -> the poll rows are stored and this fails.
func TestBoxPollToArchivedTopicIsRefused(t *testing.T) {
	a := newArchivedTopic(t)
	ctx := context.Background()
	box := a.e.box(a.tid, "box-a", "GRK-03")
	a.e.pin(a.tid, box)
	if _, err := box.c.Sync(ctx); err != nil {
		t.Fatal(err)
	}
	const poll = "Two decisions open.\n\n```poll\nGo?\n(A) Go\n(B) Wait\n```"
	cases := []struct {
		name, to, task, ref, kind, body string
		refused                         bool
	}{
		{"a poll to the owner in the archived topic", "HUM-1", a.task, "", "note", poll, true},
		{"a poll to everyone in the archived topic", hub.BroadcastID, a.task, "", "note", poll, true},
		{"a poll in a thread on a reply of the archived topic", "HUM-1", a.reply, "", "note", poll, true},
		{"a poll in a DM whose --ref is the archived topic", "HUM-1", uuidV4(), a.task, "note", poll, true},
		{"a plain report in the archived topic", hub.BroadcastID, a.task, "", "result", "the lane's last report", false},
		{"a ```poll quoted inside another fence in the archived topic", "HUM-1", a.task, "", "note", "````md\n" + poll + "\n````", false},
		{"a poll in a live topic", "HUM-1", a.liveTask, "", "note", poll, false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			out, err := action.SendCtx(ctx, box.cfg, action.SendArgs{From: "GRK-03", To: c.to, ToBox: hub.WUIBox,
				TaskID: c.task, Ref: c.ref, Kind: c.kind, Body: c.body, Hub: box.c})
			if !c.refused {
				if err != nil || !has(t, a.e, a.tid, out.MsgID) {
					t.Fatalf("want stored, got %+v %v", out, err)
				}
				return
			}
			if err == nil || !strings.Contains(err.Error(), "topic_archived") {
				t.Fatalf("want topic_archived, got %+v %v", out, err)
			}
			if out.MsgID != "" && has(t, a.e, a.tid, out.MsgID) {
				t.Fatalf("the refused poll %s was stored", out.MsgID)
			}
		})
	}
}

// SPL-8651 round 3 (R7 W1, N1): a box poll on a NEW task whose envelope names
// the archived topic as its parent_task_id is refused like one in the topic
// itself, and the resend of a poll stored before the archive still passes.
// RED CONTROL: drop parent from archivedPollRefusal's topicClosed call
// (topic_archived_input.go) -> the new-task poll is stored and this fails.
func TestBoxPollUnderArchivedParentIsRefused(t *testing.T) {
	a := newArchivedTopic(t)
	ctx := context.Background()
	b := a.e.box(a.tid, "box-a", "GRK-03")
	a.e.pin(a.tid, b)
	cli, err := b.c.Dial(ctx, wire.RoleCLI)
	if err != nil {
		t.Fatal(err)
	}
	defer closeWait(cli)
	const poll = "One decision open.\n\n```poll\nGo?\n(A) Go\n(B) Wait\n```"
	t.Run("a poll on a new task whose parent is the archived topic", func(t *testing.T) {
		m := chanMsg(uuidV4(), "HUM-1", "note", poll)
		_, err := cli.Send(ctx, signedIn(t, b, hub.WUIBox, "lobby", a.task, m))
		if err == nil || !strings.Contains(err.Error(), "topic_archived") {
			t.Fatalf("want topic_archived, got %v", err)
		}
		if has(t, a.e, a.tid, m.MsgID) {
			t.Fatalf("the refused poll %s was stored", m.MsgID)
		}
	})
	t.Run("the resend of a poll stored before the archive", func(t *testing.T) {
		task := uuidV4()
		card := putCard(t, a.e, a.tid, task, "", "HUM-1", hub.WUIBox, 1, time.Now().UTC())
		m := chanMsg(task, "HUM-1", "note", poll)
		env := signedIn(t, b, hub.WUIBox, "lobby", "", m)
		if _, err := cli.Send(ctx, env); err != nil || !has(t, a.e, a.tid, m.MsgID) {
			t.Fatalf("first send: want stored, got %v", err)
		}
		if code, out := call(t, a.e, a.tid, http.MethodPut, "/v1/messages/"+card+"/archive", "HUM-1", nil); code != http.StatusOK || out["archived"] != true {
			t.Fatalf("archive: %d %v", code, out)
		}
		if _, err := cli.Send(ctx, env); err != nil {
			t.Fatalf("resend after the archive: want passed, got %v", err)
		}
		if !has(t, a.e, a.tid, m.MsgID) {
			t.Fatalf("the stored poll %s is gone", m.MsgID)
		}
	})
}
