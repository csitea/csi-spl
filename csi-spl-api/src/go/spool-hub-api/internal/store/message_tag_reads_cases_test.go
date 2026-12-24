package store

import (
	"context"
	"reflect"
	"slices"
	"testing"
	"time"
)

// What happens to a tagged message after it is written, as the tag reads of
// spec 212 row M3 show it (SPL-9440): the same instant, a delete, an expiry,
// an edit, a move, an agent added to a DM.
//
//	go test ./internal/store -run TaggedMessages -v

// ids reads q across topics and in the topic task, and expects want of both.
func (r *tagReadRig) ids(what string, q TaggedMsgQuery, task string, want ...string) {
	r.t.Helper()
	if want == nil {
		want = []string{}
	}
	for _, in := range []string{"", task} {
		q.TaskID = in
		if got := taggedIDs(r.read(q)); !reflect.DeepEqual(got, want) {
			r.t.Errorf("%s (topic %q): %v, want %v", what, in, got, want)
		}
	}
}

// Messages of one instant page by msg_id: each once, none lost, whatever the
// page's size, across topics and in one.
// RED CONTROL: the cursor on received_at alone (Postgres: scope(); Memory:
// ReceivedAt.After) -> the pages after the first lose the instant's others.
func TestTaggedMessagesSameInstant(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			r, task := newTagReadRig(t, s), uuid4()
			first := r.put(task, ChannelLobby, "before", nil, "x")
			at, same := r.base.Add(10*time.Second), []string{}
			for range 5 {
				same = append(same, r.put(task, ChannelLobby, "same", func(m *Message) { m.ReceivedAt = at }, "x"))
			}
			r.n = 20
			last := r.put(task, ChannelLobby, "after", nil, "x")
			slices.Sort(same)
			want := append(append([]string{first}, same...), last)
			for _, in := range []string{"", task} {
				for limit := 1; limit <= 3; limit++ {
					got, q := []string{}, TaggedMsgQuery{Tags: []string{"x"}, TaskID: in, Limit: limit}
					for len(got) <= len(want) {
						page := r.read(q)
						if len(page) == 0 {
							break
						}
						got = append(got, taggedIDs(page)...)
						q.AfterAt, q.AfterID = page[len(page)-1].ReceivedAt, page[len(page)-1].MsgID
					}
					if !reflect.DeepEqual(got, want) {
						t.Errorf("topic %q, pages of %d: %v, want %v", in, limit, got, want)
					}
				}
			}
		})
	}
}

// A deleted message and one whose retention ended at this very instant are
// gone; a moment earlier the latter still reads.
// RED CONTROLS: door() (liveLocked) without expires_at -> the expired one
// comes back; DeleteMessage deleting nothing -> the deleted one stays.
func TestTaggedMessagesDeletedExpired(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			r, task, end := newTagReadRig(t, s), uuid4(), time.Duration(30)*time.Minute
			kept := r.put(task, ChannelLobby, "kept", nil, "x")
			expires := r.put(task, ChannelLobby, "expires", func(m *Message) { m.ExpiresAt = r.base.Add(end) }, "x")
			deleted := r.put(task, ChannelLobby, "deleted", nil, "x")
			q := TaggedMsgQuery{Tags: []string{"x"}, Reader: "HUM-1", Now: r.base.Add(end - time.Second)}
			r.ids("CONTROL: all live", q, task, kept, expires, deleted)
			if err := s.DeleteMessage(context.Background(), r.tid, deleted); err != nil {
				t.Fatal(err)
			}
			r.ids("one deleted", q, task, kept, expires)
			q.Now = r.base.Add(end)
			r.ids("one expired", q, task, kept)
		})
	}
}

