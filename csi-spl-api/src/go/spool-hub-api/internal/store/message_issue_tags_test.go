// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"reflect"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Spec 212 row M2 (SPL-8921): a message that names an issue id gets that id
// as a tag. Memory always; Postgres with a DSN (PRE_PUSH_TIER=full).
//
//	go test ./internal/store -run 'IssueKeysIn|MessageIssueTag' -v

// TestIssueKeysInBoundaryTable is spec 212 4.2's table, plus the case of the
// prefix and a foreign prefix.
// RED CONTROL: drop issueKeyBounded's right-hand check and "SPL-12a" and
// "SPL-12.js" read 12; drop the fence range and the fenced key reads 12.
func TestIssueKeysInBoundaryTable(t *testing.T) {
	cases := []struct {
		name, body string
		want       []int
	}{
		{"exact", "See SPL-12 for details", []int{12}},
		{"12 vs 123", "SPL-123 and SPL-12", []int{123, 12}},
		{"prefix neighbours", "XSPL-12 1SPL-12 foo/SPL-12 @SPL-12 #SPL-12 a.SPL-12", nil},
		{"suffix neighbours", "SPL-12a SPL-12_bar SPL-12.js SPL-12-foo SPL-12/x SPL-12@x", nil},
		{"trailing punctuation", "Done (SPL-12). Also SPL-12, SPL-12:", []int{12}},
		{"leading zero", "SPL-012 SPL-12abc SPL-0", nil},
		{"empty", "", nil},
		{"quotes", `"see \"SPL-12\"" and 'SPL-123'`, []int{12, 123}},
		{"newline", "SPL-12\n", []int{12}},
		{"crlf", "SPL-12\r\n", []int{12}},
		{"fence and url", "```\nSPL-12\n``` https://x/SPL-12 www.x.io/SPL-12", nil},
		{"unclosed fence", "ok\n```\nSPL-12", nil},
		{"markdown link", "[SPL-12](/issues?issue=SPL-12)", nil},
		{"inline key alone", "`SPL-12`", []int{12}},
		{"inline code", "`fix SPL-12 now` and `git commit -m \"SPL-13\"`", nil},
		{"any case", "spl-7 and Spl-8", []int{7, 8}},
		{"foreign prefix", "CSI-35 and SPLX-3", nil},
		{"ten digits", "SPL-1234567890", nil},
	}
	for _, c := range cases {
		if got := issueKeysIn(c.body, "SPL"); !reflect.DeepEqual(got, c.want) {
			t.Errorf("%s: issueKeysIn(%q) = %v, want %v", c.name, c.body, got, c.want)
		}
	}
	if got := issueKeysIn("SPL-12", "not a prefix"); got != nil {
		t.Errorf("a bad prefix reads %v", got)
	}
}

// issueTagFixture is a workspace with issues 1..3, another workspace with
// issue 1, and a message in the first.
type issueTagFixture struct {
	s    Store
	a, b string
	at   time.Time
	// disc is the discussion of a's issue n at disc[n-1].
	disc []string
}

func newIssueTagFixture(t *testing.T, s Store) issueTagFixture {
	t.Helper()
	f := issueTagFixture{s: s, a: newTenant(t, s), b: newTenant(t, s), at: time.Now().UTC().Truncate(time.Microsecond)}
	for _, tid := range []string{f.a, f.a, f.a, f.b} {
		task := uuid4()
		if _, err := s.(Issues).CreateIssue(context.Background(), Issue{TenantID: tid, Title: "i", TaskID: task, Discussions: []string{task}, CreatedBy: "HUM-1"}, f.at); err != nil {
			t.Fatal(err)
		}
		if tid == f.a {
			f.disc = append(f.disc, task)
		}
	}
	return f
}

// msgIn is a card of topic task in the workspace a, not stored.
func (f issueTagFixture) msgIn(task, body string) Message {
	m := msgFor(f.a, task, "box-b", f.at, f.at, `{"n":"`+uuid4()+`"}`)
	m.Channel, m.Body = "devel", body
	return m
}

