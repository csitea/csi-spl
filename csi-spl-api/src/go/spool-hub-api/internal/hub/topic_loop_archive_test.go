package hub_test

import (
	"context"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 182 v0.15 (owner msg f7fdb13e): archiving a topic, by any path,
// pauses every loop of it and keeps the rows; unarchiving resumes none, so
// neither a due timer nor an agent reply fires one until a member resumes
// it by hand. On store.Memory, and Postgres under SPOOL_TEST_PG_DSN.
// Controls: drop the pauseTopicLoops call on a path and its case turns red.
// SPL-7015: every trigger kind is paused, a timer, an agent reply, a human
// reply and an idle timer already armed, and the pause is one store call:
// TestTopicLoopArchivePausesAllOrNone.

// archiveLoopCase archives the rig's topic one way and unarchives it.
type archiveLoopCase struct {
	name      string
	lobby     bool // the topic is a #lobby card HUM-1 started (the WUI path)
	archive   func(t *testing.T, r *realLoopRig)
	unarchive func(t *testing.T, r *realLoopRig)
}

func (r *realLoopRig) cardID(t *testing.T) string {
	t.Helper()
	rows, err := r.st.ViewTopic(context.Background(), r.tid, store.TopicMsgQuery{TaskID: r.task, Limit: 1, Now: time.Now()})
	if err != nil || len(rows) == 0 {
		t.Fatalf("opening card: %v", err)
	}
	return rows[0].MsgID
}

func (r *realLoopRig) wuiArchive(t *testing.T, method string) {
	t.Helper()
	if code, out := call(t, r.e, r.tid, method, "/v1/messages/"+r.cardID(t)+"/archive", "HUM-1", nil); code != http.StatusOK {
		t.Fatalf("%s archive: %d %v", method, code, out)
	}
}

func (r *loopRig) boxArchive(t *testing.T, unarchive bool) {
	t.Helper()
	if _, err := action.Archive(context.Background(), r.a.cfg, action.ArchiveArgs{TaskID: r.task, As: "CLE-07", Unarchive: unarchive, Hub: r.a.c}); err != nil {
		t.Fatalf("box archive (unarchive %v): %v", unarchive, err)
	}
}

func TestTopicLoopArchivePausesUnarchiveResumesNone(t *testing.T) {
	for _, c := range []archiveLoopCase{
		{"wui", true,
			func(t *testing.T, r *realLoopRig) { r.wuiArchive(t, http.MethodPut) },
			func(t *testing.T, r *realLoopRig) { r.wuiArchive(t, http.MethodDelete) }},
		{"box", false,
			func(t *testing.T, r *realLoopRig) { r.boxArchive(t, false) },
			func(t *testing.T, r *realLoopRig) { r.boxArchive(t, true) }},
	} {
		t.Run(c.name, func(t *testing.T) {
			r := newRealLoopRig(t)
			if c.lobby {
				r.lobbyTopic(t)
			}
			ctx := context.Background()
			timer := r.addLoop(t, map[string]any{"prompt": "status?", "triggers": []string{store.LoopEveryHour}})
			reply := r.addLoop(t, loopBody(store.LoopAfterAgentReply))
			human := r.addLoop(t, loopBody(store.LoopAfterHumanReply))
			idle := r.addLoop(t, map[string]any{"prompt": "nudge the agent", "triggers": []string{store.LoopNoReplyAfterHuman}, "idle_min": 15})
			all := []string{timer, reply, human, idle}
			w := dialMember(t, r.e, r.tid, "Owner", "HUM-1")
			r.wuiPost(t, w, uuidV4(), "", "is the hub back?") // arms the idle timer
			r.wuiBarrier(t, w)
			if l := r.loop(t, idle); l.IdleDueAt.IsZero() {
				t.Fatalf("a human post armed no idle timer: %+v", l)
			}
			fired := map[string]int{}
			for _, id := range all {
				fired[id] = r.loop(t, id).FiresTotal
			}
			c.archive(t, r)
			for _, id := range all {
				if l := r.loop(t, id); l.State != store.TopicLoopPaused || l.Prompt == "" || len(l.Triggers) != 1 || !l.IdleDueAt.IsZero() {
					t.Fatalf("archived topic: loop %s is %+v, want paused with its prompt and trigger, no idle timer", id, l)
				}
			}
			c.unarchive(t, r)
			post := r.agentSay(t, r.task, "ALL-0", "the deploy is back")
			r.barrier(t)
			humanPost := uuidV4()
			r.wuiPost(t, w, humanPost, "", "thanks, all good?")
			r.wuiBarrier(t, w)
			r.skew.Store(int64(61 * time.Minute))
			r.e.srv.TopicLoopTickOnce(ctx)
			for _, id := range all {
				if l := r.loop(t, id); l.State != store.TopicLoopPaused || l.FiresTotal != fired[id] {
					t.Fatalf("unarchived topic: loop %s is %+v, want paused and fired no more than %d", id, l, fired[id])
				}
			}
			if n := r.prompts(t, reply, []string{post}) + r.prompts(t, human, []string{humanPost}); n != 0 {
				t.Fatalf("a reply after unarchive fired %d prompts", n)
			}
			// A member resumes the timer by hand; then it fires again.
			if code, out := call(t, r.e, r.tid, http.MethodPut, "/v1/topics/"+r.task+"/loops/"+timer, "HUM-1", map[string]any{"state": "on"}); code != http.StatusOK {
				t.Fatalf("resume: %d %v", code, out)
			}
			r.skew.Store(int64(122 * time.Minute))
			r.e.srv.TopicLoopTickOnce(ctx)
			if l := r.loop(t, timer); l.FiresTotal != 1 {
				t.Fatalf("resumed timer fired %d times, want 1", l.FiresTotal)
			}
		})
	}
}

// SPL-7015 (spec 182 4.5): the archive pauses the topic's loops in one store
// call, so a failure leaves no loop on beside paused ones, and the archive
// still answers. Red control: pause loop by loop with EditTopicLoop (the
// code before SPL-7015) and the failed edit leaves that loop on.
func TestTopicLoopArchivePausesAllOrNone(t *testing.T) {
	r := newLoopRig(t)
	ids := []string{
		r.addLoop(t, map[string]any{"prompt": "status?", "triggers": []string{store.LoopEveryHour}}),
		r.addLoop(t, loopBody(store.LoopAfterAgentReply)),
		r.addLoop(t, loopBody(store.LoopAfterHumanReply)),
	}
	states := func() map[string]int {
		r.d.mu.Lock()
		defer r.d.mu.Unlock()
		n := map[string]int{}
		for _, id := range ids {
			n[r.d.loops[id].State]++
		}
		return n
	}
	set := func(failEdit string, failPause bool, state string) {
		r.d.mu.Lock()
		defer r.d.mu.Unlock()
		r.d.failEdit, r.d.failPause = failEdit, failPause
		for _, id := range ids {
			r.d.loops[id].State = state
		}
	}
	set(ids[1], false, store.TopicLoopOn)
	r.boxArchive(t, false)
	if got := states(); got[store.TopicLoopPaused] != len(ids) {
		t.Fatalf("an edit failure on one loop: states %v, want all %d paused", got, len(ids))
	}
	r.boxArchive(t, true)
	set("", true, store.TopicLoopOn)
	r.boxArchive(t, false) // a failed pause still answers
	if got := states(); got[store.TopicLoopOn] != len(ids) {
		t.Fatalf("a failed pause: states %v, want none paused (all or none)", got)
	}
}
