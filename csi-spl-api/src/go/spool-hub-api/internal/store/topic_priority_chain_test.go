package store

import (
	"context"
	"testing"
	"time"
)

// SPL-8085 (rdb 0390, spec 153 3.34): a topic's priority set reaches the
// whole chain in the store, on Memory and, with SPOOL_TEST_PG_DSN, on
// Postgres (the trigger topic_priority_chain). prd 2026-12-15: a lane's
// topic set to 3 while its issue, which did not link the topic, stayed 5,
// and a queued ask on dispatch-<topic8> of another workspace's topic had no
// discussion, so ranked at the default. The test's own ask is acked, not
// queued: a queue row is to name its discussion (SPL-9351).
//
// RED CONTROL: without the trigger (Postgres) or topicPriorityChainLocked
// (Memory) the lane's issue stays 5 and the ask's discussion stays "".

// chainIssue creates an open issue of tenant linking topic, at priority 5.
func chainIssue(t *testing.T, is Issues, tenant, topic string, at time.Time) Issue {
	t.Helper()
	i, err := is.CreateIssue(context.Background(), Issue{TenantID: tenant, Title: "chain", TaskID: uuid4(), CreatedBy: "HUM-1",
		Priority: 5, Discussions: []string{topic}}, at)
	if err != nil {
		t.Fatal(err)
	}
	return i
}

func TestTopicPriorityChain(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 15, 15, 0, 0, 0, time.UTC)
	const (
		topicA = "2405a5ac-0f15-457a-85ae-afc6b969cd64"
		topicB = "b0b0b0b0-0000-4000-8000-000000000002"
		other  = "c0c0c0c0-0000-4000-8000-000000000003"
		askID  = "d0d0d0d0-0000-4000-8000-000000000004"
	)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, st)
			is, ps := st.(Issues), st.(TopicPriorityStore)
			linked := chainIssue(t, is, tid, topicA, t0)
			laneOnly := chainIssue(t, is, tid, other, t0) // the prd case: its lane's topic is not one of its links
			own := chainIssue(t, is, tid, topicA, t0)
			done := chainIssue(t, is, tid, topicA, t0)
			two := chainIssue(t, is, tid, topicA, t0)
			doneLane := chainIssue(t, is, tid, other, t0)
			foreign, noUUID := chainIssue(t, is, tid, other, t0), chainIssue(t, is, tid, other, t0)
			foreign.Prefix = "ZZZ" // its lane names another workspace's key of the same number
			if _, err := st.(IssueDiscussions).LinkIssueDiscussion(ctx, tid, two.Number, topicB, "HUM-1", t0); err != nil {
				t.Fatal(err)
			}
			st5, d := 2, IssueDone
			if _, err := is.UpdateIssue(ctx, tid, own.Number, IssuePatch{Priority: &st5, PriorityOwn: true}, "c-1", t0.Add(3*time.Minute)); err != nil {
				t.Fatal(err)
			}
			if _, err := is.UpdateIssue(ctx, tid, done.Number, IssuePatch{Status: &d}, "c-1", t0); err != nil {
				t.Fatal(err)
			}
			for i, l := range []struct {
				n     Issue
				state string
				topic string
			}{{laneOnly, LaneLive, topicA}, {doneLane, LaneDone, topicA}, {foreign, LaneLive, topicA}, {noUUID, LaneLive, "dispatch-2405a5ac"}} {
				lane := FleetLane{Fleet: "main", AgentID: "CLE-" + string(rune('1'+i)), AgentBox: "box-desk", Repo: "csi-spl",
					Topic: l.topic, IssueKey: IssueKey(l.n.Prefix, l.n.Number), State: l.state}
				if _, err := st.PutFleetLane(ctx, tid, lane, "box-desk", t0); err != nil {
					t.Fatal(err)
				}
			}
			if _, _, err := st.PutFleetAsk(ctx, tid, FleetAsk{Fleet: "main", AskID: askID, Role: "orch", Kind: "task", From: "c-002@box-b",
				Topic: "dispatch-2405a5ac", Summary: "SPAWN REQUEST chain"}, "box-b", t0); err != nil {
				t.Fatal(err)
			}
			if _, err := st.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: askID, Op: AskAck, By: "c-001@sat"}, "sat", t0); err != nil {
				t.Fatal(err)
			}
			lt, err := st.(LaneTopicLinks).LaneIssueTopics(ctx, tid, nil)
			if err != nil || len(lt) != 1 || len(lt[laneOnly.Number]) != 1 || lt[laneOnly.Number][0] != topicA {
				t.Errorf("lane topics %v %v, want only issue %d -> [%s]", lt, err, laneOnly.Number, topicA)
			}
			if _, err := ps.SetTopicPriority(ctx, tid, topicB, 2, "HUM-10", t0.Add(time.Minute)); err != nil {
				t.Fatal(err)
			}
			if _, err := ps.SetTopicPriority(ctx, tid, topicA, 4, "HUM-10", t0.Add(2*time.Minute)); err != nil {
				t.Fatal(err)
			}
			prio := func(i Issue) int {
				t.Helper()
				got, err := is.GetIssue(ctx, tid, i.Number)
				if err != nil {
					t.Fatal(err)
				}
				return got.Priority
			}
			want := map[string][2]int{"linked": {prio(linked), 4}, "lane only": {prio(laneOnly), 4}, "own newer": {prio(own), 2},
				"another prefix's lane": {prio(foreign), 5}, "lane topic no uuid": {prio(noUUID), 5},
				"done": {prio(done), 5}, "two topics": {prio(two), 2}, "done lane": {prio(doneLane), 5}}
			for k, v := range want {
				if v[0] != v[1] {
					t.Errorf("after A=4: %s issue at %d, want %d", k, v[0], v[1])
				}
			}
			if _, err := ps.SetTopicPriority(ctx, tid, topicA, 1, "HUM-10", t0.Add(4*time.Minute)); err != nil {
				t.Fatal(err)
			}
			if p := prio(two); p != 1 {
				t.Errorf("after A=1: two topics issue at %d, want 1", p)
			}
			if p := prio(own); p != 1 {
				t.Errorf("after A=1 (newer than its own change): own issue at %d, want 1", p)
			}
			evs, err := st.(IssueHistories).IssueHistory(ctx, tid, laneOnly.Number, IssueHistoryReader{})
			if err != nil {
				t.Fatal(err)
			}
			last := evs[len(evs)-1]
			if last.Field != "priority" || last.Actor != "HUM-10" || last.New == nil || *last.New != "1" {
				t.Errorf("lane issue's last event %+v, want priority -> 1 by HUM-10", last)
			}
			as, err := st.ListFleetAsks(ctx, tid, "main", "orch", true, t0.Add(time.Hour))
			if err != nil || len(as) != 1 || as[0].Discussion != topicA || as[0].Priority != 1 {
				t.Fatalf("ask %+v %v, want discussion %s at priority 1", as, err, topicA)
			}
			if ids, err := st.(TopicPriorityPrefixes).SetTopicsByPrefix(ctx, tid, "2405a5ac", 2); err != nil || len(ids) != 1 || ids[0] != topicA {
				t.Fatalf("by prefix %v %v", ids, err)
			}
		})
	}
}

