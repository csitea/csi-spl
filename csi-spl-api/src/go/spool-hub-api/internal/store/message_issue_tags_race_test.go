// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"fmt"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// Spec 212 4.3 (SPL-8921), Postgres only: a message write or edit against
// the three soft deletes of an issue, in both orders of commit, and the lock
// orders that must not close a cycle. Every step waits on pg_blocking_pids
// or on the call's end, never on a clock.
//
//	bash csi-spl-api/src/bash/hub-live-stack.sh go test ./internal/store -run MessageIssueTagRace -v

// heldTx is an open workspace transaction and its backend pid.
type heldTx struct {
	pgx.Tx
	pid int
}

func (f issueTagFixture) hold(t *testing.T) heldTx {
	t.Helper()
	ctx := context.Background()
	tx, err := f.s.(*Postgres).pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { tx.Rollback(ctx) }) //nolint:errcheck
	h := heldTx{Tx: tx}
	if _, err := tx.Exec(ctx, budgeted(ctx, pgScopeTenant), f.a); err != nil {
		t.Fatal(err)
	}
	if err := tx.QueryRow(ctx, `SELECT pg_backend_pid()`).Scan(&h.pid); err != nil {
		t.Fatal(err)
	}
	return h
}

func (h heldTx) exec(t *testing.T, sql string, args ...any) {
	t.Helper()
	if _, err := h.Exec(context.Background(), sql, args...); err != nil {
		t.Fatalf("%s: %v", sql, err)
	}
}

func (h heldTx) commit(t *testing.T) {
	t.Helper()
	if err := h.Commit(context.Background()); err != nil {
		t.Fatal(err)
	}
}

// The two waits: a backend blocked by $1, and one blocked by such a one.
const (
	blockedBy     = `SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE $1::int = ANY(pg_blocking_pids(pid)))`
	blockedBehind = `SELECT EXISTS (SELECT 1 FROM pg_stat_activity a JOIN pg_stat_activity b ON b.pid = ANY(pg_blocking_pids(a.pid))
		WHERE $1::int = ANY(pg_blocking_pids(b.pid)))`
)

// call runs fn in the background; its error arrives on the channel.
func call(fn func() error) chan error {
	done := make(chan error, 1)
	go func() { done <- fn() }()
	return done
}

// waitBlocked returns once sql holds for h, or once the call ended first (its
// error is put back on done).
func (f issueTagFixture) waitBlocked(t *testing.T, sql string, h heldTx, done chan error) bool {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	for {
		select {
		case err := <-done:
			done <- err
			return false
		default:
		}
		var blocked bool
		if err := f.s.(*Postgres).pool.QueryRow(ctx, sql, h.pid).Scan(&blocked); err != nil {
			t.Fatal(err)
		}
		if blocked {
			return true
		}
		time.Sleep(5 * time.Millisecond)
	}
}

func ends(t *testing.T, what string, done chan error) {
	t.Helper()
	select {
	case err := <-done:
		if err != nil {
			t.Errorf("%s: %v", what, err)
		}
	case <-time.After(time.Minute):
		t.Fatalf("%s did not end", what)
	}
}

// issueDeletes are the three soft deletes, each of a fresh fixture's issue
// key: DeleteIssue of 1; the cascade of epic 4 over its child 2, the child's
// number the lower one; the delete of issue 3's discussion.
var issueDeletes = []struct {
	name, key string
	prep      func(t *testing.T, f issueTagFixture) func() error
}{
	{"issue", "SPL-1", func(_ *testing.T, f issueTagFixture) func() error {
		return func() error {
			_, err := f.s.(Issues).DeleteIssue(context.Background(), f.a, 1, "HUM-1", f.at)
			return err
		}
	}},
	{"cascade child", "SPL-2", func(t *testing.T, f issueTagFixture) func() error {
		epic := f.epicOver(t, 2)
		return func() error {
			_, kids, err := f.s.(Issues).DeleteIssueCascade(context.Background(), f.a, epic, "HUM-1", f.at)
			if err == nil && (len(kids) != 1 || kids[0] != 2) {
				err = fmt.Errorf("cascade took %v, want [2]", kids)
			}
			return err
		}
	}},
	{"discussion", "SPL-3", func(t *testing.T, f issueTagFixture) func() error {
		card := f.insert(t, f.msgIn(f.disc[2], "the discussion"))
		return func() error {
			set, err := f.s.DeleteTopic(context.Background(), f.a, card, f.disc[2], "HUM-1", f.at)
			if err == nil && (len(set.Followed) != 1 || set.Followed[0].Number != 3) {
				err = fmt.Errorf("the delete followed %+v, want 3", set.Followed)
			}
			return err
		}
	}},
}

