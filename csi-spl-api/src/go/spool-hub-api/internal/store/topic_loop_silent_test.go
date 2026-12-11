package store

import (
	"testing"
	"time"
)

// Spec 182 v0.18-v0.19 (SPL-7654, rdb 0368): silent topic loops, run history,
// FindRunningTopicLoopRun (W2/W3/N1), no_target (W4), Flow skip (W1), cascade
// delete, and revealing a failed silent prompt (Memory and Postgres).

func TestTopicLoopSilentStore(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newLoopFix(t, s)
			rs, ok := s.(TopicLoopRunStore)
			if !ok {
				t.Fatalf("%T does not implement TopicLoopRunStore", s)
			}
			// Default silent is false; existing loops unchanged.
			plain, err := f.ls.AddTopicLoop(f.ctx, f.tn, TopicLoop{
				TaskID: f.task, Prompt: "plain", Triggers: []string{LoopEveryHour}, SetBy: "HUM-1", SetAt: f.t0,
			})
			if err != nil || plain.Silent {
				t.Fatalf("plain add: %+v %v, want silent=false", plain, err)
			}
			// Add silent loop and toggle via edit.
			sl, err := f.ls.AddTopicLoop(f.ctx, f.tn, TopicLoop{
				TaskID: f.task, Prompt: "keep alive", Triggers: []string{LoopEveryHour}, Silent: true, SetBy: "HUM-1", SetAt: f.t0,
			})
			if err != nil || !sl.Silent {
				t.Fatalf("silent add: %+v %v, want silent=true", sl, err)
			}
			off, on := false, true
			if ed, err := f.ls.EditTopicLoop(f.ctx, f.tn, f.task, sl.LoopID, TopicLoopEdit{Silent: &off, By: "HUM-1", At: f.t0}); err != nil || ed.Silent {
				t.Fatalf("edit off: %+v %v", ed, err)
			}
			if ed, err := f.ls.EditTopicLoop(f.ctx, f.tn, f.task, sl.LoopID, TopicLoopEdit{Silent: &on, By: "HUM-1", At: f.t0}); err != nil || !ed.Silent {
				t.Fatalf("edit on: %+v %v", ed, err)
			}
			testSilentStoreRuns(t, f, s, rs, sl)
			testSilentStoreFindAndNoTarget(t, f, rs, sl, plain)
			testSilentStoreFlowSkip(t, f, s, sl)
			// Deleting the loop cascades its runs.
			if _, err := f.ls.DeleteTopicLoop(f.ctx, f.tn, f.task, sl.LoopID); err != nil {
				t.Fatalf("delete loop: %v", err)
			}
			if left, err := rs.ListTopicLoopRuns(f.ctx, f.tn, f.task, sl.LoopID, 10); err != nil || len(left) != 0 {
				t.Fatalf("runs after loop delete: %+v %v, want 0", left, err)
			}
		})
	}
}

