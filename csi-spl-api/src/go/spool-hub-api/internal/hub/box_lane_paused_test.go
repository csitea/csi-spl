package hub_test

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 179 3.3.2 step 1 and 7.1 (row B2, SPL-6770): lane_op paused answers
// the live lanes whose topic is paused, in the operator workspace and in the
// customer workspace that holds the topic, with the pause's who, when and
// why and issue_held: the row's issue is one the pause put on hold. A box
// narrows it to its rows; a resume ends the answer. RED CONTROL: drop the
// operator walk in laneTopicPause (answer after the own-workspace read) ->
// c-602 and c-603, whose topic is w1's, are not answered.
func TestFleetLanePaused(t *testing.T) {
	r := newWSLanesRig(t)
	ctx, now := context.Background(), time.Now().UTC()
	ps := r.e.st.(store.TopicPauseStore)
	is := r.e.st.(store.Issues)
	held, err := is.CreateIssue(ctx, store.Issue{TenantID: r.w1, Title: "work for t1", TaskID: uid.New(), Discussions: []string{r.t1}, CreatedBy: "HUM-1"}, now)
	if err != nil {
		t.Fatal(err)
	}
	wip := store.IssueWIP
	if _, err := is.UpdateIssue(ctx, r.w1, held.Number, store.IssuePatch{Status: &wip}, "HUM-1", now); err != nil {
		t.Fatal(err)
	}
	prefix, err := is.IssuePrefix(ctx, r.w1)
	if err != nil {
		t.Fatal(err)
	}
	live := uid.New()
	lobbyTopic(t, r.e, r.op, live, "## Still talking\n\nlive")
	laneAt(t, r.fleetTokensRig, "c-601", "box-a", r.opTopic, "OPS-7", now) // another prefix's key: never held
	laneAt(t, r.fleetTokensRig, "c-602", "box-a", r.t1, store.IssueKey(prefix, held.Number), now)
	laneAt(t, r.fleetTokensRig, "c-603", "box-b", r.t1, "SPL-999", now)
	laneAt(t, r.fleetTokensRig, "c-604", "box-a", live, "", now)

	paused := func(box string) map[string]hub.LaneRow {
		t.Helper()
		got := map[string]hub.LaneRow{}
		for _, l := range laneCall(t, r.opBox, action.LaneArgs{Fleet: "main", Paused: true, Box: box}).Lanes {
			got[l.AgentID] = l
		}
		return got
	}
	if got := paused(""); len(got) != 0 {
		t.Fatalf("nothing paused yet, answered %v", got)
	}
	if _, err := ps.SetTopicPaused(ctx, r.op, r.opTopic, "HUM-1", "", now, true); err != nil {
		t.Fatal(err)
	}
	if _, err := ps.SetTopicPaused(ctx, r.w1, r.t1, "HUM-7", "No need to stand by", now, true); err != nil {
		t.Fatal(err)
	}
	got := paused("")
	if len(got) != 3 || got["c-604"].AgentID != "" {
		t.Fatalf("paused lanes %v, want c-601, c-602, c-603", got)
	}
	for id, wantHeld := range map[string]bool{"c-601": false, "c-602": true, "c-603": false} {
		l := got[id]
		if _, err := time.Parse(time.RFC3339, l.TopicPausedAt); err != nil || l.IssueHeld == nil || *l.IssueHeld != wantHeld {
			t.Errorf("%s: paused_at %q held %v, want a time and %v", id, l.TopicPausedAt, l.IssueHeld, wantHeld)
		}
	}
	if l := got["c-602"]; l.TopicPausedBy != "HUM-7" || l.TopicPauseReason != "No need to stand by" {
		t.Errorf("c-602: by %q reason %q", l.TopicPausedBy, l.TopicPauseReason)
	}
	if got := paused("box-b"); len(got) != 1 || got["c-603"].AgentID == "" {
		t.Errorf("box-b paused lanes %v, want c-603 only", got)
	}
	if _, err := ps.SetTopicPaused(ctx, r.w1, r.t1, "HUM-7", "", now, false); err != nil {
		t.Fatal(err)
	}
	if got := paused(""); len(got) != 1 || got["c-601"].AgentID == "" {
		t.Errorf("after w1's resume: %v, want c-601 only", got)
	}
}

