package hub_test

import (
	"context"
	"net/http"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/edge"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
)

// fakeClock is the hub's Options.Now, moved by the test.
type fakeClock struct {
	mu sync.Mutex
	t  time.Time
}

func (c *fakeClock) now() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.t
}

func (c *fakeClock) add(d time.Duration) {
	c.mu.Lock()
	c.t = c.t.Add(d)
	c.mu.Unlock()
}

const unroutedAfter = time.Minute

// unroutedEnv is a hub with the un-routed watch at after (0 = off) on a fake
// clock, and one tenant with a box socket and a browser socket open.
func unroutedEnv(t *testing.T, after time.Duration) (e *env, clk *fakeClock, tn string, sockets []*websocket.Conn) {
	t.Helper()
	clk = &fakeClock{t: time.Now()}
	// PingInterval 10 min: the presence stamp's TTL (2 intervals) outlasts
	// the clock moves, so the roster's online is decided by the close alone
	e = newEnv(t, func(o *hub.Options) {
		o.ViewDoor = hub.ViewDoorOff
		o.Now = clk.now
		o.UnroutedAfter = after
		o.PingInterval = 10 * time.Minute
	})
	tn, _ = e.tenant()
	b := e.box(tn, "box-a", "CLE-07")
	e.pin(tn, b)
	box := boxHello(t, e, tn, b)
	wui, st := e.dialWS(tn, edge.PathWUIWS, nil)
	if st != http.StatusSwitchingProtocols {
		t.Fatalf("wui socket refused %d", st)
	}
	if err := wsjson.Write(context.Background(), wui, map[string]string{"type": "hello"}); err != nil {
		t.Fatal(err)
	}
	// the browser socket is registered after its hello is handled: wait for
	// both, or a look under load counts only the box (pre-push, SPL-7025)
	for end := time.Now().Add(5 * time.Second); e.srv.OpenSockets() < 2; time.Sleep(5 * time.Millisecond) {
		if time.Now().After(end) {
			t.Fatalf("%d of 2 sockets registered after 5 s", e.srv.OpenSockets())
		}
	}
	return e, clk, tn, []*websocket.Conn{box, wui}
}

// routed makes one request as Cloud Run's front end delivers it (the tenant
// host); probe makes the container's liveness probe (GET /healthz on a
// loopback host).
func routed(t *testing.T, e *env, tn string) {
	t.Helper()
	resp, err := e.client.Get(e.url(tn) + "/version")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
}

func probe(t *testing.T, e *env) {
	t.Helper()
	resp, err := http.Get(e.ts.URL + "/healthz")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
}

// SPL-7025 (SPL-6957 finding 1): no routed request for UnroutedAfter while
// sockets are open closes every one with 1012 unrouted, the liveness probe
// notwithstanding, and the box still reads online (rotateGrace, no flap).
// CONTROL: the watch off (0), the same socket stays open.
func TestUnroutedClosesEverySocket(t *testing.T) {
	off, clk0, _, _ := unroutedEnv(t, 0)
	clk0.add(10 * unroutedAfter)
	if n := off.srv.CloseIfUnrouted(); n != 0 {
		t.Fatalf("control: the watch off closed %d sockets", n)
	}
	if n := off.srv.OpenSockets(); n != 2 {
		t.Fatalf("control: with the watch off %d of 2 sockets are open", n)
	}

	e, clk, tn, sockets := unroutedEnv(t, unroutedAfter)
	clk.add(unroutedAfter - time.Second)
	probe(t, e)
	if n := e.srv.CloseIfUnrouted(); n != 0 {
		t.Fatalf("closed %d sockets %s before the window ended", n, time.Second)
	}
	clk.add(time.Second)
	if n := e.srv.CloseIfUnrouted(); n != 2 {
		t.Fatalf("closed %d sockets after %s with only the probe, want 2: a probe must not read as routed", n, unroutedAfter)
	}
	for i, c := range sockets {
		code, why, closed := closeOf(c, 2*time.Second)
		if !closed || code != websocket.StatusServiceRestart || why != hub.CloseUnrouted {
			t.Fatalf("socket %d: close = %v %d %q, want 1012 %q", i, closed, code, why, hub.CloseUnrouted)
		}
	}
	time.Sleep(50 * time.Millisecond)
	if !rosterOnline(t, e, tn)["box-a"] {
		t.Fatal("box-a reads offline right after its unrouted close: a planned redial flaps presence")
	}
}

// A routed request inside the window restarts it: an instance that still
// gets requests never closes its sockets.
func TestUnroutedRequestResetsWindow(t *testing.T) {
	e, clk, tn, _ := unroutedEnv(t, unroutedAfter)
	clk.add(unroutedAfter - time.Second)
	routed(t, e, tn)
	clk.add(unroutedAfter - time.Second)
	if n := e.srv.CloseIfUnrouted(); n != 0 {
		t.Fatalf("closed %d sockets %s after a routed request", n, unroutedAfter-time.Second)
	}
	// counted, not read: a Read that times out closes the socket itself
	if n := e.srv.OpenSockets(); n != 2 {
		t.Fatalf("%d of 2 sockets open on a routed instance", n)
	}
	clk.add(time.Second)
	if n := e.srv.CloseIfUnrouted(); n != 2 {
		t.Fatalf("closed %d sockets a full window after the last routed request, want 2", n)
	}
}

// A quiet instance with no socket is left alone: nothing to close, no line.
func TestUnroutedNoSocketsNothing(t *testing.T) {
	clk := &fakeClock{t: time.Now()}
	e := newEnv(t, func(o *hub.Options) { o.Now = clk.now; o.UnroutedAfter = unroutedAfter })
	clk.add(10 * unroutedAfter)
	if n := e.srv.CloseIfUnrouted(); n != 0 {
		t.Fatalf("closed %d sockets on an instance with none", n)
	}
}

// RunUnroutedWatch returns at once when the watch is off, so its supervisor
// does not spin.
func TestUnroutedWatchOffReturns(t *testing.T) {
	e := newEnv(t)
	done := make(chan struct{})
	go func() { e.srv.RunUnroutedWatch(context.Background()); close(done) }()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("RunUnroutedWatch with UnroutedAfter 0 did not return")
	}
}
