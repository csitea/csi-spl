package store

import (
	"context"
	"errors"
	"slices"
	"strings"
	"testing"
	"time"
)

// Spec 179 row B1 (rdb 0297, SPL-5980): pause the agents of a discussion.

// TestTopicPauseIssuesRestore: a pause puts the discussion's open issues on
// hold and keeps their status; a resume puts back every held issue still
// onhold (wip as todo) even when it got a comment and an updated_at bump
// after paused_at, and leaves one moved out of onhold by hand. Done, qas,
// onhold and epics are never held. A repeat of either is a no-op.
func TestTopicPauseIssuesRestore(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			now := time.Now().UTC().Truncate(time.Microsecond)
			tid := newTenant(t, s)
			is, tp := s.(Issues), s.(TopicPauseStore)
			T, U := uuid4(), uuid4()
			for i, task := range []string{T, U} {
				if _, err := s.InsertMessage(ctx, msgFor(tid, task, "box-b", now.Add(time.Duration(i)*time.Second), now, `{"n":"`+uuid4()+`"}`)); err != nil {
					t.Fatal(err)
				}
			}
			mk := func(title, kind, status string, tasks ...string) Issue {
				t.Helper()
				i, err := is.CreateIssue(ctx, Issue{TenantID: tid, Title: title, Kind: kind, TaskID: uuid4(), Discussions: tasks, CreatedBy: "HUM-1"}, now)
				if err != nil {
					t.Fatal(err)
				}
				if status != i.Status {
					st := status
					if i, err = is.UpdateIssue(ctx, tid, i.Number, IssuePatch{Status: &st}, "HUM-1", now); err != nil {
						t.Fatal(err)
					}
				}
				return i
			}
			status := func(n int) string {
				t.Helper()
				i, err := is.GetIssue(ctx, tid, n)
				if err != nil {
					t.Fatalf("issue %d: %v", n, err)
				}
				return i.Status
			}
			todo := mk("todo on T", "", IssueTodo, T)
			wip := mk("wip on T and U", "", IssueWIP, T, U)
			blocked := mk("blocked on T", "", IssueBlocked, T)
			eval := mk("eval on T", "", IssueEval, T)
			byHand := mk("todo on T, moved by hand", "", IssueTodo, T)
			untouched := map[int]string{
				mk("done on T", "", IssueDone, T).Number:           IssueDone,
				mk("qas on T", "", IssueQAS, T).Number:             IssueQAS,
				mk("onhold on T", "", IssueOnHold, T).Number:       IssueOnHold,
				mk("epic on T", IssueKindEpic, IssueWIP, T).Number: IssueWIP,
				mk("todo on U only", "", IssueTodo, U).Number:      IssueTodo,
			}

			pausedAt := now.Add(time.Minute)
			st, err := tp.SetTopicPaused(ctx, tid, strings.ToUpper(T), "HUM-10", "  No need to stand by  ", pausedAt, true)
			if err != nil {
				t.Fatal(err)
			}
			wantHeld := []int{todo.Number, wip.Number, blocked.Number, eval.Number, byHand.Number}
			if got := followNums(st.Followed); !st.Changed || !slices.Equal(got, wantHeld) {
				t.Fatalf("pause: changed=%v held %v, want true %v", st.Changed, got, wantHeld)
			}
			for _, f := range st.Followed {
				if f.Op != IssueFollowPause || f.TaskID != T || f.To != IssueOnHold {
					t.Errorf("pause follow %+v", f)
				}
			}
			p := st.Pause
			if p.TaskID != T || p.PausedBy != "HUM-10" || !p.PausedAt.Equal(pausedAt) || p.Reason != "No need to stand by" || !p.Paused() {
				t.Fatalf("pause row %+v", p)
			}
			for _, n := range wantHeld {
				if got := status(n); got != IssueOnHold {
					t.Fatalf("issue %d is %s after the pause, want onhold", n, got)
				}
			}
			for n, want := range untouched {
				if got := status(n); got != want {
					t.Errorf("issue %d is %s after the pause, want %s (never held)", n, got, want)
				}
			}

			// A repeat: no new hold, the first stamp kept, only a new reason.
			again, err := tp.SetTopicPaused(ctx, tid, T, "HUM-11", "", pausedAt.Add(time.Minute), true)
			if err != nil || again.Changed || len(again.Followed) != 0 || again.Pause.PausedBy != "HUM-10" || again.Pause.Reason != "No need to stand by" {
				t.Fatalf("repeat pause: %+v %v, want unchanged", again, err)
			}
			again, err = tp.SetTopicPaused(ctx, tid, T, "HUM-11", "new reason", pausedAt.Add(time.Minute), true)
			if err != nil || again.Changed || again.Pause.Reason != "new reason" || !again.Pause.PausedAt.Equal(pausedAt) {
				t.Fatalf("repeat pause with a reason: %+v %v", again, err)
			}
			if got, ok, err := tp.AnyTopicPaused(ctx, tid, uuid4(), "not-a-uuid", T); err != nil || !ok || got.TaskID != T {
				t.Fatalf("AnyTopicPaused(other, junk, T) = %+v %v %v, want T", got, ok, err)
			}
			if _, ok, err := tp.AnyTopicPaused(ctx, tid, U, ""); err != nil || ok {
				t.Fatalf("AnyTopicPaused(U) = %v %v, want not paused", ok, err)
			}

			// While paused: a comment and an edit on todo (updated_at moves past
			// paused_at), and byHand is moved out of onhold by hand.
			if _, err := s.InsertMessage(ctx, msgFor(tid, todo.TaskID, "box-wui", pausedAt.Add(2*time.Minute), now, `{"c":"`+uuid4()+`"}`)); err != nil {
				t.Fatal(err)
			}
			title := "todo on T, edited while paused"
			if _, err := is.UpdateIssue(ctx, tid, todo.Number, IssuePatch{Title: &title}, "HUM-2", pausedAt.Add(2*time.Minute)); err != nil {
				t.Fatal(err)
			}
			if i, _ := is.GetIssue(ctx, tid, todo.Number); !i.UpdatedAt.After(pausedAt) {
				t.Fatalf("CONTROL: the edit left updated_at at %v, want after %v", i.UpdatedAt, pausedAt)
			}
			w := IssueWIP
			if _, err := is.UpdateIssue(ctx, tid, byHand.Number, IssuePatch{Status: &w}, "HUM-2", pausedAt.Add(3*time.Minute)); err != nil {
				t.Fatal(err)
			}

			st, err = tp.SetTopicPaused(ctx, tid, T, "HUM-12", "ignored", pausedAt.Add(4*time.Minute), false)
			if err != nil {
				t.Fatal(err)
			}
			wantBack := map[int]string{todo.Number: IssueTodo, wip.Number: IssueTodo, blocked.Number: IssueBlocked, eval.Number: IssueEval}
			if got := followNums(st.Followed); !st.Changed || st.Pause.Paused() || len(got) != len(wantBack) {
				t.Fatalf("resume: changed=%v pause=%+v restored %v, want %v", st.Changed, st.Pause, got, wantBack)
			}
			for _, f := range st.Followed {
				if f.Op != IssueFollowResume || f.From != IssueOnHold || f.To != wantBack[f.Number] {
					t.Errorf("resume follow %+v, want onhold -> %s", f, wantBack[f.Number])
				}
			}
			for n, want := range wantBack {
				if got := status(n); got != want {
					t.Errorf("issue %d is %s after the resume, want %s", n, got, want)
				}
			}
			if got := status(byHand.Number); got != IssueWIP {
				t.Errorf("the issue moved by hand is %s after the resume, want wip (left as it is)", got)
			}
			for n, want := range untouched {
				if got := status(n); got != want {
					t.Errorf("issue %d is %s after the resume, want %s", n, got, want)
				}
			}
			if _, ok, err := tp.AnyTopicPaused(ctx, tid, T); err != nil || ok {
				t.Fatalf("AnyTopicPaused(T) after the resume = %v %v", ok, err)
			}
			if again, err := tp.SetTopicPaused(ctx, tid, T, "HUM-12", "", pausedAt.Add(5*time.Minute), false); err != nil || again.Changed || len(again.Followed) != 0 {
				t.Fatalf("repeat resume: %+v %v, want unchanged", again, err)
			}
		})
	}
}

