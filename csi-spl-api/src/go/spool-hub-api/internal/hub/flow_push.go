package hub

import (
	"context"
	"sync"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// flowPushMax bounds one queued count: counts run one after the other, so
// one that hangs must not hold back every later push of this process.
const flowPushMax = 30 * time.Second

// flowPushes is the members whose sockets here are owed fresh Flow counts
// (SPL-9745). A count is the hub's costly read, and every mark write and
// every archived topic asks for one: a member is in the queue at most once,
// and one count runs at a time per process. A member leaves the queue BEFORE
// their count is read, so a change made while it runs queues one more count
// and the last state is always sent.
type flowPushes struct {
	mu      sync.Mutex
	queue   [][2]string // (tenant, member), in the order they were asked for
	waiting map[[2]string]bool
	running bool
}

// add queues k unless it waits already; true when the caller must start the
// worker.
func (p *flowPushes) add(k [2]string) bool {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.waiting[k] {
		return false
	}
	if p.waiting == nil {
		p.waiting = map[[2]string]bool{}
	}
	p.waiting[k] = true
	p.queue = append(p.queue, k)
	start := !p.running
	p.running = true
	return start
}

// next takes the oldest waiting member; false when the queue is empty, and
// the worker ends.
func (p *flowPushes) next() ([2]string, bool) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if len(p.queue) == 0 {
		p.queue, p.running = nil, false
		return [2]string{}, false
	}
	k := p.queue[0]
	p.queue = p.queue[1:]
	delete(p.waiting, k)
	return k, true
}

// queueFlowCounts asks for one counts-only flow frame to member's sockets
// here (pushFlowCounts), off the caller; no socket here queues nothing. It
// takes no context: the worker counts for many members, so it must not
// inherit one caller's human scope or request memo.
func (s *Server) queueFlowCounts(tenant, member string) {
	if len(s.flowSockets(tenant)[member]) == 0 || !s.flowPushes.add([2]string{tenant, member}) {
		return
	}
	go s.runFlowPushes()
}

// runFlowPushes sends the queued counts one after the other, then ends.
func (s *Server) runFlowPushes() {
	base := store.WithStatementTimeout(context.Background(), flowPushMax)
	for k, ok := s.flowPushes.next(); ok; k, ok = s.flowPushes.next() {
		one, cancel := context.WithTimeout(base, flowPushMax)
		s.pushFlowCounts(one, k[0], k[1])
		cancel()
	}
}
