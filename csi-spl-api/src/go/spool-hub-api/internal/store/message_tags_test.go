// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"errors"
	"fmt"
	"reflect"
	"sync"
	"testing"
	"time"
)

// Spec 212 row M1 (rdb 0423, SPL-9334): tags on a single message. Memory
// always; Postgres with a DSN (hub-pg.tst.sh, PRE_PUSH_TIER=full).
//
//	go test ./internal/store -run 'MessageTag|OldTopicStampUpsert' -v

// putMsgCard stores a channel card of task with msgID ("" mints one).
func putMsgCard(t *testing.T, s Store, tid, task, msgID string, at time.Time) string {
	t.Helper()
	m := msgFor(tid, task, "box-b", at, at, `{"n":"`+uuid4()+`"}`)
	m.Channel = "devel"
	if msgID != "" {
		m.MsgID = msgID
	}
	if _, err := s.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	return m.MsgID
}

// msgTagsOf is the message's tags as MessageTags reads them.
func msgTagsOf(t *testing.T, s Store, tid, msgID string) []MessageTag {
	t.Helper()
	got, err := s.(MessageTagStore).MessageTags(context.Background(), tid, []string{msgID})
	if err != nil {
		t.Fatal(err)
	}
	if got[msgID] == nil {
		return []MessageTag{}
	}
	return got[msgID]
}

// TestMessageTagAddRemove: a message takes a tag under the topic rule; a
// second add changes nothing; a hand remove refuses an automatic tag and
// takes a manual one, pruning its tag; another workspace neither reads nor
// writes it, and a missing message is ErrNotFound.
// RED CONTROL: messageTagLinkTx writing kind 'topic' reads back nothing on
// Postgres; RemoveMessageTag without its source check removes "spl-12".
func TestMessageTagAddRemove(t *testing.T) {
	at := time.Now().UTC().Truncate(time.Microsecond)
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx, ms := context.Background(), s.(MessageTagStore)
			a, b := newTenant(t, s), newTenant(t, s)
			msg := putMsgCard(t, s, a, uuid4(), "", at)
			w := MessageTagWrite{Tenant: a, MsgID: msg, Raw: " #Q4 Plan ", By: "HUM-1", At: at}
			ch, err := ms.AddMessageTag(ctx, w)
			want := []MessageTag{{Slug: "q4-plan", Source: TagSourceManual}}
			if err != nil || !ch.Changed || ch.Slug != "q4-plan" || !reflect.DeepEqual(ch.Tags, want) {
				t.Fatalf("add: %+v %v", ch, err)
			}
			if ch, err = ms.AddMessageTag(ctx, w); err != nil || ch.Changed {
				t.Fatalf("add again changes nothing: %+v %v", ch, err)
			}
			auto := MessageTagWrite{Tenant: a, MsgID: msg, Raw: "SPL-12", Source: TagSourceAutoIssue, By: "hub", At: at}
			if _, err = ms.AddMessageTag(ctx, auto); err != nil {
				t.Fatal(err)
			}
			if _, err = ms.RemoveMessageTag(ctx, auto); !errors.Is(err, ErrAutoMessageTag) {
				t.Fatalf("hand remove of an automatic tag: %v, want ErrAutoMessageTag", err)
			}
			if ch, err = ms.RemoveMessageTag(ctx, w); err != nil || !ch.Changed {
				t.Fatalf("remove: %+v %v", ch, err)
			}
			if got := msgTagsOf(t, s, a, msg); !reflect.DeepEqual(got, []MessageTag{{Slug: "spl-12", Source: TagSourceAutoIssue}}) {
				t.Errorf("after the remove: %v", got)
			}
			if topicTagExists(t, s, a, "q4-plan") || !topicTagExists(t, s, a, "spl-12") {
				t.Error("prune: q4-plan must go, spl-12 stay")
			}
			checkMessageTagRefusals(t, ms, a, b, msg, at)
			if got := msgTagsOf(t, s, b, msg); len(got) != 0 {
				t.Errorf("another workspace reads %v", got)
			}
		})
	}
}