// TestTopicPauseRefusals: a bad task id, no actor or an unknown workspace
// write nothing; a long reason is cut to its column.
func TestTopicPauseRefusals(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			tid, tp, now := newTenant(t, s), s.(TopicPauseStore), time.Now().UTC()
			if _, err := tp.SetTopicPaused(ctx, tid, "dispatch-a4b718a6", "HUM-1", "", now, true); !errors.Is(err, ErrBadTopicTask) {
				t.Errorf("bad task: %v", err)
			}
			if _, err := tp.SetTopicPaused(ctx, tid, uuid4(), "", "", now, true); !errors.Is(err, ErrBadTopicPauseBy) {
				t.Errorf("no actor: %v", err)
			}
			if _, err := tp.SetTopicPaused(ctx, "", uuid4(), "HUM-1", "", now, true); !errors.Is(err, ErrNoTenant) {
				t.Errorf("no tenant: %v", err)
			}
			if _, err := tp.SetTopicPaused(ctx, "no-such-"+uuid4(), uuid4(), "HUM-1", "", now, true); !errors.Is(err, ErrNotFound) {
				t.Errorf("unknown workspace: %v", err)
			}
			st, err := tp.SetTopicPaused(ctx, tid, uuid4(), "HUM-1", strings.Repeat("é", TopicPauseReasonMax+20), now, true)
			if err != nil || len([]rune(st.Pause.Reason)) != TopicPauseReasonMax {
				t.Fatalf("long reason: %d rune(s) %v, want %d", len([]rune(st.Pause.Reason)), err, TopicPauseReasonMax)
			}
		})
	}
}

