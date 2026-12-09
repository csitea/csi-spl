package hub_test

import (
	"context"
	"crypto/ed25519"
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 185 row F2 (7.1.1-7.1.3): a send frame with forward_of stores a plain
// copy of a card the forwarder may read in an existing topic the forwarder
// may read, with fwd_of = the root msg_id. Memory, and Postgres under
// SPOOL_TEST_PG_DSN (PRE_PUSH_TIER=full).

// fwdRig is selectRig (topic_select_test.go) plus an agent c-007 on box-a,
// dispatchable from the browser (box-wui pinned with the hub's key).
type fwdRig struct {
	*selectRig
	ctx context.Context
}

func newFwdRig(t *testing.T) *fwdRig {
	t.Helper()
	_, key, _ := ed25519.GenerateKey(nil)
	r := &fwdRig{selectRig: newSelectRig(t, func(o *hub.Options) { o.WUIKey = key }), ctx: context.Background()}
	a := r.e.box(r.tid, "box-a", "c-007")
	r.e.pin(r.tid, a)
	if err := r.e.st.SetRoster(r.ctx, r.tid, "box-a", []string{"c-007"}, time.Now()); err != nil {
		t.Fatal(err)
	}
	if err := r.e.st.PutPin(r.ctx, r.tid, hub.WUIBox, key.Public().(ed25519.PublicKey), true, time.Now().Add(time.Hour), time.Now()); err != nil {
		t.Fatal(err)
	}
	return r
}

// row stores one card of task by from on fromBox, carrying file when it is
// not "" (and the blob behind it), and returns it.
func (r *fwdRig) row(t *testing.T, task, channel, fromBox, from, to, body, file string) store.Message {
	t.Helper()
	files := `[]`
	if file != "" {
		files = `[{"mode":"blob","kind":"file","file_id":"` + file + `","name":"plan.pdf","sha256":"` + file + `"}]`
		key, err := blob.Key(r.tid, file)
		if err != nil {
			t.Fatal(err)
		}
		if err := (blob.Dir{Root: r.e.blobs}).Put(r.ctx, key, []byte("the bytes")); err != nil {
			t.Fatal(err)
		}
	}
	id := uuidV4()
	b, _ := json.Marshal(body)
	at := time.Now().UTC().Truncate(time.Second).Add(-time.Minute)
	inner := `{"v":1,"msg_id":"` + id + `","task_id":"` + task + `","ts":"` + at.Format(time.RFC3339) + `","from":"` + from +
		`","to":"` + to + `","kind":"note","body":` + string(b) + `,"files":` + files + `}`
	ch := ""
	if channel != "" {
		ch = `"channel":"` + channel + `",`
	}
	raw := `{"from_box":"` + fromBox + `","to_box":"box-wui",` + ch + `"msg":` + inner + `,"sig":""}`
	m := store.Message{TenantID: r.tid, MsgID: id, TaskID: task, Channel: channel, TS: at,
		FromBox: fromBox, FromID: from, ToBox: "box-wui", ToID: to, Kind: "note", Body: body,
		Files: []byte(files), Msg: []byte(inner), Env: []byte(raw),
		ReceivedAt: at, ExpiresAt: at.Add(30 * 24 * time.Hour)}
	if _, err := r.e.st.InsertMessage(r.ctx, m); err != nil {
		t.Fatal(err)
	}
	return m
}

// fwdFrame is the WUI's forward of src into task (channel "" = a DM topic).
func fwdFrame(msgID, task, channel, src string) map[string]any {
	f := map[string]any{"type": "send", "msg_id": msgID, "task_id": task, "forward_of": src, "is_parent": 0}
	if channel != "" {
		f["channel"] = channel
	}
	return f
}

// stored is the editable row of id; it fails the test when id is not stored.
func (r *fwdRig) stored(t *testing.T, id string) store.EditableMessage {
	t.Helper()
	m, err := r.e.st.GetEditable(r.ctx, r.tid, id, time.Now())
	if err != nil {
		t.Fatalf("%s: %v", id, err)
	}
	return m
}

// A forward of a readable card into an existing readable topic stores the
// source's body and files verbatim, from = the forwarder, kind note, and
// fwd_of = the source; nothing on the ack or the stored v:1 / envelope says
// it is a forward (Q1). Into a channel topic and into a DM topic (Q5), of
// another author's card. A resend of the same msg_id re-acks.
func TestForwardStoresPlainCopy(t *testing.T) {
	r := newFwdRig(t)
	c := r.dial(t, r.author)
	file := strings.Repeat("d", 64)
	src := r.row(t, r.pub, "feedback", "box-wui", r.other, "ALL-0", "the release plan, see the file", file)
	dm := uuidV4() // a DM topic of other and the forwarder
	r.row(t, dm, "", "box-wui", r.other, r.author, "a DM line", "")
	for _, x := range [][2]string{{r.mine, "mine"}, {dm, ""}} {
		id := uuidV4()
		ack := mcSend(t, c, fwdFrame(id, x[0], x[1], src.MsgID))
		if ack["type"] != "ack" {
			t.Fatalf("forward into %q: %v, want ack", x[1], ack)
		}
		if _, ok := ack["fwd_of"]; ok {
			t.Fatalf("the ack shows fwd_of: %v", ack)
		}
		got := r.stored(t, id)
		if got.Body != src.Body || got.Kind != "note" || got.TaskID != x[0] || got.FwdOf != src.MsgID {
			t.Fatalf("forward into %q stored body=%q kind=%q task=%s fwd_of=%q", x[1], got.Body, got.Kind, got.TaskID, got.FwdOf)
		}
		var inner msg.Message
		if err := json.Unmarshal(got.Msg, &inner); err != nil {
			t.Fatal(err)
		}
		if inner.From == r.other || !strings.HasPrefix(inner.From, "HUM-") || len(inner.Files) != 1 || inner.Files[0].FileID != file {
			t.Fatalf("forward v:1: from=%q files=%+v (want the forwarder and the source's file)", inner.From, inner.Files)
		}
		for _, b := range [][]byte{got.Msg, got.Env} {
			if strings.Contains(string(b), "fwd_of") || strings.Contains(string(b), "forward_of") {
				t.Fatalf("the stored card names the forward: %s", b)
			}
		}
		if again := mcSend(t, c, fwdFrame(id, x[0], x[1], src.MsgID)); again["type"] != "ack" {
			t.Fatalf("resend: %v, want a re-ack", again)
		}
	}
}

// A forward of a forward stores the ROOT (7.1.2): M1 -> M2 -> M3 store
// fwd_of = M1 on both M2 and M3. RED CONTROL: store the source's msg_id
// (drop forwardRoot's fwd_of branch) and M3 stores M2.
func TestForwardChainStoresRoot(t *testing.T) {
	r := newFwdRig(t)
	c := r.dial(t, r.author)
	m1 := r.row(t, r.pub, "feedback", "box-wui", r.other, "ALL-0", "the first words", "")
	m2, m3 := uuidV4(), uuidV4()
	if a := mcSend(t, c, fwdFrame(m2, r.mine, "mine", m1.MsgID)); a["type"] != "ack" {
		t.Fatalf("M2: %v", a)
	}
	if a := mcSend(t, c, fwdFrame(m3, r.lob, store.ChannelLobby, m2)); a["type"] != "ack" {
		t.Fatalf("M3: %v", a)
	}
	for _, id := range []string{m2, m3} {
		if got := r.stored(t, id); got.FwdOf != m1.MsgID || got.Body != m1.Body {
			t.Fatalf("%s: fwd_of=%q body=%q, want %s and the root's body", id, got.FwdOf, got.Body, m1.MsgID)
		}
	}
	if got := r.stored(t, m1.MsgID); got.FwdOf != "" {
		t.Fatalf("the root stores fwd_of %q", got.FwdOf)
	}
}

// Every refusal of 7.1.1 answers its token and stores nothing. RED CONTROLS:
// (1) drop forwardSource's canReadMessage and the card of #theirs (a channel
// the forwarder is not in) is forwarded; (2) drop forwardTarget and an
// unknown task_id opens a new topic. The same frames with a readable source
// and an existing target ack (TestForwardStoresPlainCopy).
func TestForwardRefusals(t *testing.T) {
	r := newFwdRig(t)
	c := r.dial(t, r.author)
	ok := r.row(t, r.pub, "feedback", "box-wui", r.other, "ALL-0", "readable", "").MsgID
	theirs := r.row(t, r.theirs, "theirs", "box-wui", r.other, "ALL-0", "members of theirs only", "").MsgID
	locked := r.row(t, r.locked, "feedback", "box-own", "CLE-01", "ALL-0", "behind the box lock", "").MsgID
	with := func(f map[string]any, k string, v any) map[string]any {
		if v == nil {
			delete(f, k)
		} else {
			f[k] = v
		}
		return f
	}
	cases := []struct {
		what, token string
		f           map[string]any
	}{
		{"forward_of not a UUID", "bad_json", fwdFrame("", r.mine, "mine", "not-a-uuid")},
		{"a body", "bad_json", with(fwdFrame("", r.mine, "mine", ok), "body", "my words")},
		{"files", "bad_json", with(fwdFrame("", r.mine, "mine", ok), "files", []any{map[string]any{"file_id": strings.Repeat("e", 64), "name": "x"}})},
		{"is_parent 1", "bad_json", with(fwdFrame("", r.mine, "mine", ok), "is_parent", 1)},
		{"is_parent absent (1)", "bad_json", with(fwdFrame("", r.mine, "mine", ok), "is_parent", nil)},
		{"a to", "bad_json", with(fwdFrame("", r.mine, "mine", ok), "to", "c-007")},
		{"a to_box", "bad_json", with(fwdFrame("", r.mine, "mine", ok), "to_box", "box-a")},
		{"an mc_id (plan H2)", "bad_json", with(fwdFrame("", r.mine, "mine", ok), "mc_id", uuidV4())},
		{"a missing source", "forward_not_found", fwdFrame("", r.mine, "mine", uuidV4())},
		{"a source in a channel the forwarder is not in", "forward_not_found", fwdFrame("", r.mine, "mine", theirs)},
		{"a source behind a box lock", "forward_not_found", fwdFrame("", r.mine, "mine", locked)},
		{"an unknown task_id", "forward_no_topic", fwdFrame("", uuidV4(), "mine", ok)},
		{"a topic the forwarder may not read", "forward_no_topic", fwdFrame("", r.theirs, "theirs", ok)},
		{"an archived topic", "topic_archived", fwdFrame("", r.arch, "feedback", ok)},
	}
	for _, x := range cases {
		id := uuidV4()
		x.f["msg_id"] = id
		got := mcSend(t, c, x.f)
		if got["type"] != "error" || got["error"] != x.token {
			t.Errorf("%s: %v, want error %s", x.what, got, x.token)
		}
		if isStored(t, r.e, r.tid, id) {
			t.Errorf("%s: stored", x.what)
		}
	}
	// The two 404s say the same for every miss: never that the card or the topic exists.
	a := mcSend(t, c, with(fwdFrame(uuidV4(), r.mine, "mine", uuidV4()), "msg_id", uuidV4()))
	b := mcSend(t, c, with(fwdFrame(uuidV4(), r.mine, "mine", theirs), "msg_id", uuidV4()))
	if a["detail"] != b["detail"] || a["status"] != b["status"] {
		t.Fatalf("missing and unreadable answer differently: %v / %v", a, b)
	}
}

// Q6: the forwarded text's @agent dispatches no work, its @person writes no
// non-member note, and an @forwarder does not make the forward a note to
// self (plan H3); a trailing prio:N stays in the body. A forward into a
// topic with an agent reaches that agent as any reply. RED CONTROL (3):
// let wuiRecipient read a forward's body and the forward of "@c-007 run
// tests" is queued for box-a; the CONTROL sends below show the same body
// posted by hand does each of those things.
func TestForwardReadsNoMention(t *testing.T) {
	r := newFwdRig(t)
	c := r.dial(t, r.author)
	cmd := r.row(t, r.pub, "feedback", "box-wui", r.other, "ALL-0", "@c-007 run tests", "")
	fwd := uuidV4()
	if a := mcSend(t, c, fwdFrame(fwd, r.lob, store.ChannelLobby, cmd.MsgID)); a["type"] != "ack" || a["to_box"] != nil {
		t.Fatalf("forward of an @agent command: %v, want an ack with no to_box", a)
	}
	ctl := uuidV4()
	f := map[string]any{"type": "send", "msg_id": ctl, "task_id": r.lob, "channel": store.ChannelLobby, "is_parent": 0, "body": cmd.Body}
	if a := mcSend(t, c, f); a["type"] != "ack" || a["to_box"] != "box-a" {
		t.Fatalf("CONTROL: the same body by hand: %v, want a dispatch to box-a", a)
	}
	if q, _ := r.e.st.QueuedFor(r.ctx, r.tid, "box-a", time.Now()); len(q) != 1 || q[0].MsgID != ctl {
		t.Fatalf("queued for box-a: %+v, want only the control %s", q, ctl)
	}

	// An @other in #mine (other is not in it) writes the hub's non-member note for a post, not a forward.
	tag := r.row(t, r.pub, "feedback", "box-wui", r.other, "ALL-0", "ask @"+r.other+" again prio:2", "")
	fwd = uuidV4()
	if a := mcSend(t, c, fwdFrame(fwd, r.mine, "mine", tag.MsgID)); a["type"] != "ack" {
		t.Fatalf("forward of an @mention: %v", a)
	}
	if got := r.stored(t, fwd); got.Body != tag.Body {
		t.Fatalf("forward body %q, want %q (prio:N kept)", got.Body, tag.Body)
	}
	ctl = uuidV4()
	f = map[string]any{"type": "send", "msg_id": ctl, "task_id": r.mine, "channel": "mine", "is_parent": 0, "body": tag.Body}
	if a := mcSend(t, c, f); a["type"] != "ack" {
		t.Fatalf("CONTROL post: %v", a)
	}
	note := func(id string) string { return uid.FromSeed("spool-mention-non-member:" + id) }
	eventually(t, "the control's non-member note", func() bool { return isStored(t, r.e, r.tid, note(ctl)) })
	if isStored(t, r.e, r.tid, note(fwd)) {
		t.Fatal("the forward wrote a non-member note")
	}

	// A DM topic where c-007 (box-a) wrote: an ALL-0 reply goes to it. A
	// forward whose text tags only the forwarder is still that reply (H3).
	dm := uuidV4()
	r.row(t, dm, "", "box-a", "c-007", r.author, "hello from the agent", "")
	self := r.row(t, r.pub, "feedback", "box-wui", r.other, "ALL-0", "@"+r.author+" remember this", "")
	if a := mcSend(t, c, fwdFrame(uuidV4(), dm, "", self.MsgID)); a["type"] != "ack" || a["to"] != "c-007" || a["to_box"] != "box-a" {
		t.Fatalf("forward into the agent's DM: %v, want to c-007 on box-a", a)
	}
}

// A card the demo moderation hid is gone for a forwarder too: the one
// forward_not_found; unhidden, the same forward acks (the control).
func TestForwardHiddenSource(t *testing.T) {
	e, demo := demoEnv(t)
	author, other := seat(t, e, demo, rbac.Developer), seat(t, e, demo, rbac.Developer)
	now := time.Now().UTC().Truncate(time.Second)
	target := putRow(t, e, demo, uuidV4(), store.ChannelLobby, other, "ALL-0", "the target topic", now.Add(-2*time.Minute)).TaskID
	src := putRow(t, e, demo, uuidV4(), store.ChannelLobby, other, "ALL-0", "a hidden card", now.Add(-time.Minute))
	mm := e.st.(store.MessageModeration)
	if err := mm.SetHidden(context.Background(), demo, src.MsgID, true, other, now); err != nil {
		t.Fatal(err)
	}
	c := dialMember(t, e, demo, "x", author)
	if a := mcSend(t, c, fwdFrame(uuidV4(), target, store.ChannelLobby, src.MsgID)); a["error"] != "forward_not_found" {
		t.Fatalf("forward of a hidden card: %v, want forward_not_found", a)
	}
	if err := mm.SetHidden(context.Background(), demo, src.MsgID, false, other, now); err != nil {
		t.Fatal(err)
	}
	if a := mcSend(t, c, fwdFrame(uuidV4(), target, store.ChannelLobby, src.MsgID)); a["type"] != "ack" {
		t.Fatalf("CONTROL: the unhidden card: %v, want ack", a)
	}
}
