package hub_test

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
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

// archiveReadFails fails the archive read once armed.
type archiveReadFails struct {
	store.Store
	armed atomic.Bool
}

func (s *archiveReadFails) AnyTopicArchived(ctx context.Context, tenant, lobby string, ids []string) (bool, error) {
	if s.armed.Load() {
		return false, errors.New("archive read fails")
	}
	return s.Store.AnyTopicArchived(ctx, tenant, lobby, ids)
}

// SPL-8662 (spec 041 §3.1): a box edit that turns a stored plain message into
// a ```poll is refused in an archived topic as the box send of one is
// (SPL-8651): no revision, no browser frame.
// RED CONTROL: drop verifyBoxEdit's archivedPollEditRefusal call (box_edit.go)
// -> the refused rows are stored and this fails.
func TestBoxEditIntoPollInArchivedTopicIsRefused(t *testing.T) {
	const editPoll = "One decision open.\n\n```poll\nGo?\n(A) Go\n(B) Wait\n```"
	var st *archiveReadFails
	a := newArchivedTopic(t, func(o *hub.Options) {
		st = &archiveReadFails{Store: o.Store}
		o.Store = st
	})
	ctx := context.Background()
	b := a.e.box(a.tid, "box-a", "GRK-03")
	a.e.pin(a.tid, b)
	if _, err := b.c.Sync(ctx); err != nil {
		t.Fatal(err)
	}
	post := func(task, body string) string {
		out, err := action.SendCtx(ctx, b.cfg, action.SendArgs{From: "GRK-03", To: hub.BroadcastID, ToBox: hub.WUIBox,
			TaskID: task, Kind: "note", Body: body, Hub: b.c})
		if err != nil {
			t.Fatalf("post: %v", err)
		}
		return out.MsgID
	}
	child, asked := uuidV4(), uuidV4()
	putCard(t, a.e, a.tid, child, a.task, "HUM-1", hub.WUIBox, 1, time.Now().UTC())
	askedCard := putCard(t, a.e, a.tid, asked, "", "HUM-1", hub.WUIBox, 1, time.Now().UTC())
	oldPoll, lobbyCard := post(asked, editPoll), post(lobby, "a lobby card")
	for _, card := range []string{askedCard, lobbyCard} {
		if code, out := call(t, a.e, a.tid, http.MethodPut, "/v1/messages/"+card+"/archive", "HUM-1", nil); code != http.StatusOK {
			t.Fatalf("archive: %d %v", code, out)
		}
	}
	w := dialMember(t, a.e, a.tid, "HUM-1", "HUM-1")
	wsjson.Write(ctx, w, map[string]string{"type": "subscribe", "task_id": a.task}) //nolint:errcheck
	readType(t, w, "subscribed")

	cases := []struct {
		name, id, body string
		refused        bool
	}{
		{"in the archived topic", post(a.task, "plain"), editPoll, true},
		{"in a thread on a reply of it", post(a.reply, "plain"), editPoll, true},
		{"in a topic whose parent is archived", post(child, "plain"), editPoll, true},
		{"an archived lobby card itself", lobbyCard, editPoll, true},
		{"a plain edit in the archived topic", post(a.task, "plain"), "still plain", false},
		{"a poll quoted in another fence there", post(a.task, "plain"), "````md\n" + editPoll + "\n````", false},
		{"a message that asked before the archive", oldPoll, editPoll + "\nTypo fixed.", false},
		{"in a live topic", post(a.liveTask, "plain"), editPoll, false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			want, token := c.body, ""
			if c.refused {
				want, token = storedBody(t, a.e, a.tid, c.id), "topic_archived"
			}
			_, err := action.Edit(ctx, b.cfg, action.EditArgs{MsgID: c.id, Body: c.body, Hub: b.c})
			if got := storedBody(t, a.e, a.tid, c.id); (err != nil) != c.refused || hubToken(err) != token || got != want {
				t.Fatalf("got %v, stored %q; want token %q, stored %q", err, got, token, want)
			}
		})
	}
	// The first edit frame of the watched topic is the plain edit's: the
	// refused one before it sent none.
	if f := readType(t, w, "message_edited"); f["msg_id"] != cases[4].id {
		t.Errorf("browser frame %v, want the plain edit %s", f, cases[4].id)
	}
	last := post(a.liveTask, "plain")
	st.armed.Store(true) // RED CONTROL: answer nil on topicClosed's error in pollArchiveRefusal -> stored
	if _, err := action.Edit(ctx, b.cfg, action.EditArgs{MsgID: last, Body: editPoll, Hub: b.c}); hubToken(err) != "internal" || storedBody(t, a.e, a.tid, last) != "plain" {
		t.Errorf("archive unreadable: want internal and nothing stored, got %v", err)
	}
}