// TestFallbackSkipsPausedTopic: a human post in a paused topic is neither
// unheard, unanswered nor re-escalated (spec 179 5.2 row 8); the same post
// in an unpaused topic is, and the paused one is again after a resume.
func TestFallbackSkipsPausedTopic(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			tid := newTenant(t, s)
			fb, tp := s.(Fallbacks), s.(TopicPauseStore)
			base := time.Now().UTC().Truncate(time.Microsecond).Add(-time.Hour)
			P, Q := uuid4(), uuid4()
			posts := map[string]Message{}
			for i, task := range []string{P, Q} {
				m := humanPost(tid, task, "devel", "anyone?", base.Add(time.Duration(i)*time.Second))
				if _, err := s.InsertMessage(ctx, m); err != nil {
					t.Fatal(err)
				}
				posts[task] = m
			}
			// every query, as the msg ids it answers
			type query func() []Queued
			queries := map[string]query{
				"UnheardPosts": func() []Queued {
					q, err := fb.UnheardPosts(ctx, tid, base.Add(-time.Minute), time.Now().UTC(), 20)
					if err != nil {
						t.Fatal(err)
					}
					return q
				},
				"UnansweredPosts": func() []Queued {
					q, err := fb.UnansweredPosts(ctx, tid, base.Add(-time.Minute), time.Now().UTC(), 20)
					if err != nil {
						t.Fatal(err)
					}
					return q
				},
			}
			ids := func(q []Queued) []string {
				out := []string{}
				for _, x := range q {
					out = append(out, x.TaskID)
				}
				slices.Sort(out)
				return out
			}
			both := []string{P, Q}
			slices.Sort(both)
			for qn, q := range queries {
				if got := ids(q()); !slices.Equal(got, both) {
					t.Fatalf("CONTROL %s before the pause: %v, want %v", qn, got, both)
				}
			}
			if _, err := tp.SetTopicPaused(ctx, tid, P, "HUM-10", "", base, true); err != nil {
				t.Fatal(err)
			}
			for qn, q := range queries {
				if got := ids(q()); !slices.Equal(got, []string{Q}) {
					t.Errorf("%s while P is paused: %v, want only Q %s", qn, got, Q)
				}
			}
			// escalated once, long ago, never acted on: re-escalatable
			for _, m := range posts {
				if err := fb.RecordFallback(ctx, FallbackDelivery{TenantID: tid, MsgID: m.MsgID, Channel: "devel", Box: "box-r", Agent: "CLE-9", DeliveredAt: base.Add(time.Minute)}); err != nil {
					t.Fatal(err)
				}
			}
			reesc := func() []string {
				q, err := fb.ReescalatablePosts(ctx, tid, base.Add(-time.Minute), base.Add(time.Hour), time.Now().UTC(), 5, 20)
				if err != nil {
					t.Fatal(err)
				}
				return ids(q)
			}
			if got := reesc(); !slices.Equal(got, []string{Q}) {
				t.Errorf("ReescalatablePosts while P is paused: %v, want only Q %s", got, Q)
			}
			if _, err := tp.SetTopicPaused(ctx, tid, P, "HUM-10", "", base, false); err != nil {
				t.Fatal(err)
			}
			if got := reesc(); !slices.Equal(got, both) {
				t.Errorf("ReescalatablePosts after the resume: %v, want %v", got, both)
			}
		})
	}
}

