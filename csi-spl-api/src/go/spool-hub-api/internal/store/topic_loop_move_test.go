package store

import (
	"errors"
	"testing"
)

// SPL-8900 (spec 034 re-incarnate; owner poll 75fe30e5 answer 3 B): every
// loop of the old topic, on or paused, moves after the new topic's own loops,
// its order kept, its armed idle wait dropped; other topics and tenants keep
// theirs. Memory and, with SPOOL_TEST_PG_DSN, Postgres.
func TestMoveTopicLoops(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newLoopFix(t, s)
			mv := s.(TopicLoopMover)
			old, nu, other := f.task, uuid4(), uuid4()
			f.task = nu
			f.add("new own", 0, LoopAfterAgentReply)
			f.task = other
			f.add("elsewhere", 0, LoopAfterAgentReply)
			f.task = old
			f.add("first", 0, LoopEveryHour)
			if _, err := f.ls.AddTopicLoop(f.ctx, f.tn, TopicLoop{TaskID: old, Prompt: "idle", Triggers: []string{LoopNoReplyAfterHuman},
				IdleMin: 15, SetBy: "HUM-1", SetAt: f.t0}); err != nil {
				t.Fatal(err)
			}
			if n, err := f.ls.ArmTopicLoopIdle(f.ctx, f.tn, old, uuid4(), f.t0); err != nil || n != 1 {
				t.Fatalf("arm idle: %d %v", n, err)
			}
			paused := TopicLoopPaused
			if _, err := f.ls.EditTopicLoop(f.ctx, f.tn, old, f.add("held", 0, LoopAfterHumanReply).LoopID,
				TopicLoopEdit{State: &paused, By: "HUM-1", At: f.t0}); err != nil {
				t.Fatal(err)
			}
			g := newLoopFix(t, s) // another tenant, same topic id
			g.task = old
			g.add("theirs", 0, LoopAfterAgentReply)

			if _, err := mv.MoveTopicLoops(f.ctx, f.tn, old, old); !errors.Is(err, ErrBadTopicTask) {
				t.Fatalf("same topic: %v, want ErrBadTopicTask", err)
			}
			n, err := mv.MoveTopicLoops(f.ctx, f.tn, old, nu)
			if err != nil || n != 3 {
				t.Fatalf("move: %d %v, want 3", n, err)
			}
			got, err := f.ls.TopicLoops(f.ctx, f.tn, nu)
			if err != nil || len(got) != 4 {
				t.Fatalf("new topic: %d loops %v, want 4", len(got), err)
			}
			want := []string{"new own", "first", "idle", "held"}
			for k, l := range got {
				if l.Prompt != want[k] {
					t.Fatalf("order %d: %q, want %q (new topic's own first, then the moved, order kept)", k, l.Prompt, want[k])
				}
				if !l.IdleDueAt.IsZero() || l.IdlePost != "" || l.Awaiting != "" {
					t.Fatalf("%q kept an old-topic wait: %+v", l.Prompt, l)
				}
			}
			if got[3].State != TopicLoopPaused || got[1].State != TopicLoopOn || got[1].NextDueAt.IsZero() {
				t.Fatalf("states or clock changed: %+v / %+v", got[1], got[3])
			}
			if left, _ := f.ls.TopicLoops(f.ctx, f.tn, old); len(left) != 0 {
				t.Fatalf("old topic keeps %d loops", len(left))
			}
			if o, _ := f.ls.TopicLoops(f.ctx, f.tn, other); len(o) != 1 {
				t.Fatalf("other topic has %d loops, want 1", len(o))
			}
			if th, _ := g.ls.TopicLoops(g.ctx, g.tn, old); len(th) != 1 {
				t.Fatalf("other tenant's loop moved: %d left", len(th))
			}
			if n, err := mv.MoveTopicLoops(f.ctx, f.tn, old, nu); err != nil || n != 0 {
				t.Fatalf("second move: %d %v, want 0", n, err)
			}
		})
	}
}
