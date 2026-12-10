package store

import (
	"testing"
	"time"
)

// Spec 182 v0.18 (SPL-7654, rdb 0368): silent topic loops, run history,
// cascade delete, and revealing a failed silent prompt (Memory and Postgres).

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
			// Record two runs, finish them, verify ordering and limit.
			p1, p2, r1, r2 := uuid4(), uuid4(), uuid4(), uuid4()
			if _, err := rs.AddTopicLoopRun(f.ctx, f.tn, TopicLoopRun{
				LoopID: sl.LoopID, TaskID: f.task, AgentID: "CLE-07", PromptMsgID: p1, StartedAt: f.t0, PromptText: "keep alive 1",
			}); err != nil {
				t.Fatalf("add run 1: %v", err)
			}
			// Idempotent second insert of same RunID.
			if dup, err := rs.AddTopicLoopRun(f.ctx, f.tn, TopicLoopRun{
				LoopID: sl.LoopID, TaskID: f.task, AgentID: "CLE-07", PromptMsgID: p1, StartedAt: f.t0, PromptText: "ignored",
			}); err != nil || dup.PromptText != "keep alive 1" {
				t.Fatalf("idempotent add run 1: %+v %v", dup, err)
			}
			done1, ok, err := rs.FinishTopicLoopRun(f.ctx, f.tn, TopicLoopRunFinish{
				LoopID: sl.LoopID, AgentID: "CLE-07", Outcome: LoopRunOK, Shown: false,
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
				LoopID: sl.LoopID, AgentID: "CLE-07", Outcome: LoopRunFailed, Shown: true,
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
			// RevealTopicLoopMessage clears loop_id and makes hidden row visible in ViewTopic.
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
			// Second reveal is idempotent no-op.
			if _, again, err := rs.RevealTopicLoopMessage(f.ctx, f.tn, p2); err != nil || again {
				t.Fatalf("second reveal: again=%v err=%v", again, err)
			}
			if rows, err := s.ViewTopic(f.ctx, f.tn, TopicMsgQuery{TaskID: f.task, Limit: 20, Now: f.t0.Add(10 * time.Minute)}); err != nil || len(rows) != 1 || rows[0].MsgID != p2 {
				t.Fatalf("revealed prompt missing from ViewTopic: %d %v", len(rows), err)
			}
			// Deleting the loop cascades its runs.
			if gone, err := f.ls.DeleteTopicLoop(f.ctx, f.tn, f.task, sl.LoopID); err != nil || !gone {
				t.Fatalf("delete loop: %v %v", gone, err)
			}
			if after, err := rs.ListTopicLoopRuns(f.ctx, f.tn, f.task, sl.LoopID, 10); err != nil || len(after) != 0 {
				t.Fatalf("runs survived loop delete: %+v %v", after, err)
			}
		})
	}
}
