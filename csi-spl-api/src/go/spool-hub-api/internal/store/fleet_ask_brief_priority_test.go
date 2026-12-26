package store

import (
	"context"
	"testing"
	"time"
)

// SPL-8975 (spec 150 row B10b, rdb 0413): a queued ask ranks by its brief's
// Priority: (BriefPriority) where its discussion has none, and by the less
// urgent of the two where both are set: a brief never ranks a row above its
// discussion (P1 brief in a P3 discussion stays P3), and a P2 brief in a P1
// discussion is not held as a P1 (ask 94e5da68). The operator's own priority
// still wins by its time. A queue op with no brief priority keeps the stored
// one. Run on Memory and Postgres.
func TestFleetAskBriefPriority(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 22, 9, 0, 0, 0, time.UTC)
	const (
		dP1    = "8975d15c-0000-4000-8000-000000000001" // a discussion set to 1
		dP3    = "8975d15c-0000-4000-8000-000000000003" // a discussion set to 3
		dUnset = "8975d15c-0000-4000-8000-000000000009" // a discussion nobody set
	)
	type row struct {
		key, disc   string
		brief       int
		prio        int
		source, why string
	}
	rows := []row{
		{"noDiscP2", testDisc, 2, 2, AskPrioBrief, "a discussion nobody set: the brief's Priority: 2, not the default 3 (SPL-8962, SPL-8972)"},
		{"unsetP4", dUnset, 4, 4, AskPrioBrief, "a discussion with no priority: the brief's"},
		{"p1DiscP2", dP1, 2, 2, AskPrioBrief, "a P2 brief in a P1 discussion is queued at 2, never held as a P1 (94e5da68)"},
		{"p3DiscP1", dP3, 1, 3, AskPrioDiscussion, "a P1 brief never ranks above its P3 discussion"},
		{"p1DiscP1", dP1, 1, 1, AskPrioDiscussion, "a tie: the discussion's"},
		{"noDiscNone", testDisc, 0, unsetTopicPriority, AskPrioDefault, "no brief priority, a discussion nobody set: the default"},
		{"p3DiscNone", dP3, 0, 3, AskPrioDiscussion, "no brief priority: the discussion's"},
	}
	ids := map[string]string{}
	for i, r := range rows {
		ids[r.key] = "8975a5c0-0000-4000-8000-00000000000" + string(rune('1'+i))
	}
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, st)
			for p, d := range map[int]string{1: dP1, 3: dP3} {
				if _, err := st.(TopicPriorityStore).SetTopicPriority(ctx, tid, d, p, "HUM-10", t0); err != nil {
					t.Fatal(err)
				}
			}
			at := t0.Add(time.Minute)
			for _, r := range rows {
				if _, _, err := st.PutFleetAsk(ctx, tid, FleetAsk{Fleet: "main", AskID: ids[r.key], Role: "orch", Kind: "task", From: "c-002@box-b",
					Topic: "dispatch-8975d15c", Discussion: r.disc, Summary: "SPAWN REQUEST " + r.key}, "box-b", at); err != nil {
					t.Fatal(err)
				}
				got, err := st.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: ids[r.key], Op: AskQueue, By: "c-001@sat", Class: "bug",
					BriefPriority: r.brief, IssueKey: "SPL-1"}, "sat", at)
				if err != nil || got.BriefPriority != r.brief {
					t.Fatalf("queue %s: brief priority %d, want %d: %v", r.key, got.BriefPriority, r.brief, err)
				}
			}
			list := func(at time.Time) map[string]FleetAsk {
				t.Helper()
				as, err := st.ListFleetAsks(ctx, tid, "main", "orch", false, at)
				if err != nil {
					t.Fatal(err)
				}
				out := map[string]FleetAsk{}
				for k, id := range ids {
					for _, a := range as {
						if a.AskID == id {
							out[k] = a
						}
					}
				}
				return out
			}
			got := list(t0.Add(time.Hour))
			for _, r := range rows {
				if g := got[r.key]; g.Priority != r.prio || g.PrioritySource != r.source || g.BriefPriority != r.brief {
					t.Errorf("%s: priority %d (%s, brief %d), want %d (%s): %s", r.key, g.Priority, g.PrioritySource, g.BriefPriority, r.prio, r.source, r.why)
				}
			}
			if got["noDiscP2"].Position >= got["noDiscNone"].Position {
				t.Errorf("the P2 brief row at %d is not ahead of the default-3 row at %d", got["noDiscP2"].Position, got["noDiscNone"].Position)
			}

			// a queue op again (a stalled placement) with no brief priority keeps the stored one
			if _, err := st.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: ids["noDiscP2"], Op: AskAck, By: "c-001@sat"}, "sat", t0.Add(2*time.Hour)); err != nil {
				t.Fatal(err)
			}
			if g, err := st.UpdateFleetAsk(ctx, tid, AskUpdate{Fleet: "main", AskID: ids["noDiscP2"], Op: AskQueue, By: "c-001@sat"}, "sat", t0.Add(2*time.Hour)); err != nil || g.BriefPriority != 2 {
				t.Fatalf("requeue: brief priority %d, want 2 kept: %v", g.BriefPriority, err)
			}

			// the operator's own priority, set later, wins over the brief's
			if _, err := st.(FleetAskOrder).SetFleetAskPriority(ctx, tid, AskPrioritySet{Fleet: "main", AskID: ids["p1DiscP2"], By: "HUM-10", Priority: 5}, t0.Add(3*time.Hour)); err != nil {
				t.Fatal(err)
			}
			if g := list(t0.Add(4 * time.Hour))["p1DiscP2"]; g.Priority != 5 || g.PrioritySource != AskPrioOwn {
				t.Errorf("own priority over the brief: %d (%s), want 5 (own)", g.Priority, g.PrioritySource)
			}
		})
	}
}

// CheckAskBriefPriority: 0 (none) or 1..5, on a queue op only.
func TestCheckAskBriefPriority(t *testing.T) {
	for _, c := range []struct {
		op   string
		p    int
		fine bool
	}{
		{AskQueue, 0, true}, {AskQueue, 1, true}, {AskQueue, 5, true},
		{AskQueue, 6, false}, {AskQueue, -1, false}, {AskAck, 2, false}, {AskAck, 0, true},
	} {
		if why := CheckAskBriefPriority(c.op, c.p); (why == "") != c.fine {
			t.Errorf("CheckAskBriefPriority(%s, %d) = %q, fine %v", c.op, c.p, why, c.fine)
		}
	}
}