// checkMessageTagRefusals: the refusals before any write.
func checkMessageTagRefusals(t *testing.T, ms MessageTagStore, a, b, msg string, at time.Time) {
	t.Helper()
	ctx := context.Background()
	for _, x := range []struct {
		w    MessageTagWrite
		want error
	}{
		{MessageTagWrite{Tenant: b, MsgID: msg, Raw: "x", By: "HUM-1", At: at}, ErrNotFound},
		{MessageTagWrite{Tenant: a, MsgID: uuid4(), Raw: "x", By: "HUM-1", At: at}, ErrNotFound},
		{MessageTagWrite{Tenant: a, MsgID: "not-a-uuid", Raw: "x", By: "HUM-1", At: at}, ErrBadTopicTask},
		{MessageTagWrite{Tenant: a, MsgID: msg, Raw: "a b/c", By: "HUM-1", At: at}, ErrBadTopicTag},
		{MessageTagWrite{Tenant: a, MsgID: msg, Raw: "x", Source: "robot", By: "HUM-1", At: at}, ErrBadTagSource},
	} {
		if _, err := ms.AddMessageTag(ctx, x.w); !errors.Is(err, x.want) {
			t.Errorf("add %+v: %v, want %v", x.w, err, x.want)
		}
	}
}

// TestMessageTagCap: the 11th tag of a message is refused; a topic tag on
// the same card does not count against it.
func TestMessageTagCap(t *testing.T) {
	at := time.Now().UTC().Truncate(time.Microsecond)
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx, ms, tid := context.Background(), s.(MessageTagStore), newTenant(t, s)
			task := uuid4()
			msg := putMsgCard(t, s, tid, task, task, at)
			if _, err := s.(TopicTagStore).AddTopicTag(ctx, tid, task, "topic-only", "HUM-1", at); err != nil {
				t.Fatal(err)
			}
			for i := range TopicTagsMax {
				if _, err := ms.AddMessageTag(ctx, MessageTagWrite{Tenant: tid, MsgID: msg, Raw: "t" + string(rune('a'+i)), By: "HUM-1", At: at}); err != nil {
					t.Fatalf("tag %d: %v", i, err)
				}
			}
			_, err := ms.AddMessageTag(ctx, MessageTagWrite{Tenant: tid, MsgID: msg, Raw: "eleven", By: "HUM-1", At: at})
			if !errors.Is(err, ErrTooManyTopicTags) {
				t.Fatalf("11th: %v, want ErrTooManyTopicTags", err)
			}
		})
	}
}

// TestMessageTagCapConcurrent: 20 parallel adds of distinct tags on one
// message end with exactly 10 links, 10 refusals and no stray workspace tag
// (the message_tag_stamps row lock, messageTagLock; spec 212 scope 4).
// RED CONTROL: AddMessageTag without its messageTagLock upsert lets the
// parallel counts all read under 10, so more than 10 links land.
func TestMessageTagCapConcurrent(t *testing.T) {
	pg := rlsStore(t)
	ctx, at := context.Background(), time.Now().UTC().Truncate(time.Microsecond)
	tid := newTenant(t, pg)
	msg := putMsgCard(t, pg, tid, uuid4(), "", at)
	var wg sync.WaitGroup
	var mu sync.Mutex
	errs := map[string]int{}
	for i := range 20 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, err := pg.AddMessageTag(ctx, MessageTagWrite{Tenant: tid, MsgID: msg, Raw: fmt.Sprintf("m-%02d", i), By: "HUM-1", At: at})
			mu.Lock()
			defer mu.Unlock()
			errs[fmt.Sprint(err)]++
		}()
	}
	wg.Wait()
	if errs["<nil>"] != TopicTagsMax || errs[ErrTooManyTopicTags.Error()] != 20-TopicTagsMax {
		t.Errorf("outcomes %v, want %d ok and %d refused", errs, TopicTagsMax, 20-TopicTagsMax)
	}
	if n := mvCount(t, pg, `SELECT count(*) FROM topic_tag_links WHERE tenant_id = $1 AND task_id = $2 AND kind = 'message'`, tid, msg); n != TopicTagsMax {
		t.Errorf("%d message links, want %d", n, TopicTagsMax)
	}
	if n := mvCount(t, pg, `SELECT count(*) FROM topic_tags WHERE tenant_id = $1`, tid); n != TopicTagsMax {
		t.Errorf("%d workspace tags, want %d (a refused add left one)", n, TopicTagsMax)
	}
}