// TestViewTopicDoorPaused: the topic list row and the door aggregate carry
// the pause in their own read (spec 179 6.1), zero for an unpaused topic;
// on Postgres the fused ViewTopicDoor carries it too.
func TestViewTopicDoorPaused(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			tid := newTenant(t, s)
			now := time.Now().UTC().Truncate(time.Microsecond)
			P, Q := uuid4(), uuid4()
			for i, task := range []string{P, Q} {
				m := humanPost(tid, task, ChannelLobby, "subject", now.Add(time.Duration(i-5)*time.Second))
				if _, err := s.InsertMessage(ctx, m); err != nil {
					t.Fatal(err)
				}
			}
			at := now.Add(-time.Minute)
			if _, err := s.(TopicPauseStore).SetTopicPaused(ctx, tid, P, "HUM-10", "No need to stand by", at, true); err != nil {
				t.Fatal(err)
			}
			check := func(where string, task string, p TopicPause) {
				t.Helper()
				if task == Q {
					if p.Paused() || p != (TopicPause{}) {
						t.Errorf("%s: unpaused topic carries %+v", where, p)
					}
					return
				}
				if !p.Paused() || p.TaskID != P || p.PausedBy != "HUM-10" || !p.PausedAt.Equal(at) || p.Reason != "No need to stand by" {
					t.Errorf("%s: paused topic carries %+v", where, p)
				}
			}
			rows, err := s.ViewTopics(ctx, tid, TopicQuery{Limit: 10, Now: now})
			if err != nil || len(rows) != 2 {
				t.Fatalf("ViewTopics: %d row(s) %v", len(rows), err)
			}
			for _, r := range rows {
				check("ViewTopics", r.TaskID, r.Pause)
			}
			for _, task := range []string{P, Q} {
				a, err := s.TopicAccess(ctx, tid, task, now)
				if err != nil || !a.Found {
					t.Fatalf("TopicAccess(%s): %+v %v", task, a, err)
				}
				check("TopicAccess", task, a.Pause)
				pg, ok := s.(*Postgres)
				if !ok {
					continue
				}
				a, may, _, err := pg.ViewTopicDoor(ctx, tid, TopicMsgQuery{TaskID: task, Limit: 51, Now: now}, func(TopicAccess) (bool, error) { return true, nil })
				if err != nil || !may {
					t.Fatalf("ViewTopicDoor(%s): %v %v", task, may, err)
				}
				check("ViewTopicDoor", task, a.Pause)
			}
		})
	}
}