func (f issueTagFixture) insert(t *testing.T, m Message) string {
	t.Helper()
	if ok, err := f.s.InsertMessage(context.Background(), m); err != nil || !ok {
		t.Fatalf("insert: %v %v", ok, err)
	}
	return m.MsgID
}

// post stores a card of a new topic in tid, sent by an agent, with body.
func (f issueTagFixture) post(t *testing.T, tid, body string) string {
	t.Helper()
	m := msgFor(tid, uuid4(), "box-b", f.at, f.at, `{"n":"`+uuid4()+`"}`)
	m.Channel, m.Body = "devel", body
	if _, err := f.s.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	return m.MsgID
}

func (f issueTagFixture) edit(t *testing.T, tid, msgID, body string) {
	t.Helper()
	e := Edit{Body: body, Msg: []byte(`{"v":1}`), Env: []byte(`{"e":"` + uuid4() + `"}`), EditedBy: "CLE-07", EditedAt: f.at.Add(time.Second)}
	if _, err := f.s.ApplyEdit(context.Background(), tid, msgID, e); err != nil {
		t.Fatal(err)
	}
}

func (f issueTagFixture) manual(t *testing.T, tid, msgID, raw, source string) {
	t.Helper()
	w := MessageTagWrite{Tenant: tid, MsgID: msgID, Raw: raw, Source: source, By: "HUM-1", At: f.at}
	if _, err := f.s.(MessageTagStore).AddMessageTag(context.Background(), w); err != nil {
		t.Fatal(err)
	}
}

func tagsAre(t *testing.T, what string, got []MessageTag, want ...MessageTag) {
	t.Helper()
	if want == nil {
		want = []MessageTag{}
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("%s: tags %v, want %v", what, got, want)
	}
}

func auto(slug string) MessageTag   { return MessageTag{Slug: slug, Source: TagSourceAutoIssue} }
func manual(slug string) MessageTag { return MessageTag{Slug: slug, Source: TagSourceManual} }

// TestMessageIssueTagWriteEdit: an agent's message is tagged with its live
// workspace keys only (no unknown number, no foreign prefix, none in another
// workspace that lacks the issue); an edit adds the new key, drops the one
// that left and keeps the manual tags, a manual tag of a key included.
// RED CONTROL: drop syncIssueTagsTx from applyEditTx and spl-1 stays after
// the edit; drop the issue check (liveIssueNumbersSQL) and spl-99 is tagged.
func TestMessageIssueTagWriteEdit(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newIssueTagFixture(t, s)
			msg := f.post(t, f.a, "SPL-1 and SPL-2, not SPL-99 nor CSI-1 nor `x SPL-3`")
			tagsAre(t, "write", msgTagsOf(t, s, f.a, msg), auto("spl-1"), auto("spl-2"))
			other := f.post(t, f.b, "SPL-2 is not an issue here")
			tagsAre(t, "other workspace", msgTagsOf(t, s, f.b, other))
			f.manual(t, f.a, msg, "keep-me", "")
			f.manual(t, f.a, msg, "SPL-3", "")
			f.edit(t, f.a, msg, "now SPL-2 and SPL-3 only")
			tagsAre(t, "edit", msgTagsOf(t, s, f.a, msg), manual("keep-me"), auto("spl-2"), manual("spl-3"))
			if topicTagExists(t, s, f.a, "spl-1") {
				t.Error("spl-1 is linked by nothing and must be pruned")
			}
			f.edit(t, f.a, msg, "no keys")
			tagsAre(t, "edit to none", msgTagsOf(t, s, f.a, msg), manual("keep-me"), manual("spl-3"))
		})
	}
}

