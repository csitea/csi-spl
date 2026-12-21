package hub_test

import (
	"context"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-8814 (spec 187 section 14.1): a loop fire whose event names no agent
// (a timer fire here) goes to the agent its prompt @-mentions, on the box the
// mention names, not to the topic's newest agent. The prd case: the owner's
// 120-min "top 3 actions ... report to the @c-001@<box>" loop reached c-002 or
// c-003 (whoever posted last in the topic), never c-001 on its box.
//
// RED CONTROL: in topic_loop_fire.go loopTarget, drop the line that puts
// loopPromptAgents(l.Prompt) before topicAgents(envs), and
// TestTopicLoopTimerFireGoesToMentionedAgentOnItsBox fails: the prompt goes
// to CLE-07@box-a.

// loopTickDue makes loop due and runs one tick; it fails unless 1 is claimed.
func loopTickDue(t *testing.T, r *loopRig, loop string) store.Message {
	t.Helper()
	r.dueNow(t, loop, func(l *store.TopicLoop) { l.NextDueAt = time.Now().Add(-3 * time.Hour) })
	if n := r.e.srv.TopicLoopTickOnce(context.Background()); n != 1 {
		t.Fatalf("claimed %d due loops, want 1", n)
	}
	return r.wantPrompts(t, "one due tick", 1)[0]
}

func TestTopicLoopTimerFireGoesToMentionedAgentOnItsBox(t *testing.T) {
	r := newLoopRig(t)
	// c-001 is announced on two boxes: only the @box of the mention picks one.
	for _, id := range []string{"box-b", "box-c"} {
		r.e.pin(r.tid, r.e.box(r.tid, id, "c-001"))
	}
	loop := r.addLoop(t, map[string]any{"prompt": "what are the top 3 actions - report to the @c-001@box-b.",
		"triggers": []string{store.LoopEveryHour}})
	p := loopTickDue(t, r, loop)
	if p.ToID != "c-001" || p.ToBox != "box-b" {
		t.Fatalf("timer fire went to %s@%s, want c-001@box-b (the prompt's mention)", p.ToID, p.ToBox)
	}
}

// A mention of an agent no box announces is no target: the fire goes to the
// topic's agent, as before.
func TestTopicLoopTimerFireUnknownMentionFallsBackToTopicAgent(t *testing.T) {
	r := newLoopRig(t)
	loop := r.addLoop(t, map[string]any{"prompt": "report to the @c-001@box-z.", "triggers": []string{store.LoopEveryHour}})
	p := loopTickDue(t, r, loop)
	if p.ToID != "CLE-07" || p.ToBox != "box-a" {
		t.Fatalf("timer fire went to %s@%s, want the topic's agent CLE-07@box-a", p.ToID, p.ToBox)
	}
}