func testSilentStoreRuns(t *testing.T, f *loopFix, s Store, rs TopicLoopRunStore, sl TopicLoop) {
	t.Helper()
	p1, p2, r1, r2 := uuid4(), uuid4(), uuid4(), uuid4()
	if _, err := rs.AddTopicLoopRun(f.ctx, f.tn, TopicLoopRun{
		LoopID: sl.LoopID, TaskID: f.task, AgentID: "CLE-07", PromptMsgID: p1, StartedAt: f.t0, PromptText: "keep alive 1",
	}); err != nil {
		t.Fatalf("add run 1: %v", err)
	}
	if dup, err := rs.AddTopicLoopRun(f.ctx, f.tn, TopicLoopRun{
		LoopID: sl.LoopID, TaskID: f.task, AgentID: "CLE-07", PromptMsgID: p1, StartedAt: f.t0, PromptText: "ignored",
	}); err != nil || dup.PromptText != "keep alive 1" {
		t.Fatalf("idempotent add run 1: %+v %v", dup, err)
	}
	done1, ok, err := rs.FinishTopicLoopRun(f.ctx, f.tn, TopicLoopRunFinish{
		RunID: p1, LoopID: sl.LoopID, AgentID: "CLE-07", Outcome: LoopRunOK, Shown: false,
		ReplyMsgID: r1, ReplyText: "healthy", At: f.t0.Add(time.Minute),
	})
	if err != nil || !ok || done1.Outcome != LoopRunOK || done1.Shown || done1.ReplyMsgID != r1 || done1.ReplyText != "healthy" {
		t.Fatalf("finish run 1: ok=%v err=%v row=%+v", ok, err, done1)
	}
	if _, err := rs.AddTopicLoopRun(f.ctx, f.tn, TopicLoopRun{
		LoopID: sl.LoopID, TaskID: f.task, AgentID: "CLE-07", PromptMsgID: p2, StartedAt: f.t0.Add(5 * time.Minute), PromptText: "keep alive 2",
	}); err != nil {
		t.Fatalf("add run 2: %v", err)
	}
	done2, ok, err := rs.FinishTopicLoopRun(f.ctx, f.tn, TopicLoopRunFinish{
		RunID: p2, LoopID: sl.LoopID, AgentID: "CLE-07", Outcome: LoopRunFailed, Shown: true,
		ReplyMsgID: r2, ReplyText: "API 500", At: f.t0.Add(6 * time.Minute),
	})
	if err != nil || !ok || done2.Outcome != LoopRunFailed || !done2.Shown || done2.ReplyText != "API 500" {
		t.Fatalf("finish run 2: ok=%v err=%v row=%+v", ok, err, done2)
	}
	runs, err := rs.ListTopicLoopRuns(f.ctx, f.tn, f.task, sl.LoopID, 10)
	if err != nil || len(runs) != 2 || runs[0].RunID != p2 || runs[1].RunID != p1 {
		t.Fatalf("list runs: %+v %v", runs, err)
	}
	limited, err := rs.ListTopicLoopRuns(f.ctx, f.tn, f.task, sl.LoopID, 1)
	if err != nil || len(limited) != 1 || limited[0].RunID != p2 {
		t.Fatalf("limit 1: %+v %v", limited, err)
	}
	hidden := msgFor(f.tn, f.task, "box-wui", f.t0.Add(5*time.Minute), f.t0.Add(5*time.Minute), "env-hidden")
	hidden.MsgID, hidden.Channel, hidden.LoopID = p2, ChannelLobby, sl.LoopID
	if _, err := s.InsertMessage(f.ctx, hidden); err != nil {
		t.Fatalf("insert hidden prompt: %v", err)
	}
	if rows, err := s.ViewTopic(f.ctx, f.tn, TopicMsgQuery{TaskID: f.task, Limit: 20, Now: f.t0.Add(10 * time.Minute)}); err != nil || len(rows) != 0 {
		t.Fatalf("hidden prompt visible before reveal: %d %v", len(rows), err)
	}
	rev, revealed, err := rs.RevealTopicLoopMessage(f.ctx, f.tn, p2)
	if err != nil || !revealed || rev.MsgID != p2 || rev.LoopID != "" {
		t.Fatalf("reveal: revealed=%v err=%v row=%+v", revealed, err, rev)
	}
	if _, again, err := rs.RevealTopicLoopMessage(f.ctx, f.tn, p2); err != nil || again {
		t.Fatalf("second reveal: again=%v err=%v", again, err)
	}
	if rows, err := s.ViewTopic(f.ctx, f.tn, TopicMsgQuery{TaskID: f.task, Limit: 20, Now: f.t0.Add(10 * time.Minute)}); err != nil || len(rows) != 1 || rows[0].MsgID != p2 {
		t.Fatalf("revealed prompt missing from ViewTopic: %d %v", len(rows), err)
	}
}

