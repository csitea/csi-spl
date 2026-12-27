package hub_test

import (
	"context"
	"net/http"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// gatedFlow counts the Flow count reads and holds each, its rows already
// read, until gate closes: what it answers is the state from BEFORE the hold.
type gatedFlow struct {
	*store.Memory
	reads, running, most atomic.Int64
	badCtx               atomic.Int64 // counts under a caller's scope or without a bound
	started              chan struct{}
	gate                 chan struct{}
}

func (g *gatedFlow) FlowRead(ctx context.Context, q store.FlowQuery) (store.FlowPage, error) {
	g.reads.Add(1)
	if _, bound := ctx.Deadline(); !bound || store.HumanOf(ctx) != "" || store.StatementTimeout(ctx) <= 0 {
		g.badCtx.Add(1)
	}
	n := g.running.Add(1)
	defer g.running.Add(-1)
	for m := g.most.Load(); n > m && !g.most.CompareAndSwap(m, n); m = g.most.Load() {
	}
	p, err := g.Memory.FlowRead(ctx, q)
	select {
	case g.started <- struct{}{}:
	default:
	}
	<-g.gate
	return p, err
}

// SPL-9745: a burst of mark writes while a member's Flow count runs costs ONE
// more count, not one per write; the writes do not wait for it, counts of two
// members do not run side by side, and the last frame carries the last state.
func TestFlowPushesJoin(t *testing.T) {
	t.Setenv("SPOOL_TEST_PG_DSN", "")
	g := &gatedFlow{started: make(chan struct{}, 1), gate: make(chan struct{})}
	open := sync.OnceFunc(func() { close(g.gate) })
	e := followEnv(t, func(o *hub.Options) {
		g.Memory = o.Store.(*store.Memory)
		o.Store = g
	})
	t.Cleanup(open)
	tid, _ := e.tenant()
	one, two := dialFlowMember(t, e, tid, "HUM-1"), dialFlowMember(t, e, tid, "HUM-2")
	wsjson.Write(context.Background(), two, map[string]any{"type": "send", "task_id": "lobby", "kind": "chat", "body": "hey @HUM-1"}) //nolint:errcheck
	readFrame(t, two, "ack")
	if f := readFrame(t, one, "flow"); countOf(f, "counts", "total") != 1 {
		t.Fatalf("CONTROL: the mention is no event: %v", f)
	}

	var wg sync.WaitGroup
	put := func(member, key string, at time.Time) {
		wg.Add(1)
		go func() {
			defer wg.Done()
			body := map[string]any{"marks": map[string]any{key: map[string]any{"ts": at.UTC().Format(time.RFC3339Nano)}}}
			if code, out := call(t, e, tid, http.MethodPut, "/v1/me/reads", member, body); code != http.StatusOK {
				t.Errorf("PUT %s: %d %v", key, code, out)
			}
		}()
	}
	now := time.Now()
	put("HUM-1", "ch:other", now) // moves no Flow count: its frame still says 1
	<-g.started
	const burst = 10
	for i := range burst {
		put("HUM-1", "f:seen", now.Add(time.Duration(i)*time.Millisecond))
	}
	put("HUM-2", "f:seen", now)
	returned := make(chan struct{})
	go func() { wg.Wait(); close(returned) }()
	select {
	case <-returned:
	case <-time.After(30 * time.Second): // reached only when the writes do wait
		t.Errorf("the mark writes wait for a running Flow count")
	}
	open()
	<-returned

	first, last := readFrame(t, one, "flow"), readFrame(t, one, "flow")
	if countOf(first, "counts", "total") != 1 || countOf(last, "counts", "total") != 0 {
		t.Errorf("frames %v then %v, want the count before the burst (1), then the last state (0)", first["counts"], last["counts"])
	}
	readFrame(t, two, "flow") // HUM-2's own count came too: the queue is empty
	if n := g.reads.Load(); n != 3 {
		t.Errorf("%d Flow counts for 1 + %d writes of HUM-1 and 1 of HUM-2, want 3", n, burst)
	}
	if m := g.most.Load(); m != 1 {
		t.Errorf("%d Flow counts ran side by side, want 1", m)
	}

	if n := g.badCtx.Load(); n != 0 {
		t.Errorf("%d Flow counts ran without a time bound or under a caller's scope", n)
	}

	// The queue starts again after it ran empty.
	put("HUM-1", "f:seen", now.Add(time.Second))
	readFrame(t, one, "flow")
	one.Close(websocket.StatusNormalClosure, "") //nolint:errcheck
}
