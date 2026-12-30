package hub_test

import (
	"context"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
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

// SPL-8980 (spec 187 section 14.1 step 2): a topic that has its own seat (a
// non-role agent, the deb owner seats c-187 / c-361 on prd) keeps its fire;
// the prompt's "report to the @c-001@<box>" names whom that seat reports to.
// The prd case: from 2026-12-21 14:06Z every 120-min fire of t1 fe1786b9 and
// db3b180a went to c-001@<box>, none to its deb seat.
//
// RED CONTROL: in loopTarget, drop ownSeats(agents) from the candidates and
// TestTopicLoopTimerFireStaysWithTopicSeat fails: the prompt goes to
// c-001@box-b.

// roleTopic makes the rig's topic one that only role seat c-002@box-r has
// posted in (the SPL-8814 prd topics: only dispatchers spoke there).
func (r *loopRig) roleTopic(t *testing.T) {
	t.Helper()
	b := r.e.box(r.tid, "box-r", "c-002")
	r.e.pin(r.tid, b)
	res, err := action.SendCtx(context.Background(), b.cfg, action.SendArgs{
		From: "c-002", To: "HUM-1", Kind: "note", Body: "the card is posted", ToBox: hub.WUIBox, Hub: b.c})
	if err != nil {
		t.Fatalf("role seat send: %v", err)
	}
	r.task = res.TaskID
}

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
	r.roleTopic(t)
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

func TestTopicLoopTimerFireStaysWithTopicSeat(t *testing.T) {
	r := newLoopRig(t)
	r.e.pin(r.tid, r.e.box(r.tid, "box-b", "c-001"))
	loop := r.addLoop(t, map[string]any{"prompt": "what are the top 3 actions - report to the @c-001@box-b.",
		"triggers": []string{store.LoopEveryHour}})
	p := loopTickDue(t, r, loop)
	if p.ToID != "CLE-07" || p.ToBox != "box-a" {
		t.Fatalf("timer fire went to %s@%s, want the topic's own seat CLE-07@box-a", p.ToID, p.ToBox)
	}
}

// SPL-10045 (spec 187 section 14.1 step 2): agent ids are used again. The prd
// case: a new c-901, a lander that never spoke there, took the fires of three
// topics an earlier c-901 had posted in; the prompt's c-001@<box> got none.
// Runs on the real store: agent_seats (rdb 0107) under SPOOL_TEST_PG_DSN.
//
// RED CONTROL: make splitReused return agents, nil and "reused" fails: the
// prompt goes to CLE-07.
func TestTopicLoopStoreReusedAgentID(t *testing.T) {
	const mention = "what are the top 3 actions - report to the @c-001@box-b."
	for _, c := range []struct {
		name, prompt string
		seated       time.Duration // CLE-07 leaves box-a's roster and is back this long after its post
		want         string
	}{
		{"reused", mention, 71 * time.Hour, "c-001"},
		{"same seat back within the hour", mention, 50 * time.Minute, "CLE-07"},
		{"reused, no mention: the fire still reaches somebody", "what are the top 3 actions?", 71 * time.Hour, "CLE-07"},
	} {
		t.Run(c.name, func(t *testing.T) {
			r := newRealLoopRig(t)
			r.e.pin(r.tid, r.e.box(r.tid, "box-b", "c-001"))
			for _, ids := range [][]string{nil, {"CLE-07"}} {
				if err := r.st.SetRoster(context.Background(), r.tid, "box-a", ids, time.Now().Add(c.seated)); err != nil {
					t.Fatal(err)
				}
			}
			loop := r.addLoop(t, map[string]any{"prompt": c.prompt, "triggers": []string{store.LoopEveryHour}})
			r.skew.Store(int64(61 * time.Minute))
			r.e.srv.TopicLoopTickOnce(context.Background())
			if l := r.loop(t, loop); l.Awaiting != c.want || l.FiresTotal != 1 {
				t.Fatalf("on %T: %d fires, the last to %q, want 1 to %s", r.st, l.FiresTotal, l.Awaiting, c.want)
			}
		})
	}
}
