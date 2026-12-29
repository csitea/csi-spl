package hubclient

import (
	"bytes"
	"context"
	"net"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// lossyDNS makes the default resolver ask a local server that drops the first
// `lost` queries, then answers A 127.0.0.1 and an empty AAAA.
func lossyDNS(t *testing.T, lost int32) {
	t.Helper()
	pc, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	var seen atomic.Int32
	go func() {
		buf := make([]byte, 1500)
		for {
			n, from, err := pc.ReadFrom(buf)
			if err != nil {
				return
			}
			if seen.Add(1) <= lost || n < 17 {
				continue
			}
			end := 12 + bytes.IndexByte(buf[12:n], 0) + 5 // the name, its type and class
			isA := buf[end-3] == 1
			ans := append([]byte{buf[0], buf[1], 0x81, 0x80, 0, 1, 0, 0, 0, 0, 0, 0}, buf[12:end]...)
			if isA {
				ans[7] = 1
				ans = append(ans, 0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 127, 0, 0, 1)
			}
			pc.WriteTo(ans, from) //nolint:errcheck
		}
	}()
	old := net.DefaultResolver
	net.DefaultResolver = &net.Resolver{PreferGo: true, Dial: func(ctx context.Context, _, _ string) (net.Conn, error) {
		return (&net.Dialer{Resolver: new(net.Resolver)}).DialContext(ctx, "udp", pc.LocalAddr().String())
	}}
	t.Cleanup(func() { net.DefaultResolver = old; pc.Close() })
}

func dialNamed(t *testing.T, limit time.Duration) error {
	t.Helper()
	c := testClient(t)
	c.Cfg.HubURL = strings.Replace((&busyHub{}).start(t), "127.0.0.1", "hub.example.com", 1)
	c.Cfg.Tenant, c.Cfg.SubmitSocket = "t1", "off"
	ctx, cancel := context.WithTimeout(context.Background(), limit)
	defer cancel()
	s, err := c.Dial(ctx, wire.RoleCLI)
	if err == nil {
		s.Close()
	}
	return err
}

// The first lookup (A and AAAA) is lost, the second is answered: the dial
// answers inside one try, not after the resolver's own 5 s (SPL-10013).
func TestDialSurvivesALostLookup(t *testing.T) {
	lossyDNS(t, 2)
	if err := dialNamed(t, 4*time.Second); err != nil {
		t.Fatalf("one lost lookup cost the whole try: %v", err)
	}
}
