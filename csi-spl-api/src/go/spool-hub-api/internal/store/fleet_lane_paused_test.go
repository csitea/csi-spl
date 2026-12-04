package store

import (
	"context"
	"strings"
	"testing"
	"time"
)

// Spec 179 3.4 (rdb 0354, SPL-7196): PauseTopicLanes moves the topic's live
// lanes of one workspace to paused and back, matching the topic in any case;
// a done row, another topic's row and another workspace's row stay as they
// are; updated_at stays the box's last write; a repeat moves nothing. A box
// may never write paused itself (CheckFleetLane). On Postgres the rdb 0354
// CHECK takes the state. RED CONTROL: drop 'paused' from the 0354 CHECK ->
// the Postgres run fails the pause with a check violation.
func TestPauseTopicLanes(t *testing.T) {
	ctx := context.Background()
	t0 := time.Date(2026, 12, 3, 18, 0, 0, 0, time.UTC)
	pTask, qTask := uuid4(), uuid4()
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			op, other := newTenant(t, st), newTenant(t, st)
			put := func(tenant, agent, topic, state string) {
				t.Helper()
				l := FleetLane{Fleet: "main", AgentID: agent, AgentBox: "box-a", Topic: topic, IssueKey: "SPL-1", State: state, Files: []string{}}
				if _, err := st.PutFleetLane(ctx, tenant, l, "box-a", t0); err != nil {
					t.Fatal(err)
				}
			}
			put(op, "c-801", pTask, LaneLive)
			put(op, "c-802", qTask, LaneLive)
			put(op, "c-803", pTask, LaneDone)
			put(other, "c-804", pTask, LaneLive)
			states := func(tenant string) map[string]FleetLane {
				t.Helper()
				ls, err := st.ListFleetLanes(ctx, tenant, "main", t0.Add(time.Hour))
				if err != nil {
					t.Fatal(err)
				}
				got := map[string]FleetLane{}
				for _, l := range ls {
					got[l.AgentID] = l
				}
				return got
			}
			ps := st.(TopicPauseStore)
			for i, want := range []int{1, 0} {
				n, err := ps.PauseTopicLanes(ctx, op, strings.ToUpper(pTask), true)
				if err != nil || n != want {
					t.Fatalf("pause %d: n=%d err=%v, want %d", i, n, err, want)
				}
			}
			got := states(op)
			if got["c-801"].State != LanePaused || got["c-802"].State != LaneLive || got["c-803"].State != LaneDone {
				t.Fatalf("after pause: %v", got)
			}
			if !got["c-801"].UpdatedAt.Equal(t0) {
				t.Errorf("updated_at %v, want the box's write %v", got["c-801"].UpdatedAt, t0)
			}
			if s := states(other)["c-804"].State; s != LaneLive {
				t.Errorf("other workspace's lane %s, want live", s)
			}
			if n, err := ps.PauseTopicLanes(ctx, op, pTask, false); err != nil || n != 1 {
				t.Fatalf("resume: n=%d err=%v, want 1", n, err)
			}
			if s := states(op)["c-801"].State; s != LaneLive {
				t.Errorf("after resume c-801 %s, want live", s)
			}
			if _, err := ps.PauseTopicLanes(ctx, op, "dispatch-1234abcd", true); err != ErrBadTopicTask {
				t.Errorf("non-uuid task: %v, want ErrBadTopicTask", err)
			}
		})
	}
}

func TestCheckFleetLaneRefusesPausedFromABox(t *testing.T) {
	l := FleetLane{Fleet: "main", AgentID: "c-801", AgentBox: "box-a", Topic: uuid4(), IssueKey: "SPL-1", State: LanePaused}
	if CheckFleetLane(l) == "" {
		t.Fatal("a put of paused passed the check; only the hub stores paused")
	}
	if !LaneOpen(LaneLive) || !LaneOpen(LanePaused) || LaneOpen(LaneDone) {
		t.Fatal("LaneOpen: live and paused are open, done is not")
	}
}
