package hub_test

import (
	"context"
	"encoding/json"
	"fmt"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// SPL-3983 (owner HUM-10, 2026-10-27: "the discusoin has been archieved ->
// the agents should be killed / freed"): lane_op archived answers the live
// lanes whose topic is archived, in the operator workspace and in the
// customer workspace the put found the topic in; agent_box narrows it to one
// box. Memory, and Postgres under SPOOL_TEST_PG_DSN. RED CONTROL (master):
// the op was refused, "lane_op must be put or list".
func TestFleetLaneArchived(t *testing.T) {
	r := newWSLanesRig(t)
	ctx, now := context.Background(), time.Now().UTC()
	live := uid.New()
	lobbyTopic(t, r.e, r.op, live, "## Still talking\n\nlive")
	laneAt(t, r.fleetTokensRig, "c-601", "box-a", r.opTopic, "", now)
	laneAt(t, r.fleetTokensRig, "c-602", "box-a", r.t1, "", now)
	laneAt(t, r.fleetTokensRig, "c-603", "box-b", r.opTopic, "", now)
	laneAt(t, r.fleetTokensRig, "c-604", "box-a", live, "", now)
	laneAt(t, r.fleetTokensRig, "c-605", "box-a", "dispatch-5e7b15c9", "", now)

	archived := func(box string) map[string]string {
		t.Helper()
		got := map[string]string{}
		for _, l := range laneCall(t, r.opBox, action.LaneArgs{Fleet: "main", Archived: true, Box: box}).Lanes {
			got[l.AgentID] = l.TopicArchivedAt
		}
		return got
	}
	if got := archived(""); len(got) != 0 {
		t.Fatalf("nothing archived yet, answered %v", got)
	}

	// the operator's topic and w1's topic are archived; live stays live
	if _, err := r.e.st.SetArchived(ctx, r.op, r.opTopic, "HUM-1", now.Truncate(time.Second), true); err != nil {
		t.Fatal(err)
	}
	if _, err := r.e.st.SetArchived(ctx, r.w1, r.t1, "HUM-1", now.Truncate(time.Second), true); err != nil {
		t.Fatal(err)
	}
	got := archived("")
	keys := make([]string, 0, len(got))
	for k, at := range got {
		keys = append(keys, k)
		if _, err := time.Parse(time.RFC3339, at); err != nil {
			t.Errorf("%s topic_archived_at %q: %v", k, at, err)
		}
	}
	slices.Sort(keys)
	if !slices.Equal(keys, []string{"c-601", "c-602", "c-603"}) {
		t.Errorf("archived lanes %v, want c-601 (operator topic), c-602 (w1 topic), c-603", keys)
	}
	// agent_box: box-a's rows only
	if got := archived("box-a"); len(got) != 2 || got["c-601"] == "" || got["c-602"] == "" {
		t.Errorf("box-a archived lanes %v, want c-601 and c-602", got)
	}
	// a done lane is not answered
	laneAt(t, r.fleetTokensRig, "c-601", "box-a", r.opTopic, "", now)
	if _, err := lanePut(t, r.opBox, `{"agent_id":"c-601","agent_box":"box-a","topic":"`+r.opTopic+`","issue_key":"unknown","state":"done"}`); err != nil {
		t.Fatal(err)
	}
	if got := archived("box-a"); len(got) != 1 || got["c-602"] == "" {
		t.Errorf("after c-601 is done: %v, want c-602 only", got)
	}
	// unarchived: the lane is no longer answered
	if _, err := r.e.st.SetArchived(ctx, r.w1, r.t1, "HUM-1", now, false); err != nil {
		t.Fatal(err)
	}
	if got := archived("box-a"); len(got) != 0 {
		t.Errorf("after the unarchive: %v, want none", got)
	}
}

// SPL-4955 (owner HUM-10, msg 51465f86): lane_op archived naming a topic answers
// that topic's stamp and no rows, by full id or short id, in the operator
// workspace and in the customer workspace that holds it. RED CONTROL: without
// the topic branch the answer has no topic_archived_at, and the first check
// after the archive fails.
func TestFleetLaneOneTopicArchived(t *testing.T) {
	r := newWSLanesRig(t)
	ctx, now := context.Background(), time.Now().UTC()
	laneAt(t, r.fleetTokensRig, "c-601", "box-a", r.opTopic, "", now)
	read := func(topic string) laneAnswerWire {
		t.Helper()
		raw, err := action.Lane(ctx, r.opBox.cfg, action.LaneArgs{Fleet: "main", Archived: true, Topic: topic, Hub: r.opBox.c})
		if err != nil {
			t.Fatal(err)
		}
		var a laneAnswerWire
		if err := json.Unmarshal(raw, &a); err != nil {
			t.Fatal(err)
		}
		return a
	}
	if a := read(r.opTopic); a.TopicArchivedAt != "" || a.Topic != r.opTopic {
		t.Fatalf("a live topic: %+v, want its id and no stamp", a)
	}
	if _, err := r.e.st.SetArchived(ctx, r.op, r.opTopic, "HUM-1", now.Truncate(time.Second), true); err != nil {
		t.Fatal(err)
	}
	if _, err := r.e.st.SetArchived(ctx, r.w1, r.t1, "HUM-1", now.Truncate(time.Second), true); err != nil {
		t.Fatal(err)
	}
	for name, topic := range map[string]string{"full id": r.opTopic, "short id": r.opTopic[:8], "another workspace": r.t1} {
		a := read(topic)
		if _, err := time.Parse(time.RFC3339, a.TopicArchivedAt); err != nil {
			t.Errorf("%s: topic_archived_at %q: %v", name, a.TopicArchivedAt, err)
		}
		if len(a.Lanes) != 0 {
			t.Errorf("%s: %d rows, want none", name, len(a.Lanes))
		}
	}
	// a doubt never drops a row: an id that starts no topic, and a task name
	for _, topic := range []string{"00000000", "spawn-share"} {
		if a := read(topic); a.TopicArchivedAt != "" {
			t.Errorf("%q: stamp %q, want none", topic, a.TopicArchivedAt)
		}
	}
}

// Perf round 24 row 01 (SPL-7016): lane_op archived naming topics answers,
// in ONE frame, one entry per asked id in the asked order, each equal to what
// the one-topic frame answers for that id (the test sends both): an archived
// topic by full id and by 8-hex, a live topic, an id that is no topic. topic
// with topics, [] and 201 ids answer bad_frame. RED CONTROL (parent
// 244fd010e4): the hub ignores topics and answers its lane list with no
// topics key, so the 4-entry check fails.
func TestFleetLaneTopicsArchived(t *testing.T) {
	r := newWSLanesRig(t)
	ctx, now := context.Background(), time.Now().UTC()
	live := uid.New()
	lobbyTopic(t, r.e, r.op, live, "## Still talking\n\nlive")
	if _, err := r.e.st.SetArchived(ctx, r.op, r.opTopic, "HUM-1", now.Truncate(time.Second), true); err != nil {
		t.Fatal(err)
	}
	ids := []string{r.opTopic, r.opTopic[:8], live, uid.New()}
	got := laneTopicsCall(t, r.opBox, "archived", ids)
	if len(got) != len(ids) {
		t.Fatalf("one frame for %d ids answered %d entries: %+v", len(ids), len(got), got)
	}
	for i, id := range ids {
		raw, err := action.Lane(ctx, r.opBox.cfg, action.LaneArgs{Fleet: "main", Archived: true, Topic: id, Hub: r.opBox.c})
		if err != nil {
			t.Fatal(err)
		}
		var one laneAnswerWire
		if err := json.Unmarshal(raw, &one); err != nil {
			t.Fatal(err)
		}
		if g := got[i]; g.Topic != id || g.Full != one.Topic || g.TopicArchivedAt != one.TopicArchivedAt {
			t.Errorf("id %d %q: topics entry %+v, one-topic answer %+v", i, id, g, one)
		}
	}
	if got[0].TopicArchivedAt == "" || got[1].TopicArchivedAt == "" || got[2].TopicArchivedAt != "" || got[3].TopicArchivedAt != "" {
		t.Errorf("stamps %+v, want the archived topic's on entries 0 and 1 only", got)
	}
	laneTopicsBadFrames(t, r.opBox, "archived", r.opTopic)
}

// SPL-9351: w1's own box reads the stamps of w1's topics only, the operator's
// box w2's too. RED CONTROL: drop the early return of laneScope.elsewhere.
func TestLaneTopicArchivedOwnWorkspace(t *testing.T) {
	r := newWSLanesRig(t)
	mac := r.e.box(r.w1, "mbp-"+newTenantID(""))
	r.e.pin(r.w1, mac)
	for tid, topic := range map[string]string{r.w1: r.t1, r.w2: r.t2} {
		if _, err := r.e.st.SetArchived(context.Background(), tid, topic, "HUM-1", time.Now(), true); err != nil {
			t.Fatal(err)
		}
	}
	for b, wantW2 := range map[*box]bool{mac: false, r.opBox: true} {
		got := laneTopicsCall(t, b, "archived", []string{r.t1, r.t2})
		if len(got) != 2 || got[0].TopicArchivedAt == "" || (got[1].TopicArchivedAt != "") != wantW2 {
			t.Errorf("read by %s: %+v, want w1's stamp, and w2's: %v", b.id, got, wantW2)
		}
	}
}

// SPL-10081: the one-topic answer names every workspace that holds the topic,
// for a box whose own desks see nothing of it, and none of its text. RED
// CONTROL (master c9b464b3b6): the answer has no topic_workspaces.
func TestFleetLaneOneTopicWorkspaces(t *testing.T) {
	r := newWSLanesRig(t)
	ctx, now := context.Background(), time.Now().UTC()
	mac := r.e.box(r.w1, "mbp-"+newTenantID(""))
	r.e.pin(r.w1, mac)
	both, aside := uid.New(), uid.New()
	lobbyTopic(t, r.e, r.op, both, "## In two workspaces")
	putRow(t, r.e, r.w2, both, store.ChannelLobby, "HUM-1", "ALL-0", "the same id in w2", now)
	putRow(t, r.e, r.op, r.t2, "", "c-001", "c-002", "a relay on w2's topic id", now)
	putRow(t, r.e, r.op, aside, "", "c-001", "c-002", "agents only, no channel", now)
	// w1's topic is archived: its workspace still counts
	if _, err := r.e.st.SetArchived(ctx, r.w1, r.t1, "HUM-1", now, true); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		name, topic string
		b           *box
		want        []string
	}{
		{"operator topic", r.opTopic, r.opBox, []string{r.op}},
		{"archived topic of w1", r.t1, r.opBox, []string{r.w1}},
		{"two workspaces", both, r.opBox, []string{r.op, r.w2}},
		{"w2's topic with an operator relay", r.t2, r.opBox, []string{r.w2}},
		{"agent relays only", aside, r.opBox, nil},
		{"no such topic", uid.New(), r.opBox, nil},
		{"a customer's box learns no workspace", r.t2, mac, nil},
	} {
		raw, err := action.Lane(ctx, c.b.cfg, action.LaneArgs{Fleet: "main", Archived: true, Topic: c.topic, Hub: c.b.c})
		if err != nil {
			t.Fatal(err)
		}
		var a laneAnswerWire
		if err := json.Unmarshal(raw, &a); err != nil {
			t.Fatal(err)
		}
		slices.Sort(a.TopicWorkspaces)
		slices.Sort(c.want)
		if !slices.Equal(a.TopicWorkspaces, c.want) {
			t.Errorf("%s: workspaces %v, want %v", c.name, a.TopicWorkspaces, c.want)
		}
		if strings.Contains(string(raw), "secret plan") {
			t.Errorf("%s: the answer carries the topic's text: %s", c.name, raw)
		}
	}
}

