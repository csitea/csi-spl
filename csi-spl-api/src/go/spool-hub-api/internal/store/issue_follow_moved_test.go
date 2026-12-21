package store

import (
	"context"
	"testing"
	"time"
)

// SPL-8715 (owner HUM-10, t1 6f373e63, msg 3a74f48a, answer A; spec 041
// archive-releases-work.md section "An issue moved to a live discussion"):
// an issue linked to the discussion being archived and ALSO to another live
// discussion was moved there and stays open. A link to an archived or a
// deleted (gone) discussion does not keep it open, and a channel archive
// that archives every discussion the issue links closes it (1 B as before).
func TestIssueFollowArchiveKeepsMoved(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			now := time.Now().UTC().Truncate(time.Microsecond)
			tid := newTenant(t, s)
			is := s.(Issues)
			if err := s.CreateChannel(ctx, Channel{TenantID: tid, ChannelID: "old", Name: "old", CreatedBy: "HUM-2", CreatedAt: now}); err != nil {
				t.Fatal(err)
			}
			n := 0
			card := func(task, channel string) Message {
				t.Helper()
				n++
				m := msgFor(tid, task, "box-b", now.Add(time.Duration(n)*time.Second), now, `{"n":"`+uuid4()+`"}`)
				m.Channel = channel
				if _, err := s.InsertMessage(ctx, m); err != nil {
					t.Fatal(err)
				}
				return m
			}
			mk := func(title string, tasks ...string) int {
				t.Helper()
				i, err := is.CreateIssue(ctx, Issue{TenantID: tid, Title: title, TaskID: uuid4(), Discussions: tasks, CreatedBy: "HUM-1"}, now)
				if err != nil {
					t.Fatal(err)
				}
				st := IssueTodo
				if _, err := is.UpdateIssue(ctx, tid, i.Number, IssuePatch{Status: &st}, "HUM-1", now); err != nil {
					t.Fatal(err)
				}
				return i.Number
			}
			status := func(n int) string {
				t.Helper()
				i, err := is.GetIssue(ctx, tid, n)
				if err != nil {
					t.Fatalf("issue %d: %v", n, err)
				}
				return i.Status
			}
			Old, New, Arch, Gone := uuid4(), uuid4(), uuid4(), uuid4()
			cOld, _, cArch := card(Old, ""), card(New, ""), card(Arch, "")
			if _, err := s.SetArchived(ctx, tid, cArch.MsgID, "HUM-1", now, true); err != nil {
				t.Fatal(err)
			}
			moved := mk("moved to New", Old, New)
			withArch := mk("also on an archived one", Old, Arch)
			withGone := mk("also on a gone one", Old, Gone)
			only := mk("on Old alone", Old)

			st, err := s.SetArchived(ctx, tid, cOld.MsgID, "HUM-1", now.Add(time.Minute), true)
			if err != nil {
				t.Fatal(err)
			}
			got := map[int]bool{}
			for _, f := range st.Followed {
				got[f.Number] = true
			}
			if len(got) != 3 || !got[withArch] || !got[withGone] || !got[only] || got[moved] {
				t.Fatalf("archive of Old followed %+v, want #%d #%d #%d and not #%d", st.Followed, withArch, withGone, only, moved)
			}
			if status(moved) != IssueTodo {
				t.Fatalf("moved issue is %s after its old discussion's archive, want todo", status(moved))
			}
			for _, n := range []int{withArch, withGone, only} {
				if status(n) != IssueDiss {
					t.Errorf("issue %d is %s, want diss", n, status(n))
				}
			}

			// a channel archive: both discussions of in2 go in one archive,
			// so it closes; inLive also links New, so it stays.
			C1, C2 := uuid4(), uuid4()
			card(C1, "old")
			card(C2, "old")
			in2 := mk("on two topics of the channel", C1, C2)
			inLive := mk("on the channel and New", C1, New)
			fs, err := s.ArchiveChannel(ctx, tid, "old", "HUM-2", now.Add(2*time.Minute))
			if err != nil {
				t.Fatal(err)
			}
			if len(fs) != 1 || fs[0].Number != in2 {
				t.Fatalf("channel archive followed %+v, want only #%d", fs, in2)
			}
			if status(in2) != IssueDiss || status(inLive) != IssueTodo {
				t.Fatalf("after the channel archive in2=%s inLive=%s, want diss todo", status(in2), status(inLive))
			}
		})
	}
}

