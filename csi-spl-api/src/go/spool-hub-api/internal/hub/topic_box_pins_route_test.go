package hub_test

import (
	"context"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Spec 164 row D3: the hub honours a discussion's own box pins, on the rig of
// row B3 (channel_box_pins_route_test.go): #ops is pinned to box-a, #free is
// not pinned, box-a and box-b host members of both. A line marked CONTROL
// fails without the D3 check it names. Memory store and, with
// SPOOL_TEST_PG_DSN, PostgreSQL.

// ListTopicBoxPins fails while failTopic is set, as GetChannelBoxPins does
// for fail.
func (p *pinsFlaky) ListTopicBoxPins(ctx context.Context, tenant string, ids []string) (map[string][]string, error) {
	if p.failTopic.Load() {
		return nil, errPinsDown
	}
	return p.Store.ListTopicBoxPins(ctx, tenant, ids)
}

// pinTask pins discussion task to boxes (none = no pin of its own).
func (r *pinRig) pinTask(t *testing.T, task string, boxes ...string) {
	t.Helper()
	if err := r.e.st.SetTopicBoxPins(context.Background(), r.tid, task, boxes, r.human); err != nil {
		t.Fatal(err)
	}
}

// post sends one note of b's agent from on task; channel and parent are the
// envelope's tags, "" = none.
func (r *pinRig) post(t *testing.T, s *hubclient.Session, b *box, from, to, toBox, channel, task, parent string) (string, error) {
	t.Helper()
	m := chanMsg(task, to, "note", "a post")
	m.From = from
	_, err := s.Send(context.Background(), signedIn(t, b, toBox, channel, parent, m))
	return m.MsgID, err
}

// topicIn opens a discussion in channel from box-a and returns its task id.
func (r *pinRig) topicIn(t *testing.T, s *hubclient.Session, channel string) string {
	t.Helper()
	task := uuidV4()
	if _, err := r.post(t, s, r.a, "GRK-03", hub.BroadcastID, hub.WUIBox, channel, task, ""); err != nil {
		t.Fatal(err)
	}
	return task
}

// queuedOn fails unless msgID is queued for box-a and box-b as told.
func (r *pinRig) queuedOn(t *testing.T, what, msgID string, a, b bool) {
	t.Helper()
	if gotA, gotB := r.queuedFor(t, msgID, "box-a"), r.queuedFor(t, msgID, "box-b"); gotA != a || gotB != b {
		t.Fatalf("%s: queued for box-a %v, box-b %v; want %v, %v", what, gotA, gotB, a, b)
	}
}

// Fan-out (routeChannel).
func TestRouteTopicBoxPin(t *testing.T) {
	r := newPinRig(t, false)
	s := r.cli(t, r.a)
	pinned, plain, ops := r.topicIn(t, s, "free"), r.topicIn(t, s, "free"), r.topicIn(t, s, "ops")
	r.pinTask(t, pinned, "box-a")
	fan := func(what, channel, task, parent string, a, b bool) {
		t.Helper()
		id, err := r.post(t, s, r.a, "GRK-03", hub.BroadcastID, hub.WUIBox, channel, task, parent)
		if err != nil {
			t.Fatalf("%s: %v", what, err)
		}
		r.queuedOn(t, what, id, a, b)
	}
	fan("a topic pinned to box-a", "free", pinned, "", true, false)            // CONTROL
	fan("a reply thread of that topic", "free", uuidV4(), pinned, true, false) // CONTROL: the envelope's parent_task_id
	fan("another topic of the channel", "free", plain, "", true, true)         // unchanged
	fan("no topic pin in a pinned channel", "ops", ops, "", true, false)       // CONTROL: the channel's list still holds
	fan("a topic parented on an unpinned one", "free", uuidV4(), plain, true, true)

	// A lookup error drops the fan-out; the post stays stored.
	w := dialMember(t, r.e, r.tid, "Owner", r.human)
	r.flaky.failTopic.Store(true)
	id := uuidV4()
	if ack := browserSend(t, w, map[string]any{"msg_id": id, "task_id": pinned, "channel": "free", "is_parent": 0, "body": "pins down"}); ack["type"] != "ack" {
		t.Fatalf("browser post: %v", ack)
	}
	r.queuedOn(t, "a topic-pin lookup error", id, false, false) // CONTROL: fail closed
	if !r.stored(t, id) {
		t.Fatal("the post was not stored")
	}
}

// The box door (sendChannelBoxRefusal).
func TestSendTopicBoxPin(t *testing.T) {
	r := newPinRig(t, false)
	a, b := r.cli(t, r.a), r.cli(t, r.b)
	task := r.topicIn(t, a, "free")
	r.pinTask(t, task, "box-a")
	id, err := r.post(t, a, r.a, "GRK-03", "CLE-08", "box-b", "free", task, "")
	refusedWith(t, "to_box box-b", err, hub.CodeChannelBoxMismatch) // CONTROL
	refusedWith(t, "its detail", err, "this discussion runs only on box-a; box box-b is not one of them")
	if r.stored(t, id) || r.queuedFor(t, id, "box-b") {
		t.Fatal("the refused direct leg was stored or queued")
	}
	_, err = r.post(t, a, r.a, "GRK-03", "CLE-08", "box-b", "", task, "")
	refusedWith(t, "untagged, to_box box-b", err, hub.CodeChannelBoxMismatch) // CONTROL
	_, err = r.post(t, a, r.a, "GRK-03", "CLE-08", "box-b", "", uuidV4(), task)
	refusedWith(t, "a reply thread, to_box box-b", err, hub.CodeChannelBoxMismatch) // CONTROL
	m := chanMsg(task, hub.BroadcastID, "note", "ask @CLE-08@box-b")
	_, err = a.Send(context.Background(), signedIn(t, r.a, hub.WUIBox, "free", "", m))
	refusedWith(t, "a mention of box-b", err, hub.CodeChannelBoxMismatch) // CONTROL
	id, err = r.post(t, b, r.b, "CLE-08", hub.BroadcastID, hub.WUIBox, "", task, "")
	refusedWith(t, "an untagged reply from box-b", err, hub.CodeChannelBoxMismatch) // CONTROL: the sending box
	if r.stored(t, id) {
		t.Fatal("the reply from an unlisted box was stored")
	}
	if _, err := r.post(t, a, r.a, "GRK-03", "CLE-07", "box-a", "free", task, ""); err != nil {
		t.Fatalf("to_box box-a (listed): %v", err)
	}
	if id, err := r.post(t, a, r.a, "GRK-03", "CLE-08", "box-b", "free", uuidV4(), ""); err != nil || !r.queuedFor(t, id, "box-b") {
		t.Fatalf("another topic, to_box box-b: %v", err)
	}
	r.flaky.failTopic.Store(true)
	id, err = r.post(t, a, r.a, "GRK-03", "CLE-07", "box-a", "", task, "")
	refusedWith(t, "lookup error", err, hub.CodeChannelPinsUnavailable) // CONTROL: fail closed
	if r.stored(t, id) {
		t.Fatal("a lookup error let the send through")
	}
}

// The browser door (dispatchCheckIn).
func TestDispatchTopicBoxPin(t *testing.T) {
	r := newPinRig(t, false)
	task := r.topicIn(t, r.cli(t, r.a), "free")
	r.pinTask(t, task, "box-a")
	w := dialMember(t, r.e, r.tid, "Owner", r.human)
	tag := func(what, topic, parent, body, want string) {
		t.Helper()
		f := map[string]any{"msg_id": uuidV4(), "task_id": topic, "channel": "free", "is_parent": 0, "body": body}
		if parent != "" {
			f["parent_task_id"] = parent
		}
		if got := browserSend(t, w, f); got["to_box"] != want && got["error"] != want {
			t.Fatalf("%s: %v, want %s", what, got, want)
		}
	}
	tag("@CLE-08@box-b", task, "", "@CLE-08@box-b run it", hub.CodeChannelBoxMismatch)                         // CONTROL
	tag("@CLE-08@box-b in a reply thread", uuidV4(), task, "@CLE-08@box-b run it", hub.CodeChannelBoxMismatch) // CONTROL
	tag("@CLE-07@box-a (listed)", task, "", "@CLE-07@box-a run it", "box-a")
	tag("another topic", uuidV4(), "", "@CLE-08@box-b run it", "box-b")
	// A bare role tag goes to the lease holder on a listed box, not to a
	// holder off the discussion's list (role_group.go).
	for _, b := range []string{"box-a", "box-b"} {
		if err := r.e.st.SetRoster(context.Background(), r.tid, b, []string{"c-002"}, time.Now()); err != nil {
			t.Fatal(err)
		}
	}
	lp := &leasePinRig{pinRig: r}
	lp.lease(t, "box-b")
	tag("@c-002, held on unlisted box-b", task, "", "@c-002 run it", "box-a") // CONTROL
	r.flaky.failTopic.Store(true)
	tag("a lookup error", task, "", "@c-002@box-a run it", hub.CodeChannelPinsUnavailable) // CONTROL: fail closed
}

// Receive (recvAgents): rows queued for box-b before the discussion was
// pinned to box-a.
func TestRecvTopicBoxPin(t *testing.T) {
	r := newPinRig(t, false)
	s := r.cli(t, r.a)
	task := r.topicIn(t, s, "free")
	queue := func(channel, topic, parent string) string {
		t.Helper()
		id, err := r.post(t, s, r.a, "GRK-03", "CLE-08", "box-b", channel, topic, parent)
		if err != nil || !r.queuedFor(t, id, "box-b") {
			t.Fatalf("queue a row for box-b: %v", err)
		}
		return id
	}
	held := []string{queue("free", task, ""), queue("", task, ""), queue("free", uuidV4(), task)}
	other := queue("free", uuidV4(), "")
	r.pinTask(t, task, "box-a")
	got := drained(t, r, r.b, "CLE-08")
	if len(got) != 1 { // CONTROL: the tagged, the untagged and the reply thread's row are dropped
		t.Fatalf("box-b received %d rows, want only the other topic's", len(got))
	}
	if id, _ := recvMsgID(t, got[0]); id != other {
		t.Fatalf("box-b received %s, want %s", id, other)
	}
	r.flaky.failTopic.Store(true)
	r.pinTask(t, task)
	if n := len(drained(t, r, r.b, "CLE-08")); n != 0 { // CONTROL: fail closed
		t.Fatalf("a lookup error delivered %d rows", n)
	}
	for _, id := range held { // so clearing the pin delivers them
		if st, err := r.e.st.DeliveryState(context.Background(), r.tid, id, "box-b"); err != nil || st != store.StateQueued {
			t.Fatalf("a dropped row is %q (%v), want it still queued", st, err)
		}
	}
	// A pinned box that is revoked: its row stays, no other box steps in.
	r.pinTask(t, task, "box-b")
	r.flaky.failTopic.Store(false)
	if err := r.e.st.RevokePin(context.Background(), r.tid, "box-b", time.Now(), time.Now()); err != nil {
		t.Fatal(err)
	}
	id, err := r.post(t, s, r.a, "GRK-03", hub.BroadcastID, hub.WUIBox, "free", task, "")
	if err == nil || r.queuedFor(t, id, "box-a") { // CONTROL
		t.Fatalf("a topic pinned to a revoked box ran on box-a: %v", err)
	}
}

// topicFallback is a rig with fallback on, box-desk's responder CLE-001 and
// box-a online, and the count of posts each got.
func topicFallback(t *testing.T) (r *pinRig, post func(task string), got func() (desk, a int)) {
	t.Helper()
	r = newPinRig(t, true)
	ctx := context.Background()
	desk := r.e.box(r.tid, "box-desk", "CLE-001")
	r.e.pin(r.tid, desk)
	if err := r.e.st.(store.Fallbacks).SetTenantResponders(ctx, r.tid, []string{"CLE-001"}); err != nil {
		t.Fatal(err)
	}
	r.quiet(t) // no agent members, so every post falls back
	if err := r.e.st.SetChannelBoxPins(ctx, r.tid, "quiet", nil, r.human); err != nil {
		t.Fatal(err)
	}
	for _, b := range []*box{desk, r.a} {
		s, err := b.c.Dial(ctx, wire.RoleBox)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { closeWait(s) })
	}
	w := dialMember(t, r.e, r.tid, "Owner", r.human)
	post = func(task string) { t.Helper(); threadFrame(t, w, uuidV4(), task, "quiet", 1, "anyone?") }
	got = func() (int, int) {
		return len(inbox(t, desk, "CLE-001")), len(inbox(t, r.a, "CLE-07")) + len(inbox(t, r.a, "GRK-03"))
	}
	return r, post, got
}