// epicOver puts issue n under a new epic and answers the epic's number.
func (f issueTagFixture) epicOver(t *testing.T, n int) int {
	t.Helper()
	ctx, is, task := context.Background(), f.s.(Issues), uuid4()
	e, err := is.CreateIssue(ctx, Issue{TenantID: f.a, Title: "e", Kind: IssueKindEpic, TaskID: task, Discussions: []string{task}, CreatedBy: "HUM-1"}, f.at)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := is.UpdateIssue(ctx, f.a, n, IssuePatch{Parent: &e.Number}, "HUM-1", f.at); err != nil {
		t.Fatal(err)
	}
	return e.Number
}

func testEdit(f issueTagFixture, body string) Edit {
	return Edit{Body: body, Msg: []byte(`{"v":1}`), Env: []byte(`{"e":"` + uuid4() + `"}`), EditedBy: "HUM-1", EditedAt: f.at}
}

// TestMessageIssueTagRaceWriteFirst: the write (or edit) naming the issue is
// done but not committed when the delete starts, and commits first. The
// delete must wait for it and take its tag.
// RED CONTROL: liveIssueNumbersSQL without its FOR KEY SHARE, and any of the
// three deletes without its FOR UPDATE: the tag of the deleted issue stays.
func TestMessageIssueTagRaceWriteFirst(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	for _, d := range issueDeletes {
		for _, edit := range []bool{false, true} {
			t.Run(fmt.Sprintf("%s/edit=%v", d.name, edit), func(t *testing.T) {
				f := newIssueTagFixture(t, pg)
				del := d.prep(t, f)
				m := f.msgIn(uuid4(), d.key)
				if edit {
					m.Body = "none"
					f.insert(t, m)
				}
				tx := f.hold(t)
				if edit {
					if _, err := applyEditTx(ctx, tx, f.a, m.MsgID, testEdit(f, d.key)); err != nil {
						t.Fatal(err)
					}
				} else {
					sql, args := insertMessageArgs(m, time.Time{})
					tx.exec(t, sql, args...)
					if err := syncIssueTagsTx(ctx, tx, f.a, m.MsgID, m.Body, m.FromID, f.at); err != nil {
						t.Fatal(err)
					}
				}
				done := call(del)
				f.waitBlocked(t, blockedBy, tx, done)
				tx.commit(t)
				ends(t, "delete", done)
				tagsAre(t, "after both", msgTagsOf(t, pg, f.a, m.MsgID))
			})
		}
	}
}

