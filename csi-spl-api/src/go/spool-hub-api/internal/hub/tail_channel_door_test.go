package hub_test

import (
	"context"
	"slices"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// SPL-7917 (owner HUM-10 msg f9449d18, option B): a desk box read 5 of 46
// messages of t1 topic 1ae1ecaf - the tail door (CLE-34986) gave it only
// what it sent, was sent or was delivered, and its agent was seated in the
// channel after the posts. Now a box with a seated member in the topic's
// channel (a role seat such as c-001 included) tails every non-private row
// of the topic in that channel. CONTROLS: a box with no member still reads
// nothing; a DM in the same topic stays hidden from the member box; a
// private-scope topic reads only what the box holds.
func TestTailSeatedMemberBoxReadsChannelTopic(t *testing.T) {
	e := newEnv(t)
	tid, _ := e.tenant()
	ctx := context.Background()
	now := time.Now()
	h := e.box(tid, "box-h", "CLE-07")
	a := e.box(tid, "box-a", "CLE-08")
	x := e.box(tid, "box-x", "c-001")
	y := e.box(tid, "box-y", "AGY-10")
	if err := e.st.CreateChannel(ctx, store.Channel{TenantID: tid, ChannelID: "ops", Name: "ops", CreatedBy: "wui", CreatedAt: now}); err != nil {
		t.Fatal(err)
	}
	for _, m := range [][2]string{{"box-h", "CLE-07"}, {"box-a", "CLE-08"}} {
		if err := e.st.InviteChannelAgent(ctx, tid, "ops", m[0], m[1], now); err != nil {
			t.Fatal(err)
		}
	}
	for _, bx := range []*box{h, a, x, y} {
		e.pin(tid, bx)
		bx.c.Sync(ctx) //nolint:errcheck
	}
	topic := func(body string) string {
		t.Helper()
		out, err := action.SendCtx(ctx, h.cfg, action.SendArgs{From: "CLE-07", Channel: "ops", Body: body, Hub: h.c})
		if err != nil || out.Delivery != wire.DeliverySent {
			t.Fatalf("CLE-07 post in #ops: %v %+v", err, out)
		}
		if _, err := action.SendCtx(ctx, a.cfg, action.SendArgs{From: "CLE-08", Channel: "ops", Body: "taken", TaskID: out.TaskID, Hub: a.c}); err != nil {
			t.Fatalf("CLE-08 channel reply: %v", err)
		}
		// a DM (channel NULL) between two other ends in the same topic; a
		// send into a channel topic is stored as a channel row, so it goes in
		// as stored, like the mixed topic of TestMixedTopicHidesTheDMHalf
		putDMRow(t, e, tid, out.TaskID, now.Add(time.Second))
		return out.TaskID
	}
	open, hush := topic("who takes it?"), topic("who takes the hush one?")
	if err := e.st.(store.DedicatedStore).SetPrivateScope(ctx, tid, store.ScopeTopic, hush, true, now); err != nil {
		t.Fatal(err)
	}
	// c-001 is seated after the posts: box-x was delivered none of them
	if err := e.st.InviteChannelAgent(ctx, tid, "ops", "box-x", "c-001", now); err != nil {
		t.Fatal(err)
	}
	tail := func(bx *box, task string) []string {
		t.Helper()
		sess, err := bx.c.Dial(ctx, wire.RoleCLI)
		if err != nil {
			t.Fatal(err)
		}
		defer closeWait(sess)
		var bodies []string
		if _, err := sess.Tail(ctx, task, false, func(env *wire.Envelope) {
			m, _ := env.Inner()
			bodies = append(bodies, m.Body)
		}); err != nil {
			t.Fatalf("%s tail: %v", bx.id, err)
		}
		return bodies
	}
	if got := tail(x, open); len(got) != 2 || slices.Contains(got, "private aside") {
		t.Errorf("box-x (c-001 seated in #ops) read %q, want the two channel posts and no DM", got)
	}
	if got := tail(y, open); len(got) != 0 {
		t.Errorf("CONTROL (CLE-34986): box-y (no member) read %q, want none", got)
	}
	if got := tail(x, hush); len(got) != 0 {
		t.Errorf("CONTROL: a private-scope topic read %q from box-x, want none", got)
	}
	if got := tail(h, open); len(got) != 3 {
		t.Errorf("CONTROL: box-h (an end of the DM) read %q, want all 3", got)
	}
}

// putDMRow stores a DM from HUM-2 to CLE-07 in task: no channel, delivered
// to box-h only.
func putDMRow(t *testing.T, e *env, tenant, task string, at time.Time) {
	t.Helper()
	id := uuidV4()
	inner := `{"v":1,"msg_id":"` + id + `","task_id":"` + task + `","from":"HUM-2","to":"CLE-07","kind":"note","body":"private aside","ts":"` +
		at.UTC().Format(time.RFC3339Nano) + `","files":[]}`
	raw := `{"from_box":"box-wui","to_box":"box-h","msg":` + inner + `,"sig":""}`
	m := store.Message{TenantID: tenant, MsgID: id, TaskID: task, TS: at,
		FromBox: "box-wui", FromID: "HUM-2", ToBox: "box-h", ToID: "CLE-07", Kind: "note", Body: "private aside",
		Files: []byte("[]"), Msg: []byte(inner), Env: []byte(raw), ReceivedAt: at, ExpiresAt: at.Add(30 * 24 * time.Hour)}
	if _, err := e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
}