// followNums are the numbers of fs, in order.
func followNums(fs []IssueFollow) []int {
	out := []int{}
	for _, f := range fs {
		out = append(out, f.Number)
	}
	return out
}

func TestPauseTopicAsks(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 2, 10, 0, 0, 0, time.UTC)
	pTask, qTask := uuid4(), uuid4()
	ids := []string{uuid4(), uuid4(), uuid4(), uuid4(), uuid4()}
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			op := newTenant(t, st)
			putQ := func(id, role, topic, disc, opKind string, at time.Time) {
				t.Helper()
				if _, _, err := st.PutFleetAsk(ctx, op, FleetAsk{Fleet: "main", AskID: id, Role: role, Kind: "task",
					From: "c-001@box-a", Topic: topic, Discussion: disc, Summary: "ask " + id}, "box-a", at); err != nil {
					t.Fatal(err)
				}
				if opKind == "" {
					return
				}
				if _, err := st.UpdateFleetAsk(ctx, op, AskUpdate{Fleet: "main", AskID: id, Op: opKind,
					By: "c-001@box-a", Class: "feature", IssueKey: "SPL-1"}, "box-a", at); err != nil {
					t.Fatal(err)
				}
			}
			putQ(ids[0], "orch", "dispatch-"+pTask[:8], pTask, AskQueue, t0)
			putQ(ids[1], "orch", "lane-ranked", pTask, AskQueue, t0.Add(time.Minute))
			putQ(ids[2], "orch", "dispatch-"+qTask[:8], qTask, AskQueue, t0.Add(2*time.Minute))
			putQ(ids[3], "orch", "dispatch-"+pTask[:8], pTask, AskAck, t0.Add(3*time.Minute))
			putQ(ids[4], OdRole, "dispatch-"+pTask[:8], pTask, "", t0.Add(4*time.Minute))
			if _, err := st.(FleetAskOrder).MoveFleetAsk(ctx, op, AskMove{Fleet: "main", AskID: ids[1], After: ids[0], By: "HUM-1"}, t0.Add(5*time.Minute)); err != nil {
				t.Fatal(err)
			}
			tp := st.(TopicPauseStore)
			if n, err := tp.PauseTopicAsks(ctx, op, pTask, t0.Add(10*time.Minute), true); err != nil || n != 2 {
				t.Fatalf("pause moved %d, err=%v, want 2", n, err)
			}
			putQ(uuid4(), "orch", "dispatch-"+qTask[:8], qTask, AskQueue, t0.Add(15*time.Minute))
			tRes := t0.Add(20 * time.Minute)
			if n, err := tp.PauseTopicAsks(ctx, op, pTask, tRes, false); err != nil || n != 2 {
				t.Fatalf("resume moved %d, err=%v, want 2", n, err)
			}
			as, err := st.ListFleetAsks(ctx, op, "main", "orch", false, tRes)
			if err != nil {
				t.Fatal(err)
			}
			byID := map[string]FleetAsk{}
			for _, a := range as {
				byID[a.AskID] = a
			}
			if got := byID[ids[1]]; got.State != "queued" || got.QueueRank != 0 || !got.EnqueuedAt.Equal(tRes) || got.Position <= byID[ids[2]].Position {
				t.Errorf("resumed ranked ask = %+v (q pos %d)", got, byID[ids[2]].Position)
			}
			if byID[ids[3]].State != "acked" {
				t.Errorf("acked ask state = %q, want acked", byID[ids[3]].State)
			}
		})
	}
}