// TestMessageTagBesideTopicTag: a card whose msg_id is its task_id holds
// spl-7 as a topic tag and as a message tag, in either order; each read sees
// its own kind, removing one leaves the other and the tag, and the two lock
// rows are apart (topic_tag_stamps, message_tag_stamps).
// RED CONTROL: rdb 0423 without the kind in topic_tag_links' primary key:
// the second add of each order fails 23505 on Postgres.
func TestMessageTagBesideTopicTag(t *testing.T) {
	at := time.Now().UTC().Truncate(time.Microsecond)
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			for _, topicFirst := range []bool{true, false} {
				ctx, ms, ts, tid := context.Background(), s.(MessageTagStore), s.(TopicTagStore), newTenant(t, s)
				task := uuid4()
				putMsgCard(t, s, tid, task, task, at)
				w := MessageTagWrite{Tenant: tid, MsgID: task, Raw: "SPL-7", By: "HUM-1", At: at}
				addTopic := func() {
					if _, err := ts.AddTopicTag(ctx, tid, task, "spl-7", "HUM-1", at); err != nil {
						t.Fatalf("topic first %v: topic add: %v", topicFirst, err)
					}
				}
				if topicFirst {
					addTopic()
				}
				if _, err := ms.AddMessageTag(ctx, w); err != nil {
					t.Fatalf("topic first %v: message add: %v", topicFirst, err)
				}
				if !topicFirst {
					addTopic()
				}
				checkBothKinds(t, s, tid, task)
				if _, err := ms.RemoveMessageTag(ctx, w); err != nil {
					t.Fatal(err)
				}
				if got := topicTagSlugsOf(t, s, tid, task); !reflect.DeepEqual(got, []string{"spl-7"}) || !topicTagExists(t, s, tid, "spl-7") {
					t.Errorf("topic first %v: the message remove took the topic tag: %v", topicFirst, got)
				}
			}
		})
	}
}

// checkBothKinds: the card reads spl-7 once per kind, with one lock row each.
func checkBothKinds(t *testing.T, s Store, tid, task string) {
	t.Helper()
	if got := topicTagSlugsOf(t, s, tid, task); !reflect.DeepEqual(got, []string{"spl-7"}) {
		t.Errorf("topic read: %v", got)
	}
	if got := msgTagsOf(t, s, tid, task); !reflect.DeepEqual(got, []MessageTag{{Slug: "spl-7", Source: TagSourceManual}}) {
		t.Errorf("message read: %v", got)
	}
	pg, ok := s.(*Postgres)
	if !ok {
		return
	}
	if n := mvCount(t, pg, `SELECT count(*) FROM topic_tag_stamps WHERE tenant_id = $1 AND task_id = $2`, tid, task); n != 1 {
		t.Errorf("topic lock rows: %d, want 1", n)
	}
	if n := mvCount(t, pg, `SELECT count(*) FROM message_tag_stamps WHERE tenant_id = $1 AND msg_id = $2`, tid, task); n != 1 {
		t.Errorf("message lock rows: %d, want 1", n)
	}
}