// Fallback (fallbackPost).
func TestFallbackTopicBoxPin(t *testing.T) {
	r, post, got := topicFallback(t)
	task := uuidV4()
	r.pinTask(t, task, "box-a")
	post(task)
	eventually(t, "the listed box-a takes the fallback", func() bool { _, a := got(); return a == 1 })
	if d, _ := got(); d != 0 { // CONTROL: the responder list does not override the pin
		t.Fatalf("the responder on unlisted box-desk got %d posts", d)
	}
	r.flaky.failTopic.Store(true)
	post(task)
	watch(300*time.Millisecond, func() bool { d, a := got(); return d+a > 1 })
	if d, a := got(); d+a != 1 { // CONTROL: fail closed
		t.Fatalf("a lookup error ran a fallback: %d posts in all, want 1", d+a)
	}
	r.flaky.failTopic.Store(false)
	post(uuidV4())
	eventually(t, "the responder takes an unpinned topic's post", func() bool { d, _ := got(); return d == 1 })
}

// Posting (agentInChannel).
func TestAgentInTopicBoxPin(t *testing.T) {
	r := newPinRig(t, false)
	a, b := r.cli(t, r.a), r.cli(t, r.b)
	task, lob := r.topicIn(t, a, "free"), r.topicIn(t, a, "lobby")
	say := func(s *hubclient.Session, from *box, agent, channel, topic, parent string) error {
		t.Helper()
		id, err := r.post(t, s, from, agent, hub.BroadcastID, hub.WUIBox, channel, topic, parent)
		if (err == nil) != r.stored(t, id) {
			t.Fatalf("post in #%s: err %v, stored %v", channel, err, r.stored(t, id))
		}
		return err
	}
	if err := say(b, r.b, "CLE-08", "free", task, ""); err != nil {
		t.Fatalf("before the pin: %v", err)
	}
	r.pinTask(t, task, "box-a")
	r.pinTask(t, lob, "box-a")
	refusedWith(t, "box-b in the pinned topic", say(b, r.b, "CLE-08", "free", task, ""), "unknown_channel")       // CONTROL
	refusedWith(t, "box-b in its reply thread", say(b, r.b, "CLE-08", "free", uuidV4(), task), "unknown_channel") // CONTROL
	refusedWith(t, "box-b in a pinned #lobby topic", say(b, r.b, "CLE-08", "lobby", lob, ""), "unknown_channel")  // CONTROL: QD1
	refusedWith(t, "box-b in #ops, no topic pin", say(b, r.b, "CLE-08", "ops", uuidV4(), ""), "unknown_channel")  // CONTROL: the channel's list
	for what, err := range map[string]error{
		"box-a in the pinned topic":        say(a, r.a, "CLE-07", "free", task, ""),
		"box-a in the pinned #lobby topic": say(a, r.a, "CLE-07", "lobby", lob, ""),
		"box-b in another topic":           say(b, r.b, "CLE-08", "free", uuidV4(), ""),
		"box-b in another #lobby topic":    say(b, r.b, "CLE-08", "lobby", uuidV4(), ""),
	} {
		if err != nil {
			t.Errorf("%s: %v", what, err)
		}
	}
	r.flaky.failTopic.Store(true)
	if err := say(a, r.a, "CLE-07", "free", task, ""); err == nil { // CONTROL: fail closed
		t.Fatal("a lookup error let CLE-07 post")
	}
}