// TestPauseTopicAsksDeclinedRequeueByPriority is the shape of the rows
// declined by hand on 2026-12-03 (SPL-7075, CSI-144): queued asks of a paused
// topic, declined, are parked back as paused (out of the queue), then the
// topic's resume re-queues them by priority, not at the end of the queue.
func TestPauseTopicAsksDeclinedRequeueByPriority(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 3, 7, 0, 0, 0, time.UTC)
	pTask, qTask := uuid4(), uuid4()
	d1, d2, q1, q2, done := uuid4(), uuid4(), uuid4(), uuid4(), uuid4()
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			op := newTenant(t, st)
			by := "c-001@box-a"
			upd := func(id, o string, at time.Time) (FleetAsk, error) {
				return st.UpdateFleetAsk(ctx, op, AskUpdate{Fleet: "main", AskID: id, Op: o, By: by, Class: "feature", IssueKey: "SPL-1", Reason: "test"}, "box-a", at)
			}
			for i, r := range []struct {
				id, task string
				prio     int
			}{{d1, pTask, 2}, {d2, pTask, 1}, {q1, qTask, 2}, {q2, qTask, 3}, {done, pTask, 2}} {
				at := t0.Add(time.Duration(i) * time.Minute)
				if _, _, err := st.PutFleetAsk(ctx, op, FleetAsk{Fleet: "main", AskID: r.id, Role: "orch", Kind: "task",
					From: by, Topic: "dispatch-" + r.task[:8], Discussion: r.task, Summary: "ask " + r.id}, "box-a", at); err != nil {
					t.Fatal(err)
				}
				if _, err := upd(r.id, AskQueue, at); err != nil {
					t.Fatal(err)
				}
				if _, err := st.(FleetAskOrder).SetFleetAskPriority(ctx, op, AskPrioritySet{Fleet: "main", AskID: r.id, By: "HUM-1", Priority: r.prio}, at); err != nil {
					t.Fatal(err)
				}
			}
			tDecl := t0.Add(time.Hour)
			for _, id := range []string{d1, d2} {
				if a, err := upd(id, AskDecline, tDecl); err != nil || a.State != "declined" {
					t.Fatalf("decline %s = %+v, err=%v", id, a, err)
				}
			}
			if _, err := upd(done, AskDone, tDecl); err != nil {
				t.Fatal(err)
			}
			tPark := tDecl.Add(time.Minute)
			for _, id := range []string{d1, d2} {
				if a, err := upd(id, AskPause, tPark); err != nil || a.State != "paused" || a.Position != 0 || a.Reason != "" {
					t.Fatalf("park declined %s = %+v, err=%v", id, a, err)
				}
			}
			if _, err := upd(done, AskPause, tPark); !errors.Is(err, ErrConflict) {
				t.Fatalf("pause done ask err = %v, want ErrConflict", err)
			}
			// R7 a-341 W1.2: a declined ask that never was in the queue (no
			// class, no enqueued_at: a blocker, an escalation) stays closed
			blk := uuid4()
			if _, _, err := st.PutFleetAsk(ctx, op, FleetAsk{Fleet: "main", AskID: blk, Role: "orch", Kind: "blocker",
				From: by, Topic: "dispatch-" + pTask[:8], Discussion: pTask, Summary: "blocker " + blk}, "box-a", tDecl); err != nil {
				t.Fatal(err)
			}
			if _, err := upd(blk, AskDecline, tDecl); err != nil {
				t.Fatal(err)
			}
			if a, err := upd(blk, AskPause, tPark); !errors.Is(err, ErrConflict) || a.State != "declined" {
				t.Fatalf("pause never-queued declined ask = %+v, err=%v, want declined + ErrConflict", a, err)
			}
			tRes := tPark.Add(time.Hour)
			if n, err := st.(TopicPauseStore).PauseTopicAsks(ctx, op, pTask, tRes, false); err != nil || n != 2 {
				t.Fatalf("resume moved %d, err=%v, want 2", n, err)
			}
			as, err := st.ListFleetAsks(ctx, op, "main", "orch", false, tRes)
			if err != nil {
				t.Fatal(err)
			}
			pos := map[string]int{}
			for _, a := range as {
				pos[a.AskID] = a.Position
			}
			if pos[d2] != 1 || pos[q1] != 2 || pos[d1] != 3 || pos[q2] != 4 {
				t.Errorf("positions after resume = d2 %d q1 %d d1 %d q2 %d, want 1 2 3 4 (by priority)", pos[d2], pos[q1], pos[d1], pos[q2])
			}
		})
	}
}