// TestMessageTagDeleteMessage: DeleteMessage and DeleteTopic take the
// messages' links and lock rows and prune the tags nothing links; a tag
// another message carries stays.
// RED CONTROL: rdb 0423 without message_tags_drop (Postgres), or Memory's
// deleteMessageLocked without dropMessageTagsLocked: "gone" is still a tag.
func TestMessageTagDeleteMessage(t *testing.T) {
	at := time.Now().UTC().Truncate(time.Microsecond)
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx, ms, tid := context.Background(), s.(MessageTagStore), newTenant(t, s)
			task, other := uuid4(), uuid4()
			card := putMsgCard(t, s, tid, task, task, at)
			reply := putMsgCard(t, s, tid, task, "", at.Add(time.Second))
			solo := putMsgCard(t, s, tid, other, "", at)
			for _, x := range []struct{ msg, slug string }{{solo, "gone"}, {solo, "shared"}, {reply, "reply-only"}, {card, "shared"}} {
				if _, err := ms.AddMessageTag(ctx, MessageTagWrite{Tenant: tid, MsgID: x.msg, Raw: x.slug, By: "HUM-1", At: at}); err != nil {
					t.Fatal(err)
				}
			}
			if err := s.DeleteMessage(ctx, tid, solo); err != nil {
				t.Fatal(err)
			}
			if topicTagExists(t, s, tid, "gone") || !topicTagExists(t, s, tid, "shared") {
				t.Error("DeleteMessage prune: gone must go, shared (the card) stay")
			}
			if _, err := s.DeleteTopic(ctx, tid, card, task, "HUM-1", at); err != nil {
				t.Fatal(err)
			}
			for _, slug := range []string{"shared", "reply-only"} {
				if topicTagExists(t, s, tid, slug) {
					t.Errorf("DeleteTopic left the tag %q", slug)
				}
			}
			if pg, ok := s.(*Postgres); ok {
				if n := mvCount(t, pg, `SELECT count(*) FROM topic_tag_links WHERE tenant_id = $1 AND kind = 'message'`, tid); n != 0 {
					t.Errorf("message links left: %d", n)
				}
				if n := mvCount(t, pg, `SELECT count(*) FROM message_tag_stamps WHERE tenant_id = $1`, tid); n != 0 {
					t.Errorf("message lock rows left: %d", n)
				}
			}
		})
	}
}

// TestMessageTagChannelMove: a moved reply's tags arrive in <DST> by slug,
// each keeping its source, under the reply's msg_id; <SRC> keeps none and
// prunes the tag; the lock row moves with the message.
// RED CONTROL: topic_tag_links' Refs without @msgs is refused by the
// catalogue proof; mvCopyTopicTags passing only the tasks leaves the
// reply with no tag in <DST>; remapTopicTagsTx without source makes the
// automatic tag manual.
func TestMessageTagChannelMove(t *testing.T) {
	f := seedMove(t)
	ctx, at := context.Background(), time.Now().UTC()
	for _, w := range []MessageTagWrite{
		{Tenant: f.src, MsgID: f.reply, Raw: "SPL-3", Source: TagSourceAutoIssue, By: f.both, At: at},
		{Tenant: f.src, MsgID: f.reply, Raw: "moved-only", By: f.both, At: at},
	} {
		if _, err := f.pg.AddMessageTag(ctx, w); err != nil {
			t.Fatal(err)
		}
	}
	res := f.apply(t, f.req())
	want := []MessageTag{{Slug: "moved-only", Source: TagSourceManual}, {Slug: "spl-3", Source: TagSourceAutoIssue}}
	if got := msgTagsOf(t, f.pg, f.dst, f.reply); !reflect.DeepEqual(got, want) {
		t.Errorf("the reply in <DST>: %v, want %v", got, want)
	}
	if got := msgTagsOf(t, f.pg, f.src, f.reply); len(got) != 0 {
		t.Errorf("<SRC> kept the reply's tags %v", got)
	}
	if topicTagExists(t, f.pg, f.src, "moved-only") {
		t.Error("<SRC> prune: moved-only must go")
	}
	if n := mvCount(t, f.pg, `SELECT count(*) FROM message_tag_stamps WHERE msg_id = $1 AND tenant_id = ANY($2)`,
		f.reply, []string{f.dst}); n != 1 {
		t.Errorf("the reply's lock row in <DST>: %d, want 1", n)
	}
	if res.Copied["topic_tag_links"] < 2 || res.Deleted["topic_tag_links"] < 2 {
		t.Errorf("result counts: copied %d, deleted %d; want >= 2 each", res.Copied["topic_tag_links"], res.Deleted["topic_tag_links"])
	}
}