// TestMessageIssueTagBackfillGoesOnEdit (SPL-8921): a back-filled tag goes
// when the edit takes its key out of the body.
// RED CONTROL: planIssueTags dropping only auto_issue keeps spl-1 here.
func TestMessageIssueTagBackfillGoesOnEdit(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newIssueTagFixture(t, s)
			msg := f.post(t, f.a, "an old message")
			f.manual(t, f.a, msg, "SPL-1", TagSourceAutoIssueBackfill)
			f.edit(t, f.a, msg, "SPL-1 still here")
			tagsAre(t, "key kept", msgTagsOf(t, s, f.a, msg), MessageTag{Slug: "spl-1", Source: TagSourceAutoIssueBackfill})
			f.edit(t, f.a, msg, "the key is gone")
			tagsAre(t, "key gone", msgTagsOf(t, s, f.a, msg))
		})
	}
}

// TestMessageIssueTagGoesWithDeletedIssue (SPL-8921): a soft-deleted issue's
// automatic tags go, back-filled ones too, its manual ones stay; a message
// written after the delete is not tagged with it. The cascade delete takes
// its subtree's tags.
// RED CONTROL: drop dropIssueTagsTx from DeleteIssue and spl-1 stays on msg.
func TestMessageIssueTagGoesWithDeletedIssue(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newIssueTagFixture(t, s)
			ctx := context.Background()
			msg := f.post(t, f.a, "SPL-1 and SPL-2")
			old := f.post(t, f.a, "old")
			f.manual(t, f.a, old, "SPL-1", TagSourceAutoIssueBackfill)
			hand := f.post(t, f.a, "by hand")
			f.manual(t, f.a, hand, "SPL-1", "")
			if _, err := s.(Issues).DeleteIssue(ctx, f.a, 1, "HUM-1", f.at); err != nil {
				t.Fatal(err)
			}
			tagsAre(t, "auto", msgTagsOf(t, s, f.a, msg), auto("spl-2"))
			tagsAre(t, "backfill", msgTagsOf(t, s, f.a, old))
			tagsAre(t, "manual", msgTagsOf(t, s, f.a, hand), manual("spl-1"))
			after := f.post(t, f.a, "SPL-1 again")
			tagsAre(t, "after the delete", msgTagsOf(t, s, f.a, after))
			if _, _, err := s.(Issues).DeleteIssueCascade(ctx, f.a, 2, "HUM-1", f.at); err != nil {
				t.Fatal(err)
			}
			tagsAre(t, "cascade", msgTagsOf(t, s, f.a, msg))
		})
	}
}

// TestMessageIssueTagInsertSent (SPL-8921): a member's send (InsertMessageSent)
// is tagged as a plain insert; its resend changes nothing.
// RED CONTROL: insertMessageRow without its syncIssueTagsTx tags nothing.
func TestMessageIssueTagInsertSent(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f, ctx := newIssueTagFixture(t, s), context.Background()
			m := f.msgIn(uuid4(), "SPL-2 then SPL-1")
			for i, want := range []bool{true, false} {
				if ok, err := s.(SentInserter).InsertMessageSent(ctx, m, f.at.Add(time.Hour)); err != nil || ok != want {
					t.Fatalf("send %d: %v %v, want %v", i, ok, err, want)
				}
				tagsAre(t, "sent", msgTagsOf(t, s, f.a, m.MsgID), auto("spl-1"), auto("spl-2"))
			}
		})
	}
}

