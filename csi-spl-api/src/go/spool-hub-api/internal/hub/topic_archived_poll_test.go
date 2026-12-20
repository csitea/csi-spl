package hub_test

import (
	"context"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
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
