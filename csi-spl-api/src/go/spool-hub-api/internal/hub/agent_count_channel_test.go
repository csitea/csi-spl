package hub_test

import (
	"context"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// SPL-8216 (t1 457d4cd2, 2026-12-16): the desk's first-reply gate asks the
// agent count when its own box tail holds no agent post, and a desk box that
// holds nothing of the topic read 0 although c-002 had answered there 5
// times from another box. A box that may carry the topic's channel reads the
// count. CONTROLS: a channel pinned to other boxes, a topic in a private
// scope and a DM topic (TestTailAgentCountSeesAnotherBoxesAgent) still read
// 0, and rsp_count keeps the tail door only.
func TestTailAgentCountChannelTopicFromBoxHoldingNothing(t *testing.T) {
	e := newEnv(t)
	tid, _ := e.tenant()
	ctx := context.Background()
	now := time.Now()
	h := e.box(tid, "box-h", "CLE-07")
	a := e.box(tid, "box-a", "CLE-08")
	x := e.box(tid, "box-x", "AGY-10")
	for _, ch := range []string{"biz", "fenced", "hush"} {
		if err := e.st.CreateChannel(ctx, store.Channel{TenantID: tid, ChannelID: ch, Name: ch, CreatedBy: "wui", CreatedAt: now}); err != nil {
			t.Fatal(err)
		}
		// only CLE-07 is seated: box-x seats nobody and holds nothing of the topics
		if err := e.st.InviteChannelAgent(ctx, tid, ch, "box-h", "CLE-07", now); err != nil {
			t.Fatal(err)
		}
	}
	for _, bx := range []*box{h, a, x} {
		e.pin(tid, bx)
		bx.c.Sync(ctx) //nolint:errcheck
	}
	if err := e.st.(store.ChannelBoxPins).SetChannelBoxPins(ctx, tid, "fenced", []string{"box-h", "box-a"}, "HUM-1"); err != nil {
		t.Fatal(err)
	}
	topic := map[string]string{}
	for _, ch := range []string{"biz", "fenced", "hush"} {
		out, err := action.SendCtx(ctx, h.cfg, action.SendArgs{From: "CLE-07", Channel: ch, Body: "who takes #" + ch + "?", Hub: h.c})
		if err != nil || out.Delivery != wire.DeliverySent {
			t.Fatalf("CLE-07 post in #%s: %v %+v", ch, err, out)
		}
		topic[ch] = out.TaskID
		// the second agent answers in the topic from another box
		if _, err := action.SendCtx(ctx, a.cfg, action.SendArgs{From: "CLE-08", To: "CLE-07", Kind: "note",
			Body: "taken", TaskID: topic[ch], ToBox: "box-h", Hub: a.c}); err != nil {
			t.Fatalf("CLE-08 answer in #%s's topic: %v", ch, err)
		}
	}
	if err := e.st.(store.DedicatedStore).SetPrivateScope(ctx, tid, store.ScopeTopic, topic["hush"], true, now); err != nil {
		t.Fatal(err)
	}
	sess, err := x.c.Dial(ctx, wire.RoleCLI)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { closeWait(sess) })
	if held, err := sess.Tail(ctx, topic["biz"], false, func(*wire.Envelope) {}); err != nil || held != 0 {
		t.Fatalf("CONTROL: box-x's own tail holds %d envelope(s) of #biz's topic (err %v), want 0", held, err)
	}
	for _, c := range []struct {
		ch, what string
		want     int
	}{
		{"biz", "an unpinned channel's topic, two agents from two boxes", 2},
		{"fenced", "CONTROL: a channel pinned to box-h and box-a only", 0},
		{"hush", "CONTROL: a topic in a private scope", 0},
	} {
		if n, err := sess.AgentCount(ctx, topic[c.ch]); err != nil || n != c.want {
			t.Errorf("%s: box-x read %d (err %v), want %d", c.what, n, err, c.want)
		}
	}
	if n, err := sess.RSPCount(ctx, topic["biz"]); err != nil || n != 0 {
		t.Errorf("CONTROL: rsp_count from a box holding nothing read %d (err %v), want 0", n, err)
	}
}