// TestMessageIssueTagRaceDeleteFirst: the delete has stamped the issue and is
// held on an older message's link (its drop) when the write starts. The write
// must wait for the delete and leave no tag.
// RED CONTROL: liveIssueNumbersSQL without its FOR KEY SHARE: the write reads
// the issue as live, commits its link after the drop's snapshot, and it stays.
func TestMessageIssueTagRaceDeleteFirst(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	for _, d := range issueDeletes {
		for _, edit := range []bool{false, true} {
			t.Run(fmt.Sprintf("%s/edit=%v", d.name, edit), func(t *testing.T) {
				f := newIssueTagFixture(t, pg)
				del := d.prep(t, f)
				old, m := f.post(t, f.a, d.key), f.msgIn(uuid4(), d.key)
				if edit {
					m.Body = "none"
					f.insert(t, m)
				}
				tx := f.hold(t)
				tx.exec(t, `SELECT 1 FROM topic_tag_links WHERE tenant_id = $1 AND task_id = $2 FOR UPDATE`, f.a, old)
				deleted := call(del)
				if !f.waitBlocked(t, blockedBy, tx, deleted) {
					t.Fatalf("the delete never reached its drop: %v", <-deleted)
				}
				written := call(func() error {
					if edit {
						_, err := pg.ApplyEdit(ctx, f.a, m.MsgID, testEdit(f, d.key))
						return err
					}
					_, err := pg.InsertMessage(ctx, m)
					return err
				})
				f.waitBlocked(t, blockedBehind, tx, written)
				tx.commit(t)
				ends(t, "delete", deleted)
				ends(t, "write", written)
				tagsAre(t, "after both", msgTagsOf(t, pg, f.a, m.MsgID))
				tagsAre(t, "old", msgTagsOf(t, pg, f.a, old))
			})
		}
	}
}