// SPL-8119 (grok R7 N1 of SPL-8085): rdb 0390 moves only issues with
// archived_at IS NULL, so an archived issue that links the topic, or is the
// issue of an open lane on it, keeps its priority. The Memory twin must skip
// the same rows. Read back after the unarchive, which keeps the priority.
func TestTopicPriorityChainSkipsArchived(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 17, 9, 0, 0, 0, time.UTC)
	const topic = "8119a5ac-0f15-457a-85ae-afc6b969cd64"
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, st)
			is, ps := st.(Issues), st.(TopicPriorityStore)
			live := chainIssue(t, is, tid, topic, t0)
			linked := chainIssue(t, is, tid, topic, t0)
			laned := chainIssue(t, is, tid, uuid4(), t0)
			lane := FleetLane{Fleet: "main", AgentID: "CLE-1", AgentBox: "box-desk", Repo: "csi-spl",
				Topic: topic, IssueKey: IssueKey(laned.Prefix, laned.Number), State: LaneLive}
			if _, err := st.PutFleetLane(ctx, tid, lane, "box-desk", t0); err != nil {
				t.Fatal(err)
			}
			for _, i := range []Issue{linked, laned} {
				if _, _, err := is.ArchiveIssue(ctx, tid, i.Number, "HUM-1", t0.Add(time.Minute), false); err != nil {
					t.Fatal(err)
				}
			}
			if _, err := ps.SetTopicPriority(ctx, tid, topic, 3, "HUM-10", t0.Add(2*time.Minute)); err != nil {
				t.Fatal(err)
			}
			for _, i := range []Issue{linked, laned} {
				if _, _, err := is.UnarchiveIssue(ctx, tid, i.Number, "HUM-1", t0.Add(3*time.Minute), false); err != nil {
					t.Fatal(err)
				}
			}
			for k, c := range map[string][2]int{"live": {live.Number, 3}, "archived linked": {linked.Number, 5}, "archived lane": {laned.Number, 5}} {
				got, err := is.GetIssue(ctx, tid, c[0])
				if err != nil {
					t.Fatal(err)
				}
				if got.Priority != c[1] {
					t.Errorf("%s issue %d at %d, want %d", k, c[0], got.Priority, c[1])
				}
			}
		})
	}
}
