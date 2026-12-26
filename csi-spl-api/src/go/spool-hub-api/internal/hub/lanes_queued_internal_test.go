package hub

import (
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// C158, the row alone: a queued ask with no discussion is locked for that
// reason. RED CONTROL: without queuedRow's Discussion == "" branch it says operator_queue.
func TestQueuedRowPrioLock(t *testing.T) {
	for disc, want := range map[string]string{"": queuedPrioLockNoDiscussion, "d1": queuedPrioLockOperator} {
		if v := queuedRow(store.FleetAsk{Discussion: disc}, "", time.Now()); v.PrioLock != want {
			t.Errorf("C158 discussion %q: lock %q, want %q", disc, v.PrioLock, want)
		}
	}
}

// C189, the row alone: a live lane with no discussion is locked for that
// reason. Its point is the missing link, so it keeps store.LaneUnknown, as an
// old row does; an open lane is no longer put so (SPL-9351). RED CONTROL:
// without liveDiscussion's Discussion == "" branch it says other_workspace.
func TestLiveRowPrioLock(t *testing.T) {
	titles := map[string]store.DiscussionState{"d1": {}}
	for topic, want := range map[string]string{store.LaneUnknown: queuedPrioLockNoDiscussion,
		"d1": queuedPrioLockOperator, "d2": queuedPrioLockElsewhere} {
		v := fleetLaneViewJSON{AgentID: "c-663"}
		if liveDiscussion(&v, store.FleetLane{Topic: topic}, titles); v.PrioLock != want {
			t.Errorf("C189 topic %q: lock %q, want %q", topic, v.PrioLock, want)
		}
	}
}