// TestMessageIssueTagRaceLockOrder: a transaction takes one side's locks in
// that side's order, in two steps; the real call of the other side starts in
// between. A call with another order closes a cycle: 40P01 on one of them.
func TestMessageIssueTagRaceLockOrder(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	lockIssue := func(t *testing.T, f issueTagFixture, tx heldTx, n int, how string) {
		t.Helper()
		tx.exec(t, `SELECT 1 FROM issues WHERE tenant_id = $1 AND number = $2 FOR `+how, f.a, n)
	}
	// RED CONTROL: cascadeStamp calling lockIssueTreeTx after it locked its
	// target: it holds epic 4 and waits for 2, the writer holds 2 and waits
	// for 4.
	t.Run("cascade locks by number", func(t *testing.T) {
		f := newIssueTagFixture(t, pg)
		epic, tx := f.epicOver(t, 2), f.hold(t)
		lockIssue(t, f, tx, 2, "KEY SHARE")
		done := call(func() error {
			_, _, err := pg.DeleteIssueCascade(ctx, f.a, epic, "HUM-1", f.at)
			return err
		})
		f.waitBlocked(t, blockedBy, tx, done)
		lockIssue(t, f, tx, epic, "KEY SHARE")
		tx.commit(t)
		ends(t, "cascade", done)
	})
	// RED CONTROL: DeleteTopic / DeleteChannel without lockDoomedMessagesTx:
	// the delete holds issue 1 and waits for the reply, whose edit waits for 1.
	for _, channel := range []bool{false, true} {
		t.Run(fmt.Sprintf("messages before issues/channel=%v", channel), func(t *testing.T) {
			f := newIssueTagFixture(t, pg)
			if err := pg.CreateChannel(ctx, Channel{TenantID: f.a, ChannelID: "gone", Name: "gone", CreatedBy: "HUM-1", CreatedAt: f.at}); err != nil {
				t.Fatal(err)
			}
			card, reply := f.msgIn(f.disc[0], "card"), f.msgIn(f.disc[0], "reply")
			card.Channel, reply.Channel, reply.IsParent = "gone", "gone", 0
			f.insert(t, card)
			f.insert(t, reply)
			tx := f.hold(t)
			tx.exec(t, `SELECT 1 FROM messages WHERE tenant_id = $1 AND msg_id = $2 FOR UPDATE`, f.a, reply.MsgID)
			done := call(func() error {
				if channel {
					_, err := pg.DeleteChannel(ctx, f.a, "gone", "HUM-1", f.at)
					return err
				}
				_, err := pg.DeleteTopic(ctx, f.a, card.MsgID, f.disc[0], "HUM-1", f.at)
				return err
			})
			f.waitBlocked(t, blockedBy, tx, done)
			if _, err := applyEditTx(ctx, tx, f.a, reply.MsgID, testEdit(f, "SPL-1")); err != nil {
				t.Errorf("edit: %v", err)
			}
			tx.commit(t)
			ends(t, "delete", done)
		})
	}
	// RED CONTROL: lockDoomedMessagesTx without the counter row: the insert's
	// trigger holds this month's slot 0 (rdb 0023) and waits for issue 1, the
	// delete holds issue 1 and its own trigger waits for slot 0. Locking only
	// a row that exists leaves made=false red.
	for _, made := range []bool{true, false} {
		t.Run(fmt.Sprintf("message counter before issues/made=%v", made), func(t *testing.T) {
			f := newIssueTagFixture(t, pg)
			card, tx := f.insert(t, f.msgIn(f.disc[0], "card")), f.hold(t)
			tx.exec(t, `DELETE FROM message_period_counts WHERE tenant_id = $1 AND slot = 0`, f.a)
			slot0 := `INSERT INTO message_period_counts (tenant_id, period_start, slot, messages) VALUES ($1, message_period($2), 0, 1)
				ON CONFLICT (tenant_id, period_start, slot) DO UPDATE SET messages = message_period_counts.messages + 1`
			if made {
				tx.exec(t, slot0, f.a, f.at)
			}
			tx.commit(t)
			tx = f.hold(t)
			tx.exec(t, slot0, f.a, f.at)
			done := call(func() error {
				_, err := pg.DeleteTopic(ctx, f.a, card, f.disc[0], "HUM-1", f.at)
				return err
			})
			f.waitBlocked(t, blockedBy, tx, done)
			lockIssue(t, f, tx, 1, "KEY SHARE")
			tx.commit(t)
			ends(t, "delete", done)
		})
	}
	// RED CONTROL: applyEditTx with syncIssueTagsTx before editMirrorsTx: the
	// edit holds issue 1 and waits for its copy, which the delete holds.
	t.Run("copy before issues", func(t *testing.T) {
		f := newIssueTagFixture(t, pg)
		dm, cp := f.mirror(t, "none")
		if _, err := pg.InsertMirrored(ctx, dm, time.Time{}, cp, time.Time{}); err != nil {
			t.Fatal(err)
		}
		tx := f.hold(t)
		tx.exec(t, `SELECT 1 FROM messages WHERE tenant_id = $1 AND msg_id = $2 FOR UPDATE`, f.a, cp.MsgID)
		done := call(func() error {
			_, err := pg.ApplyEdit(ctx, f.a, dm.MsgID, testEdit(f, "SPL-1"))
			return err
		})
		f.waitBlocked(t, blockedBy, tx, done)
		lockIssue(t, f, tx, 1, "UPDATE")
		tx.commit(t)
		ends(t, "edit", done)
	})
	// RED CONTROL: txAutoCloseEpic locking the epic FOR UPDATE: closing the
	// last child holds 2 and waits for epic 4, whose reader waits for 2.
	t.Run("closing the last child", func(t *testing.T) {
		f := newIssueTagFixture(t, pg)
		epic, tx, st := f.epicOver(t, 2), f.hold(t), IssueDone
		lockIssue(t, f, tx, epic, "KEY SHARE")
		done := call(func() error {
			_, err := pg.UpdateIssue(ctx, f.a, 2, IssuePatch{Status: &st}, "HUM-1", f.at)
			return err
		})
		if f.waitBlocked(t, blockedBy, tx, done) {
			t.Error("closing the last child waits for a message that names the epic")
		}
		tx.commit(t)
		ends(t, "close", done)
	})
}

