package hubclient

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/rs/zerolog"
)

// SPL-7909: a box whose local address changes keeps its pooled HTTP/2
// connection, and nothing on it ever answers or closes. These tests stand a
// loopback proxy in front of a TLS h2 hub and make it swallow every byte of
// the connections open at that moment; a connection dialled later works. That
// is what the client sees: the old path silent, a new dial fine.

// deadPathProxy forwards TCP to one backend until freeze.
type deadPathProxy struct {
	addr  string
	mu    sync.Mutex
	conns []*atomic.Bool // one per accepted connection: true = swallow
}

func startDeadPathProxy(t *testing.T, backend string) *deadPathProxy {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	p := &deadPathProxy{addr: ln.Addr().String()}
	go func() {
		for {
			in, err := ln.Accept()
			if err != nil {
				return
			}
			out, err := net.Dial("tcp", backend)
			if err != nil {
				in.Close()
				continue
			}
			dead := &atomic.Bool{}
			p.mu.Lock()
			p.conns = append(p.conns, dead)
			p.mu.Unlock()
			go forward(out, in, dead)
			go forward(in, out, dead)
		}
	}()
	return p
}

// forward copies src to dst; once dead it reads on and drops the bytes, so
// neither end sees an error or a close. It ends when an end closes its socket.
func forward(dst, src net.Conn, dead *atomic.Bool) {
	defer dst.Close()
	defer src.Close()
	buf := make([]byte, 32<<10)
	for {
		n, err := src.Read(buf)
		if n > 0 && !dead.Load() {
			if _, werr := dst.Write(buf[:n]); werr != nil {
				return
			}
		}
		if err != nil {
			return
		}
	}
}

// freeze kills the path of every connection open now.
func (p *deadPathProxy) freeze() {
	p.mu.Lock()
	defer p.mu.Unlock()
	for _, d := range p.conns {
		d.Store(true)
	}
}

func (p *deadPathProxy) dialled() int {
	p.mu.Lock()
	defer p.mu.Unlock()
	return len(p.conns)
}

// startH2 serves h over TLS with HTTP/2 behind a deadPathProxy and makes c's
// default client trust it. It returns the proxy and c's transport.
func startH2(t *testing.T, h http.Handler, c *Client) (*deadPathProxy, *http.Transport) {
	t.Helper()
	srv := httptest.NewUnstartedServer(h)
	srv.EnableHTTP2 = true
	srv.StartTLS()
	t.Cleanup(srv.Close)
	p := startDeadPathProxy(t, srv.Listener.Addr().String())
	roots := x509.NewCertPool()
	roots.AddCert(srv.Certificate())
	tr := c.http().Transport.(*http.Transport)
	tr.TLSClientConfig = &tls.Config{RootCAs: roots, MinVersion: tls.VersionTLS12}
	t.Cleanup(tr.CloseIdleConnections) // before srv.Close, which waits for them
	c.Cfg.HubURL = "https://" + p.addr
	return p, tr
}

// getOnce is one REST-like call under its own deadline; it returns the protocol.
func getOnce(c *Client, d time.Duration) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), d)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.Cfg.HubURL+"/v1/pins", nil)
	if err != nil {
		return "", err
	}
	resp, err := c.HTTPClient().Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	_, err = io.Copy(io.Discard, resp.Body)
	return resp.Proto, err
}

// The transport alone: with no help from Run, the HTTP/2 health check closes
// the dead connection and a later call dials a new one. Without it every call
// is multiplexed onto the dead connection until the kernel gives up.
func TestH2HealthCheckDropsADeadConnection(t *testing.T) {
	c := testClient(t)
	p, tr := startH2(t, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		io.WriteString(w, `{"pins":[]}`) //nolint:errcheck
	}), c)
	if tr.HTTP2 != nil { // the production periods, scaled down
		tr.HTTP2.SendPingTimeout, tr.HTTP2.PingTimeout = 200*time.Millisecond, 200*time.Millisecond
	}
	if proto, err := getOnce(c, 5*time.Second); err != nil || proto != "HTTP/2.0" {
		t.Fatalf("first call: proto %q err %v, want HTTP/2.0", proto, err)
	}
	p.freeze()

	tries, deadline := 0, time.Now().Add(8*time.Second)
	for {
		tries++
		_, err := getOnce(c, time.Second)
		if err == nil {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("%d calls in 8 s all failed on the dead connection (%d dialled): %v", tries, p.dialled(), err)
		}
	}
	if n := p.dialled(); n != 2 {
		t.Errorf("%d connections dialled, want 2 (the dead one and one new)", n)
	}
}

// The bound of the health check with the production periods: a dead
// connection is closed before one REST call's own deadline.
func TestH2HealthCheckBound(t *testing.T) {
	h2 := newDefaultHTTP().Transport.(*http.Transport).HTTP2
	if h2 == nil || h2.SendPingTimeout <= 0 || h2.PingTimeout <= 0 {
		t.Fatalf("the default transport has no HTTP/2 health check: %+v", h2)
	}
	if sum := h2.SendPingTimeout + h2.PingTimeout; sum >= defaultRESTTimeout {
		t.Errorf("a dead connection is closed after %v, not before the %v REST timeout", sum, defaultRESTTimeout)
	}
}

// hub-run: the address change kills the socket and the pooled connection
// together. Run must redial on new connections without waiting for the health
// check, which is set far beyond the test here.
func TestRunRedialsOnNewConnectionsAfterADeadPath(t *testing.T) {
	h := &opsHub{files: map[string][]byte{}}
	mux := http.NewServeMux()
	mux.HandleFunc("/v1/ws", h.ws)
	mux.HandleFunc("/v1/", h.rest)
	c := testClient(t)
	p, tr := startH2(t, mux, c)
	if tr.HTTP2 != nil {
		tr.HTTP2.SendPingTimeout = time.Hour
	}
	c.Cfg.Tenant = "t1"
	c.Cfg.SubmitSocket = "off"
	c.ReadyTimeout = 2 * time.Second
	c.SessionProbe = -1
	c.KeepAlive, c.KeepAliveTimeout = 100*time.Millisecond, 200*time.Millisecond
	c.RESTTimeout = time.Second
	var logs syncBuf
	c.Log = zerolog.New(&logs)
	ups := func() int { return strings.Count(logs.String(), "hub session up") }
	waitUps := func(n int, d time.Duration) {
		t.Helper()
		for deadline := time.Now().Add(d); ups() < n; time.Sleep(20 * time.Millisecond) {
			if time.Now().After(deadline) {
				t.Fatalf("%d sessions up within %v, want %d; log:\n%s", ups(), d, n, logs.String())
			}
		}
	}

	ctx, cancel := context.WithCancel(context.Background())
	ran := make(chan error, 1)
	go func() { ran <- c.Run(ctx) }()
	defer func() {
		cancel()
		select {
		case <-ran:
		case <-time.After(5 * time.Second):
			t.Error("Run did not return after its ctx ended")
		}
	}()
	waitUps(1, 5*time.Second)
	p.freeze()
	waitUps(2, 10*time.Second)
	if strings.Contains(logs.String(), "hub session down") {
		t.Errorf("a redial was spent on the dead connection; log:\n%s", logs.String())
	}
}