// An edit that names another issue moves the message from the one's tag to
// the other's, and the read carries the edited envelope, its revision and the
// reconciled tags, a manual one kept.
// RED CONTROL: ApplyEdit without the issue tag sync -> spl-1 still lists it
// and spl-2 does not.
func TestTaggedMessagesEdited(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newIssueTagFixture(t, s)
			r := &tagReadRig{t: t, s: s, tid: f.a, base: f.at}
			task := uuid4()
			msg := f.insert(t, f.msgIn(task, "about SPL-1"))
			f.manual(t, f.a, msg, "keep-me", "")
			spl1, spl2 := TaggedMsgQuery{Tags: []string{"spl-1"}}, TaggedMsgQuery{Tags: []string{"spl-2"}}
			r.ids("CONTROL: spl-1 before", spl1, task, msg)
			r.ids("CONTROL: spl-2 before", spl2, task)
			f.edit(t, f.a, msg, "about SPL-2")
			r.ids("spl-1 after", spl1, task)
			r.ids("spl-2 after", spl2, task, msg)
			got := r.read(TaggedMsgQuery{Tags: []string{"keep-me", "spl-2"}})
			if len(got) != 1 {
				t.Fatalf("either tag: %v", taggedIDs(got))
			}
			if m := got[0]; m.Revision != 2 || m.EditedBy != "CLE-07" || !m.EditedAt.Equal(f.at.Add(time.Second)) ||
				string(m.Env)[:6] != `{"e":"` || !reflect.DeepEqual(m.Tags, []string{"keep-me", "spl-2"}) {
				t.Errorf("the edited message: revision %d by %q at %v env %s tags %v", m.Revision, m.EditedBy, m.EditedAt, m.Env, m.Tags)
			}
		})
	}
}

// A move carries the tags: a topic moved to a members-only channel reads
// there for its members and for nobody else; a message moved to another topic
// reads under that topic's id, channel and title, and no longer in its old.
// RED CONTROL: door() on moved_from_channel (Memory: Move.FromChannel) in
// place of channel -> the outsider still reads the moved topic.
func TestTaggedMessagesMoved(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx, r, from, to := context.Background(), newTagReadRig(t, s), uuid4(), uuid4()
			card := r.put(from, ChannelLobby, "from here", nil, "x")
			reply := r.put(from, ChannelLobby, "a reply", func(m *Message) { m.IsParent = 0 }, "x", "y")
			dest := r.put(to, ChannelAlerts, "to there", nil)
			at := r.base.Add(time.Minute)
			out := TaggedMsgQuery{Tags: []string{"x"}, Reader: "HUM-5"}
			in := out
			in.ReaderChannels = []string{"priv"}
			r.ids("CONTROL: before", out, from, card, reply)

			if _, err := s.MoveMessage(ctx, r.tid, MoveMessageReq{MsgID: reply, ToTask: to, ToChannel: ChannelAlerts, By: "HUM-1", At: at, NotBefore: r.base.Add(4 * time.Second)}); err != nil {
				t.Fatal(err)
			}
			in1, in2 := out, out
			in1.TaskID, in2.TaskID = from, to
			if got := taggedIDs(r.read(in1)); !reflect.DeepEqual(got, []string{card}) {
				t.Errorf("the old topic: %v, want the card only", got)
			}
			if got := taggedIDs(r.read(in2)); !reflect.DeepEqual(got, []string{reply}) {
				t.Errorf("the new topic (card %s): %v, want the reply", dest, got)
			}
			all := r.read(out)
			if len(all) != 2 || all[1].MsgID != reply || all[1].TaskID != to || all[1].RowChannel != ChannelAlerts || all[1].TopicTitle != "to there" ||
				all[1].Move.FromTask != from || !reflect.DeepEqual(all[1].Tags, []string{"x", "y"}) {
				t.Errorf("the moved message: %+v", all)
			}

			if _, err := s.MoveTopic(ctx, r.tid, card, from, "priv", "HUM-1", at); err != nil {
				t.Fatal(err)
			}
			if got := taggedIDs(r.read(out)); !reflect.DeepEqual(got, []string{reply}) {
				t.Errorf("an outsider of the new channel: %v, want the reply only", got)
			}
			if got := r.read(in); len(got) != 2 || got[0].MsgID != card || got[0].RowChannel != "priv" || got[0].TopicTitle != "from here" {
				t.Errorf("a member of the new channel: %+v", got)
			}
		})
	}
}