// TestMessageIssueTagRaceTagOrder: two writes that name the same issues in
// the opposite order, none of whose tags exists: both create the same two
// rows. The second waits for the first and then shares its rows, or creates
// them when the first rolls back.
// RED CONTROL: syncIssueTagsTx adding in the body's order: the insert creates
// spl-2 and waits for spl-1, whose holder waits for spl-2 (40P01).
func TestMessageIssueTagRaceTagOrder(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	for _, commit := range []bool{true, false} {
		t.Run(fmt.Sprintf("commit=%v", commit), func(t *testing.T) {
			f := newIssueTagFixture(t, pg)
			first, second := f.msgIn(uuid4(), "SPL-1 then SPL-2"), f.msgIn(uuid4(), "SPL-2 then SPL-1")
			tx := f.hold(t)
			sql, args := insertMessageArgs(first, time.Time{})
			tx.exec(t, sql, args...)
			if _, err := topicTagHoldTx(ctx, tx, f.a, "spl-1", "HUM-1", f.at); err != nil {
				t.Fatal(err)
			}
			done := call(func() error { _, err := pg.InsertMessage(ctx, second); return err })
			f.waitBlocked(t, blockedBy, tx, done)
			if err := syncIssueTagsTx(ctx, tx, f.a, first.MsgID, first.Body, "HUM-1", f.at); err != nil {
				t.Errorf("the first write: %v", err)
			}
			if commit {
				tx.commit(t)
			} else {
				tx.Rollback(ctx) //nolint:errcheck
			}
			ends(t, "the second write", done)
			if commit {
				tagsAre(t, "first", msgTagsOf(t, pg, f.a, first.MsgID), auto("spl-1"), auto("spl-2"))
			}
			tagsAre(t, "second", msgTagsOf(t, pg, f.a, second.MsgID), auto("spl-1"), auto("spl-2"))
			if n := mvCount(t, pg, `SELECT count(*) FROM topic_tags WHERE tenant_id = $1`, f.a); n != 2 {
				t.Errorf("%d tag rows, want 2", n)
			}
		})
	}
}

// TestMessageIssueTagRacePruneOrder: a prune (a delete's, another edit's)
// holds the lower tag_id and goes on to the higher; the slugs are in the
// other order. A write and an edit that drops one and adds the other wait
// for it with neither row in hand.
// RED CONTROL: syncIssueTagsTx without lockIssueTagsTx: the write holds spl-1
// (the higher tag_id) and waits for spl-2 (40P01).
func TestMessageIssueTagRacePruneOrder(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	for _, edit := range []bool{false, true} {
		t.Run(fmt.Sprintf("edit=%v", edit), func(t *testing.T) {
			f := newIssueTagFixture(t, pg)
			tx, ids := f.hold(t), map[string]string{"spl-1": "f" + uuid4()[1:], "spl-2": "0" + uuid4()[1:]}
			for slug, id := range ids {
				tx.exec(t, `INSERT INTO topic_tags (tenant_id, tag_id, slug, created_by, created_at) VALUES ($1, $2, $3, 'HUM-1', $4)`, f.a, id, slug, f.at)
			}
			tx.commit(t)
			m, body := f.msgIn(uuid4(), "SPL-1 and SPL-2"), "SPL-2"
			if edit {
				m.Body = "SPL-1"
				f.insert(t, m)
			}
			f.insert(t, f.msgIn(uuid4(), "SPL-1 and SPL-2")) // the rows stay linked
			tx = f.hold(t)
			lock := func(slug string) error {
				_, err := tx.Exec(ctx, `SELECT 1 FROM topic_tags WHERE tenant_id = $1 AND tag_id = $2 FOR UPDATE`, f.a, ids[slug])
				return err
			}
			if err := lock("spl-2"); err != nil {
				t.Fatal(err)
			}
			done := call(func() error {
				if edit {
					_, err := pg.ApplyEdit(ctx, f.a, m.MsgID, testEdit(f, body))
					return err
				}
				_, err := pg.InsertMessage(ctx, m)
				return err
			})
			f.waitBlocked(t, blockedBy, tx, done)
			if err := lock("spl-1"); err != nil {
				t.Errorf("the prune: %v", err)
			}
			tx.Rollback(ctx) //nolint:errcheck
			ends(t, "the write", done)
			want := []MessageTag{auto("spl-1"), auto("spl-2")}
			if edit {
				want = want[1:]
			}
			tagsAre(t, "write", msgTagsOf(t, pg, f.a, m.MsgID), want...)
		})
	}
}

