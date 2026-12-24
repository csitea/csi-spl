// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"errors"
	"fmt"
	"os"
	"strconv"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// Spec 212 row M2b (SPL-9439), Postgres only: the one pass over the messages
// older than row M2, and its undo.
//
//	bash csi-spl-api/src/bash/hub-live-stack.sh go test ./internal/store -run IssueTagBackfill -v

func backfilled(slug string) MessageTag {
	return MessageTag{Slug: slug, Source: TagSourceAutoIssueBackfill}
}

const backfillLobby = "00000000-0000-4000-8000-000000000001"

// forget takes the workspace's message tags away: its messages are then as
// they were before row M2.
func (f issueTagFixture) forget(t *testing.T) {
	t.Helper()
	ctx := context.Background()
	err := f.s.(*Postgres).inTenant(ctx, f.a, func(tx pgx.Tx) error {
		for _, sql := range []string{`DELETE FROM topic_tag_links WHERE tenant_id = $1`, `DELETE FROM topic_tags WHERE tenant_id = $1`,
			`DELETE FROM message_tag_stamps WHERE tenant_id = $1`} {
			if _, err := tx.Exec(ctx, sql, f.a); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
}

// old stores a message of topic task, sent n minutes after the fixture's time.
func (f issueTagFixture) old(t *testing.T, task string, n int, body string) string {
	t.Helper()
	m := f.msgIn(task, body)
	m.TS = f.at.Add(time.Duration(n) * time.Minute)
	return f.insert(t, m)
}

// pass is a run of the pass, batch messages at a time.
func (f issueTagFixture) pass(batch int, write bool) IssueTagBackfill {
	return IssueTagBackfill{Tenant: f.a, Lobby: backfillLobby, Batch: batch, Write: write, At: f.at.Add(time.Hour)}
}

func (f issueTagFixture) backfill(t *testing.T, q IssueTagBackfill) IssueTagBackfillResult {
	t.Helper()
	res, err := f.s.(*Postgres).BackfillIssueTags(context.Background(), q)
	if err != nil {
		t.Fatal(err)
	}
	return res
}

func (f issueTagFixture) counts(t *testing.T, what string, got IssueTagBackfillResult, batches, read, messages, tags int) {
	t.Helper()
	if got.Batches != batches || got.Read != read || got.Messages != messages || got.Tags != tags {
		t.Errorf("%s: %+v, want %d batches, %d read, %d messages, %d tags", what, got, batches, read, messages, tags)
	}
}

// count reads one number in the workspace's scope.
func (f issueTagFixture) count(t *testing.T, sql string) int {
	t.Helper()
	var n int
	if err := f.s.(*Postgres).queryRowTenant(context.Background(), f.a, sql, []any{f.a}, &n); err != nil {
		t.Fatal(err)
	}
	return n
}

const (
	countLinks  = `SELECT count(*) FROM topic_tag_links WHERE tenant_id = $1 AND kind = 'message'`
	countStamps = `SELECT count(*) FROM message_tag_stamps WHERE tenant_id = $1`
	newestStamp = `SELECT coalesce(extract(epoch FROM max(updated_at)), 0)::int FROM message_tag_stamps WHERE tenant_id = $1`
)

// TestIssueTagBackfill: an old message gets the tags of the live issues it
// names, under the cap and beside its manual ones; an archived message, a
// message of an archived topic and one of an archived lobby card's thread get
// none; a dry run counts the same and writes nothing; a second run writes
// nothing at all.
// RED CONTROL: issueTagPageSQL without archivedHideSQL: the reply of the
// archived topic reads [{spl-1 auto_issue_backfill}].
func TestIssueTagBackfill(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	f := newIssueTagFixture(t, pg)
	old := f.old(t, uuid4(), 1, "SPL-2, SPL-1, SPL-99, CSI-1 and `x SPL-3`")
	hand := f.old(t, uuid4(), 2, "SPL-1 and SPL-3")
	full := f.old(t, uuid4(), 3, "SPL-3 before SPL-1")
	none := f.old(t, uuid4(), 4, "no key")
	gone, lobbyCard := uuid4(), ""
	goneCard := f.old(t, gone, 5, "SPL-1 card")
	goneReply := f.old(t, gone, 6, "SPL-1 reply")
	lobbyCard = f.old(t, backfillLobby, 7, "SPL-1 lobby card")
	lobbyReply := f.old(t, lobbyCard, 8, "SPL-1 in its thread")
	lobbyLive := f.old(t, backfillLobby, 9, "SPL-1 beside it")
	foreign := f.post(t, f.b, "SPL-1 in the other workspace")
	for _, id := range []string{goneCard, lobbyCard} {
		if _, err := pg.SetArchived(ctx, f.a, id, "HUM-1", f.at, true); err != nil {
			t.Fatal(err)
		}
	}
	f.forget(t)
	f.manual(t, f.a, hand, "SPL-1", "")
	for i := range TopicTagsMax - 1 {
		f.manual(t, f.a, full, "m-"+strconv.Itoa(i), "")
	}
	before := f.count(t, countLinks)

	f.counts(t, "dry run", f.backfill(t, f.pass(IssueTagBatch, false)), 1, 5, 4, 5)
	if n := f.count(t, countLinks); n != before {
		t.Errorf("the dry run wrote %d links", n-before)
	}
	res := f.backfill(t, f.pass(IssueTagBatch, true))
	f.counts(t, "run", res, 1, 5, 4, 5)
	tagsAre(t, "old", msgTagsOf(t, pg, f.a, old), backfilled("spl-1"), backfilled("spl-2"))
	tagsAre(t, "manual stays", msgTagsOf(t, pg, f.a, hand), manual("spl-1"), backfilled("spl-3"))
	if got := msgTagsOf(t, pg, f.a, full); len(got) != TopicTagsMax || got[TopicTagsMax-1] != backfilled("spl-3") {
		t.Errorf("cap: %v", got)
	}
	tagsAre(t, "no key", msgTagsOf(t, pg, f.a, none))
	tagsAre(t, "archived card", msgTagsOf(t, pg, f.a, goneCard))
	tagsAre(t, "archived topic's reply", msgTagsOf(t, pg, f.a, goneReply))
	tagsAre(t, "archived lobby card", msgTagsOf(t, pg, f.a, lobbyCard))
	tagsAre(t, "its thread", msgTagsOf(t, pg, f.a, lobbyReply))
	tagsAre(t, "another lobby card", msgTagsOf(t, pg, f.a, lobbyLive), backfilled("spl-1"))
	tagsAre(t, "other workspace", msgTagsOf(t, pg, f.b, foreign), auto("spl-1"))

	links, stamp := f.count(t, countLinks), f.count(t, newestStamp)
	q := f.pass(IssueTagBatch, true)
	q.At = q.At.Add(time.Hour)
	f.counts(t, "second run", f.backfill(t, q), 1, 5, 0, 0)
	if n, s := f.count(t, countLinks), f.count(t, newestStamp); n != links || s != stamp {
		t.Errorf("the second run wrote: %d links, stamp %d, want %d, %d", n, s, links, stamp)
	}
}

// TestIssueTagBackfillResume: 7 messages, 2 of them with the same time, 2 at
// a time: a run stopped after its second batch keeps those two, the cursor
// it told continues it, and every link is there once.
// RED CONTROL: "break" after the first batch of the loop: "whole run: 1
// batches"; the cursor compared on ts alone skips the twin of message 4.
func TestIssueTagBackfillResume(t *testing.T) {
	pg := rlsStore(t)
	f := newIssueTagFixture(t, pg)
	var ids []string
	for _, n := range []int{1, 2, 3, 4, 4, 6, 7} {
		ids = append(ids, f.old(t, uuid4(), n, fmt.Sprintf("SPL-%d", n%3+1)))
	}
	f.forget(t)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	q := f.pass(2, true)
	q.Progress = func(r IssueTagBackfillResult) {
		if r.Batches == 2 {
			cancel()
		}
	}
	res, err := pg.BackfillIssueTags(ctx, q)
	if !errors.Is(err, context.Canceled) {
		t.Fatalf("stopped run: %v, want canceled", err)
	}
	f.counts(t, "stopped run", res, 2, 4, 4, 4)
	if n := f.count(t, countLinks); n != 4 {
		t.Errorf("%d links after the stop, want 4", n)
	}
	q = f.pass(2, true)
	q.AfterTS, q.AfterID = res.AfterTS, res.AfterID
	f.counts(t, "resumed run", f.backfill(t, q), 2, 3, 3, 3)
	for i, id := range ids {
		if got := msgTagsOf(t, pg, f.a, id); len(got) != 1 || got[0].Source != TagSourceAutoIssueBackfill {
			t.Errorf("message %d: %v", i, got)
		}
	}
	f.counts(t, "whole run", f.backfill(t, f.pass(2, true)), 4, 7, 0, 0)
	for _, n := range []int{0, IssueTagBatch + 1} {
		if _, err := pg.BackfillIssueTags(context.Background(), f.pass(n, true)); !errors.Is(err, ErrBadIssueTagBatch) {
			t.Errorf("batch %d: %v", n, err)
		}
	}
}

// TestIssueTagBackfillUndo: the undo takes back the back-filled links only,
// more than one batch of them, then the tags and lock rows nothing uses.
// RED CONTROL: undoIssueTagsTx and its pick without source =
// 'auto_issue_backfill': the manual spl-1 and the live spl-2 go.
func TestIssueTagBackfillUndo(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	f := newIssueTagFixture(t, pg)
	hand := f.old(t, uuid4(), 1, "SPL-1 and SPL-3")
	var only []string
	for n := range 3 {
		only = append(only, f.old(t, uuid4(), n+2, "SPL-3"))
	}
	f.forget(t)
	f.manual(t, f.a, hand, "SPL-1", "")
	live := f.post(t, f.a, "SPL-2, sent after row M2")
	f.counts(t, "run", f.backfill(t, f.pass(2, true)), 3, 5, 4, 4)

	if res, err := pg.UndoIssueTagBackfill(ctx, f.a, 3, false, f.at, nil); err != nil || res.Links != 4 || f.count(t, countLinks) != 6 {
		t.Errorf("dry undo: %+v %v, %d links left", res, err, f.count(t, countLinks))
	}
	told := 0
	res, err := pg.UndoIssueTagBackfill(ctx, f.a, 3, true, f.at, func(IssueTagUndoResult) { told++ })
	if err != nil || res != (IssueTagUndoResult{Batches: 2, Links: 4}) || told != 2 {
		t.Errorf("undo: %+v %v, told %d", res, err, told)
	}
	tagsAre(t, "manual", msgTagsOf(t, pg, f.a, hand), manual("spl-1"))
	tagsAre(t, "live", msgTagsOf(t, pg, f.a, live), auto("spl-2"))
	for _, id := range only {
		tagsAre(t, "back-filled", msgTagsOf(t, pg, f.a, id))
	}
	if topicTagExists(t, pg, f.a, "spl-3") {
		t.Error("spl-3 is linked by nothing and must be pruned")
	}
	if n := f.count(t, countStamps); n != 2 {
		t.Errorf("%d lock rows, want the 2 of the tagged messages", n)
	}
	if res, err := pg.UndoIssueTagBackfill(ctx, f.a, 3, true, f.at, nil); err != nil || res != (IssueTagUndoResult{}) {
		t.Errorf("second undo: %+v %v", res, err)
	}
}

// TestIssueTagBackfillRaceEdit: an edit that takes the key out and is not
// committed yet when the pass reaches its message: the pass waits and tags by
// the new body. The other way round: an edit that comes while the pass holds
// the message waits, then drops the link.
// RED CONTROL: the second page read without FOR SHARE: the message whose key
// is gone reads [{spl-1 auto_issue_backfill}].
func TestIssueTagBackfillRaceEdit(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	f := newIssueTagFixture(t, pg)
	msg := f.old(t, uuid4(), 1, "SPL-1")
	f.forget(t)
	h := f.hold(t)
	h.exec(t, `UPDATE messages SET body = 'gone' WHERE tenant_id = $1 AND msg_id = $2::uuid`, f.a, msg)
	done := call(func() error { _, err := pg.BackfillIssueTags(ctx, f.pass(IssueTagBatch, true)); return err })
	if !f.waitBlocked(t, blockedBy, h, done) {
		t.Error("the pass did not wait for the edit")
	}
	h.commit(t)
	ends(t, "pass", done)
	tagsAre(t, "key gone", msgTagsOf(t, pg, f.a, msg))

	msg = f.old(t, uuid4(), 2, "SPL-2")
	f.forget(t)
	h = f.hold(t)
	if _, _, tags, err := backfillIssueTagsTx(ctx, h.Tx, f.pass(IssueTagBatch, true), []string{msg}); err != nil || tags != 1 {
		t.Fatalf("held batch: %d tags, %v", tags, err)
	}
	e := Edit{Body: "gone too", Msg: []byte(`{"v":1}`), Env: []byte(`{"e":1}`), EditedBy: "CLE-07", EditedAt: f.at}
	done = call(func() error { _, err := pg.ApplyEdit(ctx, f.a, msg, e); return err })
	if !f.waitBlocked(t, blockedBy, h, done) {
		t.Error("the edit did not wait for the pass")
	}
	h.commit(t)
	ends(t, "edit", done)
	tagsAre(t, "edited after", msgTagsOf(t, pg, f.a, msg))
}

// TestIssueTagBackfillRaceDelete: an issue delete not committed yet: the pass
// waits for it and does not tag with the deleted issue.
// RED CONTROL: liveIssuesOfTx without FOR SHARE in a write: spl-1 stays.
func TestIssueTagBackfillRaceDelete(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	f := newIssueTagFixture(t, pg)
	msg := f.old(t, uuid4(), 1, "SPL-1 and SPL-2")
	f.forget(t)
	h := f.hold(t)
	h.exec(t, `UPDATE issues SET deleted_at = now(), deleted_by = 'HUM-1' WHERE tenant_id = $1 AND number = 1`, f.a)
	done := call(func() error { _, err := pg.BackfillIssueTags(ctx, f.pass(IssueTagBatch, true)); return err })
	if !f.waitBlocked(t, blockedBy, h, done) {
		t.Error("the pass did not wait for the delete")
	}
	h.commit(t)
	ends(t, "pass", done)
	tagsAre(t, "deleted issue", msgTagsOf(t, pg, f.a, msg), backfilled("spl-2"))
}

// TestIssueTagBackfillLoad measures the pass; BACKFILL_LOAD=<messages> turns
// it on (spec 212 4.4 holds the numbers). One message in four names issues.
func TestIssueTagBackfillLoad(t *testing.T) {
	n, _ := strconv.Atoi(os.Getenv("BACKFILL_LOAD"))
	if n == 0 {
		t.Skip("BACKFILL_LOAD unset: a measurement, not a check")
	}
	pg, ctx := rlsStore(t), context.Background()
	f := newIssueTagFixture(t, pg)
	card := f.old(t, uuid4(), 0, "card")
	for at := 1; at <= n; at += IssueTagBatch { // small commits: rdb 0103's trigger is per row, at the commit
		err := pg.inTenant(ctx, f.a, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, `INSERT INTO messages (tenant_id, msg_id, task_id, ts, from_box, from_id, to_box, to_id, kind, body, msg, env, env_sig, received_at, expires_at)
			SELECT m.tenant_id, gen_random_uuid(), gen_random_uuid(), m.ts + g * interval '1 second', from_box, from_id, to_box, to_id, kind,
				repeat('some words of a post ', 60) || CASE WHEN g % 4 = 0 THEN 'SPL-' || g % 3 + 1 || ' and SPL-' || (g + 1) % 3 + 1 ELSE '' END,
				msg, env, env_sig, received_at, expires_at FROM messages m, generate_series($3::int, $4::int) g WHERE m.tenant_id = $1 AND m.msg_id = $2::uuid`, f.a, card, at, min(at+IssueTagBatch-1, n))
			return err
		})
		if err != nil {
			t.Fatal(err)
		}
	}
	for _, write := range []bool{false, true, true} {
		q, last, worst := f.pass(IssueTagBatch, write), time.Now(), time.Duration(0)
		start := last
		q.Progress = func(IssueTagBackfillResult) { worst, last = max(worst, time.Since(last)), time.Now() }
		res := f.backfill(t, q)
		t.Logf("write=%v: %+v in %v, worst batch %v", write, res, time.Since(start), worst)
	}
	start := time.Now()
	res, err := pg.UndoIssueTagBackfill(ctx, f.a, IssueTagBatch, true, f.at, nil)
	t.Logf("undo: %+v %v in %v", res, err, time.Since(start))
}
