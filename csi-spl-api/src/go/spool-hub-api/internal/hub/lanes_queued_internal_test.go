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
