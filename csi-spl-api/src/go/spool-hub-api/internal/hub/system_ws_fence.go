package hub

import (
	"context"
	"time"

	"github.com/coder/websocket"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// A browser socket on the system tenant re-checks its seat (SPL-8295 R7 W1).
// There losing admin is losing membership, yet an open socket was checked
// once, at its open: a demoted admin kept receiving the topic's messages
// until the socket's max life (5 min). A role change made by the store or an
// operator's shell action closes no socket, so the socket checks itself: on
// every frame that carries a message's text (message, flow, edit, merge,
// move), and every systemRecheck for the others (reactions, presence).

// systemRecheck is how often an open system socket re-reads its seat.
const systemRecheck = 15 * time.Second

// CloseSystemFenced is the reason of the 1008 close a system socket gets once
// its human is no admin of system any more; the browser's redial then meets
// the 403 not_allowed door.
const CloseSystemFenced = "not_allowed"

// systemSeatGone reports whether c is a system socket whose human no longer
// holds the seat. A store error counts as gone: the door fails closed.
func (s *Server) systemSeatGone(ctx context.Context, c *wuiConn) bool {
	if c.tenant != store.SystemTenant {
		return false
	}
	if c.member == "" { // the door-off rig only; a live system socket always has a member
		return s.o.ViewDoor != ViewDoorOff
	}
	// no memo: a frame's memo answers from the 5 s door cache, which an
	// operator's SQL demotion or another hub instance's write never clears
	_, err := s.access(store.WithoutMemo(ctx), c.member, c.tenant)
	return err != nil
}

// systemSeatWatch closes c with 1008 not_allowed once its seat is gone,
// checking every systemRecheck. It returns the watch's stop, to be deferred;
// a socket of any other tenant arms nothing.
func (s *Server) systemSeatWatch(ctx context.Context, c *wuiConn) func() {
	if c.tenant != store.SystemTenant {
		return func() {}
	}
	t := time.NewTicker(systemRecheck)
	done := make(chan struct{})
	go func() {
		defer t.Stop()
		for {
			select {
			case <-done:
				return
			case <-t.C:
				if s.systemSeatGone(ctx, c) {
					c.close(websocket.StatusPolicyViolation, CloseSystemFenced)
					return
				}
			}
		}
	}()
	return func() { close(done) }
}

// dropSystemFenced keeps the targets of a system fan-out whose seat still
// holds and closes the others, so a message never reaches a demoted admin.
// It runs once per message, and only on the system tenant, where every
// socket is an admin's: a handful of seat reads.
func (s *Server) dropSystemFenced(ctx context.Context, tenant string, targets []*wuiConn) []*wuiConn {
	if tenant != store.SystemTenant {
		return targets
	}
	kept := targets[:0]
	for _, c := range targets {
		if s.systemSeatGone(ctx, c) {
			// off the sender's path: the close handshake waits on the peer
			go c.close(websocket.StatusPolicyViolation, CloseSystemFenced)
			continue
		}
		kept = append(kept, c)
	}
	return kept
}

// dropSystemFencedFlow is dropSystemFenced for fanoutFlow's member -> sockets
// map: a flow event carries the new line's text (SPL-8295 R7 W2).
func (s *Server) dropSystemFencedFlow(ctx context.Context, tenant string, socks map[string][]*wuiConn) {
	if tenant != store.SystemTenant {
		return
	}
	for m, cs := range socks {
		if kept := s.dropSystemFenced(ctx, tenant, cs); len(kept) > 0 {
			socks[m] = kept
		} else {
			delete(socks, m)
		}
	}
}