// lane_op paused naming a topic answers that topic's pause and no rows, by
// full or short id, in either workspace; a doubt answers none.
func TestFleetLaneOneTopicPaused(t *testing.T) {
	r := newWSLanesRig(t)
	ctx, now := context.Background(), time.Now().UTC()
	read := func(topic string) laneAnswerPaused {
		t.Helper()
		raw, err := action.Lane(ctx, r.opBox.cfg, action.LaneArgs{Fleet: "main", Paused: true, Topic: topic, Hub: r.opBox.c})
		if err != nil {
			t.Fatal(err)
		}
		var a laneAnswerPaused
		if err := json.Unmarshal(raw, &a); err != nil {
			t.Fatal(err)
		}
		return a
	}
	if a := read(r.opTopic); a.TopicPausedAt != "" || a.Topic != r.opTopic {
		t.Fatalf("a live topic: %+v, want its id and no pause", a)
	}
	ps := r.e.st.(store.TopicPauseStore)
	for tenant, topic := range map[string]string{r.op: r.opTopic, r.w1: r.t1} {
		if _, err := ps.SetTopicPaused(ctx, tenant, topic, "HUM-1", "hold", now, true); err != nil {
			t.Fatal(err)
		}
	}
	for name, topic := range map[string]string{"full id": r.opTopic, "short id": r.opTopic[:8], "another workspace": r.t1} {
		a := read(topic)
		if _, err := time.Parse(time.RFC3339, a.TopicPausedAt); err != nil || a.TopicPausedBy != "HUM-1" || a.TopicPauseReason != "hold" || len(a.Lanes) != 0 {
			t.Errorf("%s: %+v", name, a)
		}
	}
	for _, topic := range []string{"00000000", "spawn-share"} {
		if a := read(topic); a.TopicPausedAt != "" {
			t.Errorf("%q: pause %q, want none", topic, a.TopicPausedAt)
		}
	}
}

// Perf round 24 row 01 (SPL-7016): lane_op paused naming topics answers, in
// ONE frame, one entry per asked id in the asked order, each equal to the
// one-topic frame's answer for that id: a paused topic by full id and by
// 8-hex, a live topic, an id that is no topic; topic with topics, [] and 201
// ids answer bad_frame. RED CONTROL (parent 244fd010e4): the hub answers its
// lane list with no topics key, so the 4-entry check fails.
func TestFleetLaneTopicsPaused(t *testing.T) {
	r := newWSLanesRig(t)
	ctx, now := context.Background(), time.Now().UTC()
	live := uid.New()
	lobbyTopic(t, r.e, r.op, live, "## Still talking\n\nlive")
	ps := r.e.st.(store.TopicPauseStore)
	if _, err := ps.SetTopicPaused(ctx, r.op, r.opTopic, "HUM-1", "hold", now, true); err != nil {
		t.Fatal(err)
	}
	ids := []string{r.opTopic, r.opTopic[:8], live, uid.New()}
	got := laneTopicsCall(t, r.opBox, "paused", ids)
	if len(got) != len(ids) {
		t.Fatalf("one frame for %d ids answered %d entries: %+v", len(ids), len(got), got)
	}
	for i, id := range ids {
		raw, err := action.Lane(ctx, r.opBox.cfg, action.LaneArgs{Fleet: "main", Paused: true, Topic: id, Hub: r.opBox.c})
		if err != nil {
			t.Fatal(err)
		}
		var one laneAnswerPaused
		if err := json.Unmarshal(raw, &one); err != nil {
			t.Fatal(err)
		}
		g := got[i]
		if g.Topic != id || g.Full != one.Topic || g.TopicPausedAt != one.TopicPausedAt || g.TopicPausedBy != one.TopicPausedBy || g.TopicPauseReason != one.TopicPauseReason {
			t.Errorf("id %d %q: topics entry %+v, one-topic answer %+v", i, id, g, one)
		}
	}
	if got[0].TopicPausedBy != "HUM-1" || got[1].TopicPauseReason != "hold" || got[2].TopicPausedAt != "" || got[3].TopicPausedAt != "" {
		t.Errorf("pauses %+v, want the paused topic's on entries 0 and 1 only", got)
	}
	laneTopicsBadFrames(t, r.opBox, "paused", r.opTopic)
}

type laneAnswerPaused struct {
	Lanes            []json.RawMessage `json:"lanes"`
	Topic            string            `json:"topic"`
	TopicPausedAt    string            `json:"topic_paused_at"`
	TopicPausedBy    string            `json:"topic_paused_by"`
	TopicPauseReason string            `json:"topic_pause_reason"`
}