// SPL-8715, two writers: archive A and archive B of the two discussions one
// issue links, at the same time. Each reads the other discussion as live,
// since neither has committed; without the issue lock both leave the issue
// open, though both of its discussions end archived. With it, the second
// waits for the first and closes the issue. Deterministic: tx1 archives A
// and holds its lock; the second archive runs while tx1 is open.
func TestIssueFollowArchiveTwoWriters(t *testing.T) {
	pg := pgOnly(t)
	ctx := context.Background()
	now := time.Now().UTC().Truncate(time.Microsecond)
	tid := newTenant(t, pg)
	A, B := uuid4(), uuid4()
	cA := msgFor(tid, A, "box-b", now, now, `{"n":"`+uuid4()+`"}`)
	cB := msgFor(tid, B, "box-b", now.Add(time.Second), now, `{"n":"`+uuid4()+`"}`)
	for _, m := range []Message{cA, cB} {
		if _, err := pg.InsertMessage(ctx, m); err != nil {
			t.Fatal(err)
		}
	}
	i, err := pg.CreateIssue(ctx, Issue{TenantID: tid, Title: "on A and B", TaskID: uuid4(), Discussions: []string{A, B}, CreatedBy: "HUM-1"}, now)
	if err != nil {
		t.Fatal(err)
	}
	wip := IssueWIP
	if _, err := pg.UpdateIssue(ctx, tid, i.Number, IssuePatch{Status: &wip}, "HUM-1", now); err != nil {
		t.Fatal(err)
	}

	tx1, err := pg.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx1.Rollback(ctx) //nolint:errcheck
	if _, err := tx1.Exec(ctx, budgeted(ctx, pgScopeTenant), tid); err != nil {
		t.Fatal(err)
	}
	var pid1 int
	if err := tx1.QueryRow(ctx, `SELECT pg_backend_pid()`).Scan(&pid1); err != nil {
		t.Fatal(err)
	}
	if _, err := tx1.Exec(ctx, `UPDATE messages SET archived_at = $3, archived_by = 'HUM-1' WHERE tenant_id = $1 AND msg_id = $2`, tid, cA.MsgID, now); err != nil {
		t.Fatal(err)
	}
	f1, err := followArchiveTx(ctx, tx1, tid, []string{A}, "HUM-1", now)
	if err != nil {
		t.Fatal(err)
	}
	if len(f1) != 0 {
		t.Fatalf("first archive closed %+v while B is live, want none", f1)
	}

	type res struct {
		c   CardState
		err error
	}
	done := make(chan res, 1)
	go func() {
		c, err := pg.SetArchived(ctx, tid, cB.MsgID, "HUM-2", now.Add(time.Second), true)
		done <- res{c, err}
	}()
	// Wait on the event, not a clock: the second archive's backend is
	// blocked by tx1's; one that returns first did not wait (red).
	for blocked := false; !blocked; {
		select {
		case r := <-done:
			t.Fatalf("second archive did not wait for the first (followed %+v, err %v): the issue stays open with both discussions archived", r.c.Followed, r.err)
		default:
		}
		if err := pg.pool.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE $1::int = ANY(pg_blocking_pids(pid)))`, pid1).Scan(&blocked); err != nil {
			t.Fatal(err)
		}
		if !blocked {
			time.Sleep(10 * time.Millisecond)
		}
	}
	if err := tx1.Commit(ctx); err != nil {
		t.Fatal(err)
	}
	r := <-done
	if r.err != nil {
		t.Fatal(r.err)
	}
	if len(r.c.Followed) != 1 || r.c.Followed[0].Number != i.Number || r.c.Followed[0].TaskID != B {
		t.Fatalf("second archive followed %+v, want #%d by B", r.c.Followed, i.Number)
	}
	got, err := pg.GetIssue(ctx, tid, i.Number)
	if err != nil || got.Status != IssueDiss {
		t.Fatalf("issue after both archives: %v %v, want diss", got.Status, err)
	}
}

// SPL-8715, spec 041 section 8: a live discussion that keeps an issue open is
// one of THIS workspace. An issue whose only other link is to a live
// discussion of another workspace (LinkIssueOriginDiscussion) closes with its
// own discussion's archive. Two shapes: the foreign task has messages only in
// its own workspace, and the same task id also has a live message here; only
// the second can tell the origin check from the tenant-scoped message lookup.
// The control is a link without origin to that same live task: it stays open.
func TestIssueFollowArchiveForeignLink(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			now := time.Now().UTC().Truncate(time.Microsecond)
			tid, origin := newTenant(t, s), newTenant(t, s)
			is, d := s.(Issues), s.(IssueDiscussions)
			card := func(tenant, task string) Message {
				t.Helper()
				m := msgFor(tenant, task, "box-b", now, now, `{"n":"`+uuid4()+`"}`)
				if _, err := s.InsertMessage(ctx, m); err != nil {
					t.Fatal(err)
				}
				return m
			}
			Old, There, Both := uuid4(), uuid4(), uuid4()
			cOld := card(tid, Old)
			card(origin, There)
			card(origin, Both)
			card(tid, Both)
			mk := func(title, from, task string) int {
				t.Helper()
				i, err := is.CreateIssue(ctx, Issue{TenantID: tid, Title: title, TaskID: uuid4(), Discussions: []string{Old}, CreatedBy: "HUM-1"}, now)
				if err != nil {
					t.Fatal(err)
				}
				if added, err := d.LinkIssueOriginDiscussion(ctx, tid, i.Number, from, task, "HUM-1", now); err != nil || !added {
					t.Fatalf("link %s: %v %v", title, added, err)
				}
				st := IssueTodo
				if _, err := is.UpdateIssue(ctx, tid, i.Number, IssuePatch{Status: &st}, "HUM-1", now); err != nil {
					t.Fatal(err)
				}
				return i.Number
			}
			want := map[int]string{
				mk("foreign, messages there only", origin, There):  IssueDiss,
				mk("foreign, task id live here too", origin, Both): IssueDiss,
				mk("own live discussion", "", Both):                IssueTodo,
			}
			if _, err := s.SetArchived(ctx, tid, cOld.MsgID, "HUM-1", now.Add(time.Minute), true); err != nil {
				t.Fatal(err)
			}
			for n, st := range want {
				i, err := is.GetIssue(ctx, tid, n)
				if err != nil {
					t.Fatal(err)
				}
				if i.Status != st {
					t.Errorf("issue %d (%s) is %s after the archive of its own discussion, want %s", n, i.Title, i.Status, st)
				}
			}
		})
	}
}