func testSilentStoreFindAndNoTarget(t *testing.T, f *loopFix, rs TopicLoopRunStore, sl, plain TopicLoop) {
	t.Helper()
	// W2/W3: FindRunningTopicLoopRun matches ONLY the newest running run of a silent loop.
	pOld, pNew, pPlain := uuid4(), uuid4(), uuid4()
	if _, err := rs.AddTopicLoopRun(f.ctx, f.tn, TopicLoopRun{
		LoopID: sl.LoopID, TaskID: f.task, AgentID: "CLE-07", PromptMsgID: pOld, StartedAt: f.t0.Add(10 * time.Minute), PromptText: "old",
	}); err != nil {
		t.Fatalf("add old running: %v", err)
	}
	if got, ok, err := rs.FindRunningTopicLoopRun(f.ctx, f.tn, f.task, pOld, "CLE-07"); err != nil || !ok || got.RunID != pOld {
		t.Fatalf("find old while newest: ok=%v err=%v got=%+v", ok, err, got)
	}
	if _, ok, err := rs.FindRunningTopicLoopRun(f.ctx, f.tn, f.task, pOld, "CLE-99"); err != nil || ok {
		t.Fatalf("wrong agent matched: ok=%v err=%v", ok, err)
	}
	if _, err := rs.AddTopicLoopRun(f.ctx, f.tn, TopicLoopRun{
		LoopID: sl.LoopID, TaskID: f.task, AgentID: "CLE-07", PromptMsgID: pNew, StartedAt: f.t0.Add(20 * time.Minute), PromptText: "new",
	}); err != nil {
		t.Fatalf("add new running: %v", err)
	}
	if _, ok, err := rs.FindRunningTopicLoopRun(f.ctx, f.tn, f.task, pOld, "CLE-07"); err != nil || ok {
		t.Fatalf("older running run matched while newer exists: ok=%v err=%v", ok, err)
	}
	if got, ok, err := rs.FindRunningTopicLoopRun(f.ctx, f.tn, f.task, pNew, "CLE-07"); err != nil || !ok || got.RunID != pNew {
		t.Fatalf("newest running run missed: ok=%v err=%v got=%+v", ok, err, got)
	}
	// Non-silent loop run never matches FindRunningTopicLoopRun.
	if _, err := rs.AddTopicLoopRun(f.ctx, f.tn, TopicLoopRun{
		LoopID: plain.LoopID, TaskID: f.task, AgentID: "CLE-07", PromptMsgID: pPlain, StartedAt: f.t0.Add(21 * time.Minute), PromptText: "plain",
	}); err != nil {
		t.Fatalf("add plain run: %v", err)
	}
	if _, ok, err := rs.FindRunningTopicLoopRun(f.ctx, f.tn, f.task, pPlain, "CLE-07"); err != nil || ok {
		t.Fatalf("non-silent loop matched: ok=%v err=%v", ok, err)
	}
	// W4: no_target run allows empty AgentID and empty PromptMsgID.
	ntID := uuid4()
	nt, err := rs.AddTopicLoopRun(f.ctx, f.tn, TopicLoopRun{
		RunID: ntID, LoopID: sl.LoopID, TaskID: f.task,
		StartedAt: f.t0.Add(25 * time.Minute), FinishedAt: f.t0.Add(25 * time.Minute),
		Outcome: LoopRunNoTarget, PromptText: "keep alive",
	})
	if err != nil || nt.Outcome != LoopRunNoTarget || nt.AgentID != "" || nt.PromptMsgID != "" {
		t.Fatalf("add no_target run: %+v %v", nt, err)
	}
}

func testSilentStoreFlowSkip(t *testing.T, f *loopFix, s Store, sl TopicLoop) {
	t.Helper()
	fe, ok := s.(FlowEvents)
	if !ok {
		return
	}
	// Open a visible topic watched by HUM-1.
	open := msgFor(f.tn, f.task, "box-wui", f.t0, f.t0, "env-open")
	open.MsgID, open.Channel, open.FromID, open.ToID, open.IsParent, open.Body = f.task, ChannelLobby, "HUM-1", "ALL-0", 1, "start"
	if _, err := s.InsertMessage(f.ctx, open); err != nil {
		t.Fatalf("insert open: %v", err)
	}
	before := map[string]FlowPage{}
	for _, member := range []string{"HUM-1", "HUM-2"} {
		p, err := fe.FlowRead(f.ctx, FlowQuery{Tenant: f.tn, Member: member, Limit: 20, Now: f.t0.Add(2 * time.Minute)})
		if err != nil {
			t.Fatalf("FlowRead before %s: %v", member, err)
		}
		before[member] = p
	}
	// Hidden silent reply with loop_id mentioning @HUM-2 and addressed to HUM-1.
	hid := msgFor(f.tn, f.task, "box-a", f.t0.Add(time.Minute), f.t0.Add(time.Minute), "env-silent")
	hid.MsgID, hid.Channel, hid.FromID, hid.ToID, hid.LoopID, hid.Body = uuid4(), ChannelLobby, "CLE-07", "HUM-1", sl.LoopID, "silent ok @HUM-2"
	if _, err := s.InsertMessage(f.ctx, hid); err != nil {
		t.Fatalf("insert hidden silent reply: %v", err)
	}
	for _, member := range []string{"HUM-1", "HUM-2"} {
		page, err := fe.FlowRead(f.ctx, FlowQuery{Tenant: f.tn, Member: member, Limit: 20, Now: f.t0.Add(2 * time.Minute)})
		if err != nil {
			t.Fatalf("FlowRead %s: %v", member, err)
		}
		for _, ev := range page.Events {
			if ev.MsgID == hid.MsgID {
				t.Fatalf("W1 leak: hidden silent reply %s in %s FlowEvents: %+v", hid.MsgID, member, ev)
			}
		}
		b := before[member]
		if len(page.Events) != len(b.Events) || page.Unread != b.Unread || page.Keys["t:"+f.task] != b.Keys["t:"+f.task] {
			t.Fatalf("W1 leak for %s: events %d->%d unread %+v->%+v keys %v->%v",
				member, len(b.Events), len(page.Events), b.Unread, page.Unread, b.Keys, page.Keys)
		}
	}
}