// TestMessageIssueTagMirrored (SPL-8921, spec 212 4.3): InsertMirrored tags
// the DM and its channel copy, each on its own write; a resend changes
// nothing; an edit of the DM reconciles both; a body with no key tags none.
// RED CONTROL: Postgres.InsertMirrored without syncIssueTagsTx: both read [].
func TestMessageIssueTagMirrored(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newIssueTagFixture(t, s)
			dm, cp := f.mirror(t, "SPL-1 and SPL-99")
			again := cp // the hub mints the copy's id per send
			again.MsgID = uuid4()
			for i, c := range []Message{cp, again} {
				if ok, err := s.(DMMirror).InsertMirrored(context.Background(), dm, time.Time{}, c, time.Time{}); err != nil || ok != (i == 0) {
					t.Fatalf("send %d: %v %v", i, ok, err)
				}
				tagsAre(t, "dm", msgTagsOf(t, s, f.a, dm.MsgID), auto("spl-1"))
				tagsAre(t, "copy", msgTagsOf(t, s, f.a, cp.MsgID), auto("spl-1"))
			}
			f.edit(t, f.a, dm.MsgID, "SPL-2 now")
			tagsAre(t, "dm edit", msgTagsOf(t, s, f.a, dm.MsgID), auto("spl-2"))
			tagsAre(t, "copy edit", msgTagsOf(t, s, f.a, cp.MsgID), auto("spl-2"))
			if topicTagExists(t, s, f.a, "spl-1") {
				t.Error("spl-1 is linked by nothing and must be pruned")
			}
			dm, cp = f.mirror(t, "no key")
			if ok, err := s.(DMMirror).InsertMirrored(context.Background(), dm, time.Time{}, cp, time.Time{}); err != nil || !ok {
				t.Fatalf("no key: %v %v", ok, err)
			}
			tagsAre(t, "dm no key", msgTagsOf(t, s, f.a, dm.MsgID))
			tagsAre(t, "copy no key", msgTagsOf(t, s, f.a, cp.MsgID))
		})
	}
}

// mirror is a DM and its channel copy (a real envelope: an edit re-encodes it).
func (f issueTagFixture) mirror(t *testing.T, body string) (Message, Message) {
	t.Helper()
	dm, cp := f.msgIn(uuid4(), body), f.msgIn(uuid4(), body)
	dm.Channel, cp.MirrorOf = "", dm.MsgID
	inner, err := msg.Canonical(&msg.Message{V: 1, MsgID: cp.MsgID, TaskID: cp.TaskID, TS: f.at.Format(time.RFC3339),
		From: "GRK-03", To: "CLE-07", Kind: "note", Body: body})
	if err != nil {
		t.Fatal(err)
	}
	if cp.Env, err = (&wire.Envelope{FromBox: "box-a", ToBox: "box-b", Channel: cp.Channel, Msg: inner}).Marshal(); err != nil {
		t.Fatal(err)
	}
	return dm, cp
}

// TestMessageIssueTagMerge (SPL-8921): a merge is an edit of the kept
// message; the dropped one's links go and its tag is pruned.
// RED CONTROL: drop syncIssueTagsTx from applyEditTx: keep reads [].
func TestMessageIssueTagMerge(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f, task := newIssueTagFixture(t, s), uuid4()
			keep, drop := f.insert(t, f.msgIn(task, "no key")), f.insert(t, f.msgIn(task, "SPL-1 and SPL-2"))
			e := Edit{Body: "merged, SPL-2", Msg: []byte(`{"v":1}`), Env: []byte(`{"e":1}`), EditedBy: "HUM-1", EditedAt: f.at}
			if _, err := s.MergeMessages(context.Background(), f.a, keep, drop, e); err != nil {
				t.Fatal(err)
			}
			tagsAre(t, "keep", msgTagsOf(t, s, f.a, keep), auto("spl-2"))
			tagsAre(t, "drop", msgTagsOf(t, s, f.a, drop))
			if topicTagExists(t, s, f.a, "spl-1") || !topicTagExists(t, s, f.a, "spl-2") {
				t.Error("want spl-1 pruned and spl-2 kept")
			}
		})
	}
}