// TestPauseTopicAsksKeepsHandPause (SPL-9351): a row paused by hand stays
// paused when its topic's pause or archive ends, whichever came first; a row
// the topic parked, or an old paused row with no mark, comes back. RED
// CONTROL: drop the AskHandPaused condition of PauseTopicAsks.
func TestPauseTopicAsksKeepsHandPause(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 28, 10, 0, 0, 0, time.UTC)
	const hand, unhand, park, topicOff, topicOn = "hand", "unhand", "park", "off", "on"
	cases := []struct {
		name, want string
		steps      []string
	}{
		{"parked by the topic", "queued", []string{topicOff, topicOn}},
		{"parked by the topic twice (archive and pause)", "queued", []string{topicOff, topicOff, topicOn}},
		{"by hand, then the topic", "paused", []string{hand, topicOff, topicOn}},
		{"by hand, then archive and pause", "paused", []string{hand, topicOff, topicOff, topicOn, topicOn}},
		{"the topic, then by hand", "paused", []string{topicOff, hand, topicOn}},
		{"by hand, unpaused by hand before the topic", "queued", []string{hand, unhand, topicOff, topicOn}},
		{"by hand, unpaused by hand while the topic is off", "queued", []string{hand, topicOff, unhand, topicOn}},
		{"parked by the park action (no mark, as an old row)", "queued", []string{park, topicOn}},
		{"by hand, then the park action", "paused", []string{hand, park, topicOn}},
	}
	for name, st := range drivers(t) {
		for _, c := range cases {
			t.Run(name+"/"+c.name, func(t *testing.T) {
				op, id, disc, at := newTenant(t, st), uuid4(), uuid4(), t0
				upd := func(o, reason string) {
					t.Helper()
					if _, err := st.UpdateFleetAsk(ctx, op, AskUpdate{Fleet: "main", AskID: id, Op: o, By: "c-001@box-a",
						Class: "feature", IssueKey: "SPL-1", Reason: reason}, "box-a", at); err != nil {
						t.Fatal(err)
					}
				}
				if _, _, err := st.PutFleetAsk(ctx, op, FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task",
					From: "c-001@box-a", Topic: "dispatch-" + disc[:8], Discussion: disc, Summary: "ask"}, "box-a", at); err != nil {
					t.Fatal(err)
				}
				upd(AskQueue, "")
				for _, step := range c.steps {
					at = at.Add(time.Minute)
					switch step {
					case hand:
						upd(AskPause, "")
					case park:
						upd(AskPause, AskParkReason)
					case unhand:
						upd(AskQueue, "")
					default:
						if _, err := st.(TopicPauseStore).PauseTopicAsks(ctx, op, disc, at, step == topicOff); err != nil {
							t.Fatal(err)
						}
					}
				}
				as, err := st.ListFleetAsks(ctx, op, "main", "orch", false, at)
				if err != nil || len(as) != 1 {
					t.Fatalf("list = %+v, err=%v", as, err)
				}
				if as[0].State != c.want || (as[0].HoldReason == AskHandPaused) != (c.want == "paused") {
					t.Errorf("state = %s (hold %q), want %s", as[0].State, as[0].HoldReason, c.want)
				}
			})
		}
	}
}