// TestMessageIssueTagRaceManualAdd: a manual add of a tag that does not exist
// yet and a write that creates the same row: the write waits for the add, and
// ends with its own link on the one row.
// It holds AddMessageTag's order (its stamp, then one tag, no lock after it)
// against the write's.
// RED CONTROL: insertMessageRow without its syncIssueTagsTx: the write does
// not wait and has no tag.
func TestMessageIssueTagRaceManualAdd(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	f := newIssueTagFixture(t, pg)
	other, m := f.post(t, f.a, "by hand"), f.msgIn(uuid4(), "SPL-2 and SPL-1")
	tx := f.hold(t)
	tx.exec(t, messageTagLock, f.a, other, f.at)
	id, err := topicTagHoldTx(ctx, tx, f.a, "spl-1", "HUM-1", f.at)
	if err != nil {
		t.Fatal(err)
	}
	done := call(func() error { _, err := pg.InsertMessage(ctx, m); return err })
	if !f.waitBlocked(t, blockedBy, tx, done) {
		t.Error("the write did not wait for the row the add creates")
	}
	w := MessageTagWrite{Tenant: f.a, MsgID: other, Source: TagSourceManual, By: "HUM-1", At: f.at}
	if _, err := messageTagLinkTx(ctx, tx, w, id); err != nil {
		t.Fatal(err)
	}
	tx.commit(t)
	ends(t, "write", done)
	tagsAre(t, "by hand", msgTagsOf(t, pg, f.a, other), manual("spl-1"))
	tagsAre(t, "write", msgTagsOf(t, pg, f.a, m.MsgID), auto("spl-1"), auto("spl-2"))
}

// TestMessageIssueTagRaceCap: a manual add takes the 10th place and is not
// committed when an edit names an issue: the edit waits and adds nothing.
// RED CONTROL: syncIssueTagsTx without messageTagLock: the edit counts 9 and
// the message ends with 11 tags.
func TestMessageIssueTagRaceCap(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	f := newIssueTagFixture(t, pg)
	msg := f.post(t, f.a, "none")
	for i := range TopicTagsMax - 1 {
		f.manual(t, f.a, msg, fmt.Sprintf("m-%02d", i), "")
	}
	tx := f.hold(t)
	tx.exec(t, messageTagLock, f.a, msg, f.at)
	id, err := topicTagHoldTx(ctx, tx, f.a, "m-last", "HUM-1", f.at)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := messageTagLinkTx(ctx, tx, MessageTagWrite{Tenant: f.a, MsgID: msg, Source: TagSourceManual, By: "HUM-1", At: f.at}, id); err != nil {
		t.Fatal(err)
	}
	done := call(func() error { _, err := pg.ApplyEdit(ctx, f.a, msg, testEdit(f, "SPL-1")); return err })
	f.waitBlocked(t, blockedBy, tx, done)
	tx.commit(t)
	ends(t, "edit", done)
	if got := msgTagsOf(t, pg, f.a, msg); len(got) != TopicTagsMax || got[len(got)-1] != manual("m-last") {
		t.Errorf("tags %v, want the %d manual ones", got, TopicTagsMax)
	}
}

// TestMessageIssueTagRaceFirstManual: a manual add on a message with no stamp
// row yet starts while an edit that names an issue holds the message: the add
// waits with nothing in hand, and both tags land.
// RED CONTROL: messageTagLock with a plain VALUES insert: the add holds the
// new stamp row and its foreign key waits for the message; the edit waits for
// the stamp (40P01).
func TestMessageIssueTagRaceFirstManual(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	f := newIssueTagFixture(t, pg)
	msg, tx := f.post(t, f.a, "none"), f.hold(t)
	tx.exec(t, `SELECT 1 FROM messages WHERE tenant_id = $1 AND msg_id = $2 FOR UPDATE`, f.a, msg)
	done := call(func() error {
		_, err := pg.AddMessageTag(ctx, MessageTagWrite{Tenant: f.a, MsgID: msg, Raw: "by-hand", By: "HUM-1", At: f.at})
		return err
	})
	if !f.waitBlocked(t, blockedBy, tx, done) {
		t.Error("the add did not wait for the edit")
	}
	if _, err := applyEditTx(ctx, tx, f.a, msg, testEdit(f, "SPL-1")); err != nil {
		t.Fatalf("edit: %v", err)
	}
	tx.commit(t)
	ends(t, "manual add", done)
	tagsAre(t, "both", msgTagsOf(t, pg, f.a, msg), manual("by-hand"), auto("spl-1"))
}

