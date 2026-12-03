package hub_test

import (
	"context"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-7187 (spec 179 3.3.2 step 5): each lane_op paused row carries
// pause_stop_after_min of the PAUSED TOPIC's workspace, not the asking box's:
// w1 set 25, so its lanes read 25; the operator workspace kept the default 17.
// RED CONTROL: read the setting of x.tenant (the session) instead of
// lp.tenant -> c-602 and c-603 read 17.
func TestFleetLanePausedStopAfter(t *testing.T) {
	r := newWSLanesRig(t)
	ctx, now := context.Background(), time.Now().UTC()
	ps := r.e.st.(store.TopicPauseStore)
	kv := r.e.st.(store.TenantKV)
	if _, err := kv.SetTenantSettings(ctx, r.w1, store.TenantSettingsPatch{Set: map[string]any{store.PauseStopKey: 25}}); err != nil {
		t.Fatal(err)
	}
	laneAt(t, r.fleetTokensRig, "c-601", "box-a", r.opTopic, "", now)
	laneAt(t, r.fleetTokensRig, "c-602", "box-a", r.t1, "SPL-998", now)
	laneAt(t, r.fleetTokensRig, "c-603", "box-b", r.t1, "SPL-999", now)
	if _, err := ps.SetTopicPaused(ctx, r.op, r.opTopic, "HUM-1", "", now, true); err != nil {
		t.Fatal(err)
	}
	if _, err := ps.SetTopicPaused(ctx, r.w1, r.t1, "HUM-7", "", now, true); err != nil {
		t.Fatal(err)
	}
	got := map[string]int{}
	for _, l := range laneCall(t, r.opBox, action.LaneArgs{Fleet: "main", Paused: true}).Lanes {
		got[l.AgentID] = l.PauseStopAfterMin
	}
	want := map[string]int{"c-601": store.PauseStopMinutesDefault, "c-602": 25, "c-603": 25}
	for id, n := range want {
		if got[id] != n {
			t.Errorf("%s: pause_stop_after_min %d, want %d (all: %v)", id, got[id], n, got)
		}
	}
}

// The setting's range: 1..1440, default 17; 0 and 1441 are refused, so no
// workspace can turn the stop off or push it past a day.
func TestPauseStopSettingRange(t *testing.T) {
	d, ok := store.LookupTenantSetting(store.PauseStopKey)
	if !ok || d.Default != 17 || d.Min != 1 || d.Max != 1440 {
		t.Fatalf("pause_stop_after_min registered %v %+v, want default 17, 1..1440", ok, d)
	}
	for _, bad := range []any{0, 1441, -1, "17", true} {
		if err := (store.TenantSettingsPatch{Set: map[string]any{store.PauseStopKey: bad}}).Check(); err == nil {
			t.Errorf("%v accepted, want refused", bad)
		}
	}
	for _, good := range []any{1, 17, 1440} {
		if err := (store.TenantSettingsPatch{Set: map[string]any{store.PauseStopKey: good}}).Check(); err != nil {
			t.Errorf("%v refused: %v", good, err)
		}
	}
}