// #ops and #quiet are pinned to box-a and the discussion to box-b: it runs on
// no box (owner QD2). Nothing is delivered and no fallback runs. CONTROL: an
// empty effective list read as "unpinned" runs it on every box.
func TestTopicBoxPinNoSharedBox(t *testing.T) {
	r, post, got := topicFallback(t)
	a, b := r.cli(t, r.a), r.cli(t, r.b)
	task := r.topicIn(t, a, "ops")
	r.pinTask(t, task, "box-b")
	w := dialMember(t, r.e, r.tid, "Owner", r.human)
	id := uuidV4()
	if ack := browserSend(t, w, map[string]any{"msg_id": id, "task_id": task, "channel": "ops", "is_parent": 0, "body": "who runs this?"}); ack["type"] != "ack" {
		t.Fatalf("a person's post: %v", ack)
	}
	r.queuedOn(t, "a person's post", id, false, false)
	_, err := r.post(t, a, r.a, "GRK-03", "CLE-07", "box-a", "", task, "")
	refusedWith(t, "an untagged leg on box-a", err, "this discussion runs on no box: its boxes and the channel's share none")
	for _, p := range []struct {
		s     *hubclient.Session
		b     *box
		agent string
	}{{a, r.a, "GRK-03"}, {b, r.b, "CLE-08"}} {
		_, err := r.post(t, p.s, p.b, p.agent, hub.BroadcastID, hub.WUIBox, "ops", task, "")
		refusedWith(t, p.agent+" posts", err, "unknown_channel")
	}
	// #ops's own topic opening goes to its other online member, CLE-07. The
	// hub's ack does not wait for box-a's inbox write: counted before it, a
	// late write looks like a fallback (SPL-10391).
	eventually(t, "box-a has the opening post of #ops", func() bool { _, n := got(); return n == 1 })
	before, beforeA := got()
	if err := r.e.st.SetChannelBoxPins(context.Background(), r.tid, "quiet", []string{"box-desk"}, r.human); err != nil {
		t.Fatal(err)
	}
	quiet := uuidV4()
	r.pinTask(t, quiet, "box-a")
	post(quiet)
	watch(300*time.Millisecond, func() bool { d, n := got(); return d != before || n != beforeA })
	if d, n := got(); d != before || n != beforeA {
		t.Fatalf("a fallback ran: box-desk %d -> %d, box-a %d -> %d", before, d, beforeA, n)
	}
}