// TestMessageIssueTagRaceManualAndTopicDelete: a manual add of the topic's own
// tag to a message of it, against the topic's delete, which prunes that tag:
// the delete waits at the message, before it holds the tag.
// RED CONTROL: DeleteTopic without lockDoomedMessagesTx and messageTagLock
// with a plain VALUES insert (M1 as built): the delete holds the tag and waits
// for the stamp, the add holds the stamp and waits for the tag (40P01).
func TestMessageIssueTagRaceManualAndTopicDelete(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	f, task := newIssueTagFixture(t, pg), uuid4()
	card := f.insert(t, f.msgIn(task, "card"))
	f.manual(t, f.a, card, "other", "") // the stamp row exists
	if _, err := pg.AddTopicTag(ctx, f.a, task, "x", "HUM-1", f.at); err != nil {
		t.Fatal(err)
	}
	tx := f.hold(t)
	tx.exec(t, messageTagLock, f.a, card, f.at)
	done := call(func() error {
		_, err := pg.DeleteTopic(ctx, f.a, card, task, "HUM-1", f.at)
		return err
	})
	f.waitBlocked(t, blockedBy, tx, done)
	if _, err := topicTagHoldTx(ctx, tx, f.a, "x", "HUM-1", f.at); err != nil {
		t.Errorf("add: %v", err)
	}
	tx.commit(t)
	ends(t, "topic delete", done)
}

// TestMessageIssueTagRaceEditAndManual: edits that swap the automatic tags of
// a message race manual adds on it: no call fails but on the cap, and the cap
// of 10 holds.
// RED CONTROL: planIssueTags without n < TopicTagsMax: the edits fail on the
// cap.
func TestMessageIssueTagRaceEditAndManual(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	f := newIssueTagFixture(t, pg)
	msg := f.post(t, f.a, "none")
	var wg sync.WaitGroup
	for i := range 12 {
		wg.Add(2)
		go func() {
			defer wg.Done()
			body := []string{"SPL-1 SPL-2", "SPL-3 SPL-1", "SPL-2"}[i%3]
			if _, err := pg.ApplyEdit(ctx, f.a, msg, testEdit(f, body)); err != nil {
				t.Errorf("edit %d: %v", i, err)
			}
		}()
		go func() {
			defer wg.Done()
			w := MessageTagWrite{Tenant: f.a, MsgID: msg, Raw: fmt.Sprintf("m-%02d", i), By: "HUM-1", At: f.at}
			if _, err := pg.AddMessageTag(ctx, w); err != nil && err != ErrTooManyTopicTags { //nolint:errorlint
				t.Errorf("manual %d: %v", i, err)
			}
		}()
	}
	wg.Wait()
	if n := len(msgTagsOf(t, pg, f.a, msg)); n > TopicTagsMax {
		t.Errorf("%d tags, over the cap of %d", n, TopicTagsMax)
	}
}

// TestMessageIssueTagNoStamp: a write, a mirrored write and an edit whose
// bodies hold no key take no message_tag_stamps row.
// RED CONTROL: syncIssueTagsTx upserting messageTagLock before its early
// return: the edit leaves a row.
func TestMessageIssueTagNoStamp(t *testing.T) {
	pg := rlsStore(t)
	f := newIssueTagFixture(t, pg)
	msg := f.post(t, f.a, "no key here")
	dm, cp := f.mirror(t, "nor here")
	if _, err := pg.InsertMirrored(context.Background(), dm, time.Time{}, cp, time.Time{}); err != nil {
		t.Fatal(err)
	}
	f.edit(t, f.a, msg, "still none")
	f.edit(t, f.a, msg, "SPL-99 is no issue")
	if n := mvCount(t, pg, `SELECT count(*) FROM message_tag_stamps WHERE tenant_id = $1`, f.a); n != 0 {
		t.Errorf("%d stamp rows, want 0", n)
	}
}