// TestMessageIssueTagCap (SPL-8921): with 9 manual tags only the body's first
// key fits under the cap of 10; an edit that drops it frees its place.
// RED CONTROL: planIssueTags without n < TopicTagsMax: the edit fails with
// ErrTooManyTopicTags on Postgres, Memory holds 11.
func TestMessageIssueTagCap(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newIssueTagFixture(t, s)
			msg := f.post(t, f.a, "none yet")
			var hand []MessageTag
			for i := range TopicTagsMax - 1 {
				slug := "m-" + string(rune('a'+i))
				f.manual(t, f.a, msg, slug, "")
				hand = append(hand, manual(slug))
			}
			f.edit(t, f.a, msg, "SPL-3 before SPL-1")
			tagsAre(t, "one place", msgTagsOf(t, s, f.a, msg), append(hand[:len(hand):len(hand)], auto("spl-3"))...)
			f.edit(t, f.a, msg, "SPL-1 and SPL-2")
			tagsAre(t, "freed", msgTagsOf(t, s, f.a, msg), append(hand[:len(hand):len(hand)], auto("spl-1"))...)
		})
	}
}

// TestMessageIssueTagGoesWithDiscussion (SPL-8921): a topic delete
// soft-deletes its open issue, whose automatic tags go from every other
// topic's messages. A tag stays while any link holds it (spl-1 by hand,
// spl-3 on a second message) and is pruned with its last link.
// RED CONTROL: drop dropIssueTagsTx from followDeleteTx and spl-1 stays.
func TestMessageIssueTagGoesWithDiscussion(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f, ctx := newIssueTagFixture(t, s), context.Background()
			card := []string{f.insert(t, f.msgIn(f.disc[0], "one")), f.insert(t, f.msgIn(f.disc[1], "two"))}
			msg := f.post(t, f.a, "SPL-1, SPL-2 and SPL-3")
			hand, second := f.post(t, f.a, "by hand"), f.post(t, f.a, "SPL-3 too")
			f.manual(t, f.a, hand, "SPL-1", "")
			for i, want := range [][]MessageTag{{auto("spl-2"), auto("spl-3")}, {auto("spl-3")}} {
				set, err := s.DeleteTopic(ctx, f.a, card[i], f.disc[i], "HUM-1", f.at)
				if err != nil || len(set.Followed) != 1 || set.Followed[0].Number != i+1 {
					t.Fatalf("delete %d: followed %+v, %v", i+1, set.Followed, err)
				}
				tagsAre(t, "msg", msgTagsOf(t, s, f.a, msg), want...)
			}
			tagsAre(t, "hand", msgTagsOf(t, s, f.a, hand), manual("spl-1"))
			if !topicTagExists(t, s, f.a, "spl-1") || topicTagExists(t, s, f.a, "spl-2") {
				t.Error("want spl-1 kept by its manual link and spl-2 pruned")
			}
			f.edit(t, f.a, msg, "none")
			if !topicTagExists(t, s, f.a, "spl-3") {
				t.Error("spl-3 is still on the second message")
			}
			f.edit(t, f.a, second, "none")
			if topicTagExists(t, s, f.a, "spl-3") {
				t.Error("spl-3 lost its last link and must be pruned")
			}
		})
	}
}

// TestMessageIssueTagGoesWithChannel (SPL-8921, review round 2, gap 1): a
// channel's delete soft-deletes the open issues of its discussions, whose
// automatic tags go from the messages of other channels; manual ones stay.
// RED CONTROL: drop dropIssueTagsTx (Memory: dropIssueTagsLocked) from the
// follow and spl-1 stays on the message outside.
func TestMessageIssueTagGoesWithChannel(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newIssueTagFixture(t, s)
			_, del := f.discussion(t, true)
			outside, hand := f.post(t, f.a, "SPL-1 and SPL-2"), f.post(t, f.a, "by hand")
			f.manual(t, f.a, hand, "SPL-1", "")
			if err := del(); err != nil {
				t.Fatal(err)
			}
			tagsAre(t, "outside", msgTagsOf(t, s, f.a, outside), auto("spl-2"))
			tagsAre(t, "by hand", msgTagsOf(t, s, f.a, hand), manual("spl-1"))
		})
	}
}
