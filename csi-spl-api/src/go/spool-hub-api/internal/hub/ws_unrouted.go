package hub

import (
	"context"
	"net"
	"net/http"
	"sync"
	"time"

	"github.com/coder/websocket"
)

// Un-routed instance (SPL-6957 finding 1, option b; SPL-1981). prd
// 2026-12-01 answered 939 requests 429 "no available instance" from
// 09:29:14 to 09:31:00Z: Cloud Run had stopped routing to instance
// ...8e126b72 at 09:26:58 and to ...0e7e6e3e at 09:29:11, both processes
// lived on, and with max_instances 2 the two held both slots until their
// open sockets ended at their max life (~4 min for 8e126b72). After its last
// routed request such an instance still gets the liveness probe every 30 s
// (GET /healthz, Host 127.0.0.1, no trace header) and nothing else.
//
// So the hub watches for routed requests: every request but that probe. When
// none came for UnroutedAfter while sockets are open, it closes them all
// with 1012 unrouted, as at their max life, and the peers redial onto a
// routed instance; the process holds no request and Cloud Run can end it.
// Measured for the window (dev 24 h and prd 02:00-03:00Z, 2026-12-01): a
// routed instance with a socket open saw its next request within 25 s,
// except one quiet prd instance whose gaps reached 120 s. A wrong close
// costs one early redial, which every socket already does at its max life
// (4..5 min), so the default is 60 s, well under that life.

// CloseUnrouted is the reason of the 1012 close every socket of an instance
// gets once Cloud Run no longer routes requests to it.
const CloseUnrouted = "unrouted"

// unroutedTickDiv: the watch looks UnroutedAfter / this often.
const unroutedTickDiv = 6

// isProbe reports whether r is the container's own health probe: a GET of a
// health path addressed to a loopback host. Cloud Run's front end never
// sends that Host, so a routed request is never mistaken for it.
func isProbe(r *http.Request) bool {
	if r.Method != http.MethodGet || (r.URL.Path != "/healthz" && r.URL.Path != "/v1/health") {
		return false
	}
	h := r.Host
	if hh, _, err := net.SplitHostPort(h); err == nil {
		h = hh
	}
	if h == "localhost" {
		return true
	}
	ip := net.ParseIP(h)
	return ip != nil && ip.IsLoopback()
}

// noteRouted stamps r's arrival as the last routed request, bar the probe.
func (s *Server) noteRouted(r *http.Request) {
	if s.o.UnroutedAfter > 0 && !isProbe(r) {
		s.routedAt.Store(s.o.Now().UnixNano())
	}
}

// closeIfUnrouted closes every open socket with 1012 unrouted when no routed
// request came for UnroutedAfter, marking each rotated so its peer's redial
// shows no offline/online flap (rotateGrace). It returns how many it closed;
// a zero UnroutedAfter, a shutdown or no socket closes nothing.
func (s *Server) closeIfUnrouted() int {
	w := s.o.UnroutedAfter
	if w <= 0 {
		return 0
	}
	idle := s.o.Now().Sub(time.Unix(0, s.routedAt.Load()))
	if idle < w {
		return 0
	}
	s.mu.Lock()
	if s.closing {
		s.mu.Unlock()
		return 0
	}
	boxes := make([]*session, 0, len(s.sessions))
	for x := range s.sessions {
		boxes = append(boxes, x)
	}
	browsers := make([]*wuiConn, 0, len(s.wui))
	for c := range s.wui {
		browsers = append(browsers, c)
	}
	s.mu.Unlock()
	n := len(boxes) + len(browsers)
	if n == 0 {
		return 0
	}
	s.o.Log.Warn().Dur("idle", idle).Int("sockets", n).Msg("hub unrouted: closing sockets")
	// together, as Shutdown: a peer that never answers holds its close 5 s
	var wg sync.WaitGroup
	for _, c := range browsers {
		wg.Add(1)
		go func(c *wuiConn) {
			defer wg.Done()
			c.rotated.Store(true)
			c.close(websocket.StatusServiceRestart, CloseUnrouted)
		}(c)
	}
	for _, x := range boxes {
		wg.Add(1)
		go func(x *session) {
			defer wg.Done()
			x.rotated.Store(true)
			x.close(websocket.StatusServiceRestart, CloseUnrouted)
		}(x)
	}
	wg.Wait()
	return n
}

// RunUnroutedWatch runs closeIfUnrouted every UnroutedAfter / 6 (at least
// 1 s) until ctx ends; a zero UnroutedAfter returns at once.
func (s *Server) RunUnroutedWatch(ctx context.Context) {
	w := s.o.UnroutedAfter
	if w <= 0 {
		return
	}
	t := time.NewTicker(max(w/unroutedTickDiv, time.Second))
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			s.closeIfUnrouted()
		}
	}
}
