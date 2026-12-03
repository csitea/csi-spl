package hub_test

import (
	"context"
	"crypto/ed25519"
	"encoding/json"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 179 3.4 (SPL-7196, rdb 0350; owner HUM-10, t1 8ed88c16: "queued and
// paused are different statuses"): the topic's Pause moves its lanes to the
// state paused, in the operator workspace where the fleet's lanes are, also
// for a topic of a customer workspace; a box's live re-put keeps paused; the
// box wire still reads state live (lane_state paused) and a list of live
// answers it; the lanes view shows paused even when the lane is stale (a
// stopped lane burns no tokens); Resume puts it back to live. Another
// topic's lane stays live. RED CONTROL: drop the pauseTopicLanes call in
// pauseTopic -> c-701 reads live after the pause.
func TestLaneStatePausedFollowsTopicPause(t *testing.T) {
	now := fixtureAt()
	_, key, _ := ed25519.GenerateKey(nil)
	r := newWSLanesRig(t, func(o *hub.Options) {
		o.WUIKey = key
		o.Now = func() time.Time { return now }
	})
	ctx := context.Background()
	laneAt(t, r.fleetTokensRig, "c-701", r.opBox.id, r.t1, "SPL-701", now.Add(-3*time.Hour))
	laneAt(t, r.fleetTokensRig, "c-702", r.opBox.id, r.t2, "SPL-702", now)

	stored := func() map[string]string {
		t.Helper()
		ls, err := r.e.st.ListFleetLanes(ctx, r.op, "main", now)
		if err != nil {
			t.Fatal(err)
		}
		got := map[string]string{}
		for _, l := range ls {
			got[l.AgentID] = l.State
		}
		return got
	}
	listed := func(state string) map[string]hub.LaneRow {
		t.Helper()
		got := map[string]hub.LaneRow{}
		for _, l := range laneCall(t, r.opBox, action.LaneArgs{Fleet: "main", ListState: state}).Lanes {
			got[l.AgentID] = l
		}
		return got
	}
	viewed := func() map[string]string {
		t.Helper()
		code, body := call(t, r.e, r.op, http.MethodGet, fleetLanesPath, r.admin, nil)
		if code != http.StatusOK {
			t.Fatalf("fleet-lanes: %d %v", code, body)
		}
		raw, _ := json.Marshal(body)
		var v struct {
			Lanes []struct {
				AgentID string `json:"agent_id"`
				State   string `json:"state"`
			} `json:"lanes"`
		}
		if err := json.Unmarshal(raw, &v); err != nil {
			t.Fatal(err)
		}
		got := map[string]string{}
		for _, l := range v.Lanes {
			got[l.AgentID] = l.State
		}
		return got
	}

	if code, out := call(t, r.e, r.w1, http.MethodPut, pausePath(r.t1), r.w1Admin, nil); code != http.StatusOK {
		t.Fatalf("pause w1 topic: %d %v", code, out)
	}
	if got := stored(); got["c-701"] != store.LanePaused || got["c-702"] != store.LaneLive {
		t.Fatalf("after pause stored %v, want c-701 paused, c-702 live", got)
	}
	got := listed(store.LaneLive)
	if l := got["c-701"]; l.State != store.LaneLive || l.LaneState != store.LanePaused {
		t.Errorf("list live: c-701 state %q lane_state %q, want live and paused", l.State, l.LaneState)
	}
	if l := got["c-702"]; l.State != store.LaneLive || l.LaneState != store.LaneLive {
		t.Errorf("list live: c-702 state %q lane_state %q, want live and live", l.State, l.LaneState)
	}
	if got := listed(store.LanePaused); len(got) != 1 || got["c-701"].AgentID == "" {
		t.Errorf("list paused: %v, want c-701 only", got)
	}
	if got := viewed(); got["c-701"] != store.LanePaused || got["c-702"] != store.LaneLive {
		t.Errorf("lanes view %v, want c-701 paused (stale but stopped), c-702 live", got)
	}

	// The box re-puts the lane live (a spawn retry, a backfill): it stays paused.
	put := laneCall(t, r.opBox, action.LaneArgs{Fleet: "main", Agent: "c-701", Box: r.opBox.id, Topic: r.t1, Issue: "SPL-701"})
	if len(put.Lanes) != 1 || put.Lanes[0].LaneState != store.LanePaused || put.Lanes[0].State != store.LaneLive {
		t.Fatalf("re-put answer %+v, want state live, lane_state paused", put.Lanes)
	}
	if got := stored(); got["c-701"] != store.LanePaused {
		t.Fatalf("after re-put stored %v, want c-701 paused", got)
	}

	if code, out := call(t, r.e, r.w1, http.MethodDelete, pausePath(r.t1), r.w1Admin, nil); code != http.StatusOK {
		t.Fatalf("resume w1 topic: %d %v", code, out)
	}
	if got := stored(); got["c-701"] != store.LaneLive || got["c-702"] != store.LaneLive {
		t.Fatalf("after resume stored %v, want both live", got)
	}
	// The close still writes done, and a done row is never paused.
	laneCall(t, r.opBox, action.LaneArgs{Fleet: "main", Agent: "c-701", Box: r.opBox.id, Topic: r.t1, Issue: "SPL-701", State: store.LaneDone})
	if code, out := call(t, r.e, r.w1, http.MethodPut, pausePath(r.t1), r.w1Admin, nil); code != http.StatusOK {
		t.Fatalf("pause again: %d %v", code, out)
	}
	if got := stored(); got["c-701"] != store.LaneDone {
		t.Fatalf("a closed lane under a pause: %v, want done", got)
	}
}

// laneListKeeps, on the box wire: a list asking live answers the open rows,
// done only the closed, and a state the hub does not know is refused.
func TestLaneListPausedStateFilter(t *testing.T) {
	r := newWSLanesRig(t)
	cfg := r.opBox.cfg
	_, err := action.Lane(context.Background(), cfg, action.LaneArgs{Hub: r.opBox.c, Fleet: "main", ListState: "queued"})
	if err == nil {
		t.Fatal("list state queued: no error, want refused")
	}
}