// TestMessageTagChannelCopy: a copied reply's tags arrive in <DST> under
// the copy's new msg_id, by slug, kind 'message', each keeping its source,
// with the message's lock row; <SRC> keeps its own links, tags and lock row
// (spec 212 scope 6, copy mode).
// RED CONTROL: remapTopicTagsTx skipping kind 'message' links leaves the
// copy with no tag; writing 'manual' for l.source makes spl-3 manual; the
// copy's stamp list without message_tag_stamps leaves <DST> no lock row.
func TestMessageTagChannelCopy(t *testing.T) {
	f := seedCopy(t)
	ctx, at := context.Background(), time.Now().UTC()
	for _, w := range []MessageTagWrite{
		{Tenant: f.src, MsgID: f.reply, Raw: "SPL-3", Source: TagSourceAutoIssue, By: f.both, At: at},
		{Tenant: f.src, MsgID: f.reply, Raw: "copied-only", By: f.both, At: at},
	} {
		if _, err := f.pg.AddMessageTag(ctx, w); err != nil {
			t.Fatal(err)
		}
	}
	res := f.apply(t, f.req())
	newID := res.IDs[f.reply]
	if newID == "" || newID == f.reply {
		t.Fatalf("the reply's copy id %q (old %s)", newID, f.reply)
	}
	want := []MessageTag{{Slug: "copied-only", Source: TagSourceManual}, {Slug: "spl-3", Source: TagSourceAutoIssue}}
	if got := msgTagsOf(t, f.pg, f.dst, newID); !reflect.DeepEqual(got, want) {
		t.Errorf("the copied reply in <DST>: %v, want %v", got, want)
	}
	if got := msgTagsOf(t, f.pg, f.src, f.reply); !reflect.DeepEqual(got, want) {
		t.Errorf("<SRC> lost the reply's tags: %v", got)
	}
	if !topicTagExists(t, f.pg, f.src, "copied-only") || !topicTagExists(t, f.pg, f.dst, "copied-only") {
		t.Error("copied-only must be a tag of both workspaces")
	}
	for _, x := range []struct{ tenant, msg string }{{f.dst, newID}, {f.src, f.reply}} {
		if n := mvCount(t, f.pg, `SELECT count(*) FROM message_tag_stamps WHERE tenant_id = $1 AND msg_id = $2`, x.tenant, x.msg); n != 1 {
			t.Errorf("lock rows of %s in %s: %d, want 1", x.msg, x.tenant, n)
		}
	}
	if n := mvCount(t, f.pg, `SELECT count(*) FROM topic_tag_links WHERE tenant_id = $1 AND task_id = $2 AND kind = 'message'`, f.dst, newID); n != 2 {
		t.Errorf("message links of the copy: %d, want 2", n)
	}
	if res.Copied["topic_tag_links"] < 2 {
		t.Errorf("result counts: copied %d topic_tag_links, want >= 2", res.Copied["topic_tag_links"])
	}
}

// TestOldTopicStampUpsertAfter0423: the topic lock upsert of the hub that
// runs while wf 20 applies rdb 0423, word for word, still finds its arbiter
// (dispatch holder, msg 02eeae16): rdb 0423 leaves topic_tag_stamps' key.
// RED CONTROL: rdb 0423 widening topic_tag_stamps' primary key to (tenant_id,
// task_id, kind) fails it 42P10 (no unique constraint matching ON CONFLICT).
func TestOldTopicStampUpsertAfter0423(t *testing.T) {
	pg := rlsStore(t)
	tid := newTenant(t, pg)
	const before0423 = `INSERT INTO topic_tag_stamps (tenant_id, task_id, updated_at) VALUES ($1, $2::uuid, $3)
	ON CONFLICT (tenant_id, task_id) DO UPDATE SET updated_at = EXCLUDED.updated_at`
	task := uuid4()
	for range 2 { // the insert, then the conflict
		mvExec(t, pg, before0423, tid, task, time.Now().UTC())
	}
	if n := mvCount(t, pg, `SELECT count(*) FROM topic_tag_stamps WHERE tenant_id = $1 AND task_id = $2`, tid, task); n != 1 {
		t.Errorf("stamp rows: %d, want 1", n)
	}
}