// The box reads of one topic (channelCarryDoor, boxMemberReadsFile): box-b
// reads neither the agent count nor a file of a discussion pinned to box-a.
func TestReadTopicBoxPin(t *testing.T) {
	r := newPinRig(t, false)
	b := r.cli(t, r.b)
	task, file := uuidV4(), strings.Repeat("b7", 32)
	putFileRow(t, r.e, r.tid, task, "free", "HUM-1", hub.WUIBox, file, time.Now())
	ageBlob(t, r.e, r.tid, file, time.Now().Add(-2*hub.FileUploadGrace))
	token := r.e.uploadToken(r.tid, r.b)
	topic := r.topicIn(t, r.cli(t, r.a), "ops") // box-b holds nothing of it
	r.pinOps(t)
	want := func(what string, count, status int) {
		t.Helper()
		if n, err := b.AgentCount(context.Background(), topic); err != nil || n != count {
			t.Fatalf("%s: agent count %d (%v), want %d", what, n, err, count)
		}
		if got, _ := r.e.getFile(r.tid, file, token); got != status {
			t.Fatalf("%s: file %d, want %d", what, got, status)
		}
	}
	want("no pin", 1, http.StatusOK)
	r.pinTask(t, task, "box-a")
	r.pinTask(t, topic, "box-a")
	want("pinned to box-a", 0, http.StatusNotFound) // CONTROL
	r.pinTask(t, task)
	r.pinTask(t, topic)
	r.flaky.failTopic.Store(true)
	want("a lookup error", 0, http.StatusNotFound) // CONTROL: fail closed
}