// laneTopicEntry is one entry of a topics answer.
type laneTopicEntry struct {
	Topic            string `json:"topic"`
	Full             string `json:"full"`
	TopicArchivedAt  string `json:"topic_archived_at"`
	TopicPausedAt    string `json:"topic_paused_at"`
	TopicPausedBy    string `json:"topic_paused_by"`
	TopicPauseReason string `json:"topic_pause_reason"`
}

// laneTopicsCall sends ONE lane_op frame naming ids and returns its topics.
func laneTopicsCall(t *testing.T, b *box, op string, ids []string) []laneTopicEntry {
	t.Helper()
	row, _ := json.Marshal(map[string]any{"topics": ids})
	raw, err := b.c.Lane(context.Background(), op, "main", row)
	if err != nil {
		t.Fatalf("%s topics: %v", op, err)
	}
	var a struct {
		Lanes  []json.RawMessage `json:"lanes"`
		Topics []laneTopicEntry  `json:"topics"`
	}
	if err := json.Unmarshal(raw, &a); err != nil || len(a.Lanes) != 0 {
		t.Fatalf("%s topics answer %s: %v, want no rows", op, raw, err)
	}
	return a.Topics
}

// laneTopicsBadFrames: topic with topics, an empty list and 201 ids answer
// bad_frame.
func laneTopicsBadFrames(t *testing.T, b *box, op, topic string) {
	t.Helper()
	many := make([]string, 201)
	for i := range many {
		many[i] = fmt.Sprintf("%08x", i)
	}
	for name, lane := range map[string]any{
		"topic and topics": map[string]any{"topic": topic, "topics": []string{topic}},
		"empty list":       map[string]any{"topics": []string{}},
		"201 ids":          map[string]any{"topics": many},
	} {
		row, _ := json.Marshal(lane)
		if raw, err := b.c.Lane(context.Background(), op, "main", row); err == nil || !strings.Contains(err.Error(), "bad_frame") {
			t.Errorf("%s %s: answered %s, err %v, want bad_frame", op, name, raw, err)
		}
	}
}

type laneAnswerWire struct {
	Lanes           []json.RawMessage `json:"lanes"`
	Topic           string            `json:"topic"`
	TopicArchivedAt string            `json:"topic_archived_at"`
	TopicWorkspaces []string          `json:"topic_workspaces"`
}
