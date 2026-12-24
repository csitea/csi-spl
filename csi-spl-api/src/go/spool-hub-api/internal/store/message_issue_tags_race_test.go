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
// the three soft deletes of an issue, in both orders of commit, and the
// circles of locks the calls can close: each must end with no error
// (deadlock_retry.go). Every step waits on pg_blocking_pids or on the call's
// end, never on a clock.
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

// last ends the held side after its last step, which closed a circle (err is
// the step's). Postgres may end either side. The call is run again, which is
// what the case tests; the held side stands for a path of its own and is only
// rolled back. False: it was the one ended.
func (h heldTx) last(t *testing.T, err error) bool {
	t.Helper()
	if isDeadlock(err) {
		t.Log("the held side was the one ended")
		h.Rollback(context.Background()) //nolint:errcheck
		return false
	}
	if err != nil {
		t.Fatalf("the held side: %v", err)
	}
	h.commit(t)
	return true
}

// lockIssue is the held side's lock of issue n.
func (h heldTx) lockIssue(f issueTagFixture, n int, how string) error {
	_, err := h.Exec(context.Background(), `SELECT 1 FROM issues WHERE tenant_id = $1 AND number = $2 FOR `+how, f.a, n)
	return err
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
// RED CONTROL: liveIssueNumbersSQL without its FOR SHARE, or with FOR KEY
// SHARE (the cascade and the discussion): the tag of the deleted issue stays.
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
// RED CONTROL: liveIssueNumbersSQL without its FOR SHARE: the write reads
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

// TestMessageIssueTagRaceCircle: the held transaction takes its first lock,
// the real call takes its own and waits for the held one, and the held one
// then asks for what the call has: a circle in every case. The call ends with
// no error all the same.
// RED CONTROL: deadlockRuns = 1: 40P01 on each call.
func TestMessageIssueTagRaceCircle(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	// a send names epic and child; the call takes the epic, then the child
	t.Run("cascade", func(t *testing.T) {
		f := newIssueTagFixture(t, pg)
		epic, tx := f.epicOver(t, 2), f.hold(t)
		if err := tx.lockIssue(f, 2, "SHARE"); err != nil {
			t.Fatal(err)
		}
		done := call(func() error {
			_, kids, err := pg.DeleteIssueCascade(ctx, f.a, epic, "HUM-1", f.at)
			if err == nil && len(kids) != 1 {
				err = fmt.Errorf("kids %v, want one", kids)
			}
			return err
		})
		f.waitBlocked(t, blockedBy, tx, done)
		tx.last(t, tx.lockIssue(f, epic, "SHARE"))
		ends(t, "cascade", done)
	})
	// a send names epic and child; closing the last child locks it, then the epic
	t.Run("closing the last child", func(t *testing.T) {
		f := newIssueTagFixture(t, pg)
		epic, tx, st := f.epicOver(t, 2), f.hold(t), IssueDone
		if err := tx.lockIssue(f, epic, "SHARE"); err != nil {
			t.Fatal(err)
		}
		done := call(func() error {
			i, err := pg.UpdateIssue(ctx, f.a, 2, IssuePatch{Status: &st}, "HUM-1", f.at)
			if err == nil && i.AutoClosedEpic == nil {
				err = fmt.Errorf("the epic stays open")
			}
			return err
		})
		f.waitBlocked(t, blockedBy, tx, done)
		tx.last(t, tx.lockIssue(f, 2, "SHARE"))
		ends(t, "close", done)
	})
	// a send names epic and child; closing the epic stamps the epic, then the
	// child inside its savepoint
	// RED CONTROL: txCloseEpic without its isDeadlock line: the deadlock is
	// answered as CascadeErr and the child stays open.
	t.Run("closing the epic", func(t *testing.T) {
		f := newIssueTagFixture(t, pg)
		epic, tx, st := f.epicOver(t, 2), f.hold(t), IssueDone
		if err := tx.lockIssue(f, 2, "SHARE"); err != nil {
			t.Fatal(err)
		}
		done := call(func() error {
			i, err := pg.UpdateIssue(ctx, f.a, epic, IssuePatch{Status: &st}, "HUM-1", f.at)
			if err == nil && (i.CascadeErr != "" || len(i.ClosedWith) != 1) {
				err = fmt.Errorf("cascade %q, closed %v, want one", i.CascadeErr, i.ClosedWith)
			}
			return err
		})
		f.waitBlocked(t, blockedBy, tx, done)
		tx.last(t, tx.lockIssue(f, epic, "SHARE"))
		ends(t, "close", done)
	})
	// an edit holds its reply; the delete holds issue 1 and waits for the reply
	for _, channel := range []bool{false, true} {
		t.Run(fmt.Sprintf("edit against a delete/channel=%v", channel), func(t *testing.T) {
			f := newIssueTagFixture(t, pg)
			reply, del := f.discussion(t, channel)
			tx := f.hold(t)
			tx.exec(t, `SELECT 1 FROM messages WHERE tenant_id = $1 AND msg_id = $2 FOR UPDATE`, f.a, reply)
			done := call(del)
			f.waitBlocked(t, blockedBy, tx, done)
			_, err := applyEditTx(ctx, tx, f.a, reply, testEdit(f, "SPL-1"))
			tx.last(t, err)
			ends(t, "delete", done)
		})
	}
	// a send's trigger holds the month's counter (rdb 0023, its slot 0 here);
	// the delete holds issue 1 and its own trigger waits for the counter
	t.Run("counter", func(t *testing.T) {
		f := newIssueTagFixture(t, pg)
		_, del := f.discussion(t, false)
		tx := f.hold(t)
		tx.exec(t, `INSERT INTO message_period_counts (tenant_id, period_start, slot, messages) VALUES ($1, message_period($2), 0, 1)
			ON CONFLICT (tenant_id, period_start, slot) DO UPDATE SET messages = message_period_counts.messages + 1`, f.a, f.at)
		done := call(del)
		f.waitBlocked(t, blockedBy, tx, done)
		tx.last(t, tx.lockIssue(f, 1, "SHARE"))
		ends(t, "delete", done)
	})
}

// discussion puts a card and a reply into issue 1's discussion, in a channel
// of its own, and answers the reply and the delete of the topic or channel.
func (f issueTagFixture) discussion(t *testing.T, channel bool) (string, func() error) {
	t.Helper()
	ctx := context.Background()
	if err := f.s.CreateChannel(ctx, Channel{TenantID: f.a, ChannelID: "gone", Name: "gone", CreatedBy: "HUM-1", CreatedAt: f.at}); err != nil {
		t.Fatal(err)
	}
	card, reply := f.msgIn(f.disc[0], "card"), f.msgIn(f.disc[0], "reply")
	card.Channel, reply.Channel, reply.IsParent = "gone", "gone", 0
	f.insert(t, card)
	f.insert(t, reply)
	return reply.MsgID, func() error {
		var followed []IssueFollow
		var err error
		if channel {
			followed, err = f.s.DeleteChannel(ctx, f.a, "gone", "HUM-1", f.at)
		} else {
			var set TopicSet
			set, err = f.s.DeleteTopic(ctx, f.a, card.MsgID, f.disc[0], "HUM-1", f.at)
			followed = set.Followed
		}
		if err == nil && (len(followed) != 1 || followed[0].Number != 1) {
			err = fmt.Errorf("the delete followed %+v, want 1", followed)
		}
		return err
	}
}

// TestMessageIssueTagRaceMerge (review round 2, W1): a merge against the
// delete of another topic, or of its channel, whose issue the dropped message
// names. The delete holds the tag spl-1 and is stopped at its reply; the
// merge's own delete holds the month's counter and waits for the tag; the
// delete goes on and asks for the counter. Two real calls: whichever Postgres
// ends runs again, and both end with no error.
// RED CONTROL: deadlockRuns = 1: 40P01 on one of the two.
func TestMessageIssueTagRaceMerge(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	for _, channel := range []bool{false, true} {
		t.Run(fmt.Sprintf("channel=%v", channel), func(t *testing.T) {
			f, task := newIssueTagFixture(t, pg), uuid4()
			reply, del := f.discussion(t, channel)
			keep, drop := f.insert(t, f.msgIn(task, "none")), f.insert(t, f.msgIn(task, "SPL-1"))
			tx := f.hold(t)
			tx.exec(t, `SELECT 1 FROM messages WHERE tenant_id = $1 AND msg_id = $2 FOR KEY SHARE`, f.a, reply)
			deleted := call(del)
			if !f.waitBlocked(t, blockedBy, tx, deleted) {
				t.Fatalf("the delete never reached its messages: %v", <-deleted)
			}
			merged := call(func() error {
				rev, err := pg.MergeMessages(ctx, f.a, keep, drop, testEdit(f, "SPL-2"))
				if err == nil && rev != 2 {
					err = fmt.Errorf("revision %d, want 2", rev)
				}
				return err
			})
			if !f.waitBlocked(t, blockedBehind, tx, merged) {
				t.Fatalf("the merge never waited for the delete: %v", <-merged)
			}
			tx.commit(t)
			ends(t, "delete", deleted)
			ends(t, "merge", merged)
			tagsAre(t, "keep", msgTagsOf(t, pg, f.a, keep), auto("spl-2"))
			if topicTagExists(t, pg, f.a, "spl-1") {
				t.Error("spl-1 is linked by nothing and must be pruned")
			}
			if n := mvCount(t, pg, `SELECT count(*) FROM messages WHERE tenant_id = $1`, f.a); n != 1 {
				t.Errorf("%d messages left, want the kept one", n)
			}
		})
	}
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
// other order. A write, and an edit that drops one and adds the other, hold
// spl-1 (the higher tag_id) and wait for spl-2: a circle, and they run again.
// RED CONTROL: deadlockRuns = 1: 40P01.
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
			tx.last(t, lock("spl-1"))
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
// waits for the message with nothing in hand, and both tags land.
// RED CONTROL: messageTagLock with a plain VALUES insert and deadlockRuns = 1:
// the add holds the new stamp row and its foreign key waits for the message,
// the edit waits for the stamp (40P01).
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
	_, err := applyEditTx(ctx, tx, f.a, msg, testEdit(f, "SPL-1"))
	want := []MessageTag{manual("by-hand")}
	if tx.last(t, err) {
		want = append(want, auto("spl-1"))
	}
	ends(t, "manual add", done)
	tagsAre(t, "both", msgTagsOf(t, pg, f.a, msg), want...)
}

// TestMessageIssueTagRaceManualAndTopicDelete: a manual add of the topic's own
// tag to a message of it, against the topic's delete, which prunes that tag:
// the delete holds the tag and waits for the stamp, the add holds the stamp
// and waits for the tag. The delete runs again.
// RED CONTROL: deadlockRuns = 1: 40P01.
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
	_, err := topicTagHoldTx(ctx, tx, f.a, "x", "HUM-1", f.at)
	tx.last(t, err)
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

// TestMessageIssueTagRaceSwapStorm: 12 edits of 12 messages, each dropping
// one of two shared tags and adding the other, half of them the other way
// round, so any two may close a circle. Each is ended once first, so all run
// again together. None fails.
// RED CONTROL: retryTx without rerunLock: 40P01 on some, their five runs
// spent on each other.
func TestMessageIssueTagRaceSwapStorm(t *testing.T) {
	pg := rlsStore(t)
	f := newIssueTagFixture(t, pg)
	f.post(t, f.a, "SPL-1 and SPL-2") // the tag rows stay linked
	bodies := [2]string{"SPL-1", "SPL-2"}
	var msgs []string
	for i := range 12 {
		msgs = append(msgs, f.post(t, f.a, bodies[i%2]))
	}
	old := rerunFault
	rerunFault = errTestDeadlock
	defer func() { rerunFault = old }()
	var wg sync.WaitGroup
	for i, m := range msgs {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if _, err := pg.ApplyEdit(context.Background(), f.a, m, testEdit(f, bodies[(i+1)%2])); err != nil {
				t.Errorf("edit %d: %v", i, err)
			}
		}()
	}
	wg.Wait()
	for i, m := range msgs {
		tagsAre(t, m, msgTagsOf(t, pg, f.a, m), auto(issueTagSlug("spl", (i+1)%2+1)))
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
