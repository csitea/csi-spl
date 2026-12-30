package hubclient

import (
	"context"
	"testing"
	"time"
)

// runOnRollHub runs the daemon on h with Run's first backoff ceiling at base
// until h has seen want hellos, and returns the hello times. It fails when
// they do not come within limit.
func runOnRollHub(t *testing.T, h *rollHub, base time.Duration, want int, limit time.Duration) []time.Time {
	t.Helper()
	b, m := runBackoffBase, runBackoffMax
	runBackoffBase, runBackoffMax = base, max(base, m)
	t.Cleanup(func() { runBackoffBase, runBackoffMax = b, m })
	var logs syncBuf
	c := supersedeClient(t, h.start(t), &logs)
	c.RotateAfter = -1
	ctx, cancel := context.WithCancel(context.Background())
	ran := make(chan error, 1)
	go func() { ran <- c.Run(ctx) }()
	for deadline := time.Now().Add(limit); len(h.times()) < want && time.Now().Before(deadline); {
		time.Sleep(5 * time.Millisecond)
	}
	cancel()
	if err := <-ran; err != nil {
		t.Fatalf("Run after cancel: %v; log:\n%s", err, logs.String())
	}
	ts := h.times()
	if len(ts) < want {
		t.Fatalf("hellos %d in %v, want >= %d; log:\n%s", len(ts), limit, want, logs.String())
	}
	return ts
}

// SPL-9372: the hub ends a session 1.2 s after its welcome, its planned max
// life, and the dial's pin sync took 700 ms of that. Run counted the session
// from the end of the pin sync, read 0.5 s, under plannedMinUp, and backed
// off while sends waited. The backoff here is a minute at least, so one that
// is taken shows as a hello that never comes, on a runner of any speed.
func TestPlannedCloseAfterSlowPinSyncRedialsAtOnce(t *testing.T) {
	h := &rollHub{life: 1200 * time.Millisecond, pinsDelay: 700 * time.Millisecond}
	runOnRollHub(t, h, 2*time.Minute, 3, 30*time.Second)
}

// The guard plannedMinUp is for stays: a hub that ends each session with 1012
// right after its welcome is backed off, not redialled in a hot loop.
func TestPlannedCloseRightAfterWelcomeIsBackedOff(t *testing.T) {
	const base = 200 * time.Millisecond
	ts := runOnRollHub(t, &rollHub{life: time.Millisecond}, base, 4, 30*time.Second)
	for i := 1; i < len(ts); i++ {
		if g := ts[i].Sub(ts[i-1]); g < base/2 {
			t.Errorf("hello %d came %v after the previous one, want >= %v (a hot redial loop)", i+1, g, base/2)
		}
	}
}