// A channel moved to another workspace: its tagged reply reads there by the
// same slug, and no longer in the workspace it left. Postgres only, as the
// move is.
// RED CONTROL: remapTopicTagsTx skipping kind 'message' -> <DST> lists none.
func TestTaggedMessagesChannelMove(t *testing.T) {
	f := seedMove(t)
	ctx, now := context.Background(), time.Now().UTC()
	if _, err := f.pg.AddMessageTag(ctx, MessageTagWrite{Tenant: f.src, MsgID: f.reply, Raw: "moved", By: f.both, At: now}); err != nil {
		t.Fatal(err)
	}
	src, dst := &tagReadRig{t: t, s: f.pg, tid: f.src, base: now}, &tagReadRig{t: t, s: f.pg, tid: f.dst, base: now}
	q := TaggedMsgQuery{Tags: []string{"moved"}, Reader: f.both, ReaderChannels: []string{f.ch}}
	src.ids("CONTROL: <SRC> before", q, f.tA, f.reply)
	dst.ids("CONTROL: <DST> before", q, f.tA)
	f.apply(t, f.req())
	src.ids("<SRC> after", q, f.tA)
	dst.ids("<DST> after", q, f.tA, f.reply)
	if got := dst.read(q); len(got) != 1 || got[0].RowChannel != f.ch || !reflect.DeepEqual(got[0].Tags, []string{"moved"}) {
		t.Errorf("the message in <DST>: %+v", got)
	}
}

// An agent added to the DM HUM-1 <-> HUM-2 (spec 151): its tagged reply there
// reads for both ends, and only while it was added; its private line to HUM-1
// and everything here stay closed to HUM-3.
// RED CONTROL: door() without dmAgentDoorSQL (readableLocked without the
// dm_agents rule) -> HUM-2 misses the reply; without its added_at / removed_at
// -> HUM-2 reads the early and the late line.
func TestTaggedMessagesDMAgent(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx, ds, r, pair := context.Background(), s.(DMAgentStore), newTagReadRig(t, s), dmPair12(t)
			dm, priv := uuid4(), uuid4()
			line := func(task string, from, to DMEnd, body string) string {
				return r.put(task, "", body, func(m *Message) {
					m.FromID, m.FromBox, m.ToID, m.ToBox = from.ID, from.Box, to.ID, to.Box
				}, "x")
			}
			between := func() time.Time { return r.base.Add(time.Duration(r.n)*time.Second + 500*time.Millisecond) }
			opening := line(dm, dmHum1, dmHum2, "opening")
			early := line(dm, dmAgent, dmHum1, "before it was added")
			if err := ds.AddDMAgent(ctx, r.tid, pair, dmAgent, "HUM-1", between()); err != nil {
				t.Fatal(err)
			}
			reply := line(dm, dmAgent, dmHum1, "the reply")
			private := line(priv, dmAgent, dmHum1, "private")
			if err := ds.RemoveDMAgent(ctx, r.tid, pair, dmAgent, between()); err != nil {
				t.Fatal(err)
			}
			late := line(dm, dmAgent, dmHum1, "after it was removed")
			for _, c := range []struct {
				as, task string
				want     []string
			}{
				{"HUM-1", "", []string{opening, early, reply, private, late}},
				{"HUM-1", dm, []string{opening, early, reply, late}},
				{"HUM-2", "", []string{opening, reply}},
				{"HUM-2", dm, []string{opening, reply}},
				{"HUM-2", priv, []string{}},
				{"HUM-3", "", []string{}},
				{"HUM-3", dm, []string{}},
			} {
				if got := taggedIDs(r.read(TaggedMsgQuery{Tags: []string{"x"}, Reader: c.as, TaskID: c.task})); !reflect.DeepEqual(got, c.want) {
					t.Errorf("%s, topic %q: %v, want %v", c.as, c.task, got, c.want)
				}
			}
		})
	}
}
