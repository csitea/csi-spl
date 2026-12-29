package hubclient

import (
	"context"
	"crypto/tls"
	"fmt"
	"net/http/httptrace"
	"sync/atomic"
)

// dialStep is the furthest step a WS dial reached, for the error of a dial
// that ran out of time.
type dialStep struct{ n atomic.Int32 }

var dialStepNames = [...]string{"name lookup", "TCP connect", "TLS handshake", "upgrade answer"}

func (s *dialStep) reach(n int32, err error) {
	for cur := s.n.Load(); err == nil && n > cur && !s.n.CompareAndSwap(cur, n); cur = s.n.Load() {
	}
}

func (s *dialStep) trace(ctx context.Context) context.Context {
	return httptrace.WithClientTrace(ctx, &httptrace.ClientTrace{
		DNSDone:          func(i httptrace.DNSDoneInfo) { s.reach(1, i.Err) },
		ConnectDone:      func(_, _ string, err error) { s.reach(2, err) },
		TLSHandshakeDone: func(_ tls.ConnectionState, err error) { s.reach(3, err) },
		WroteRequest:     func(i httptrace.WroteRequestInfo) { s.reach(3, i.Err) },
	})
}

// wrap names the step when ctx ended the dial; any other error says its own.
func (s *dialStep) wrap(ctx context.Context, err error) error {
	if ctx.Err() == nil {
		return err
	}
	return fmt.Errorf("no answer in the %s: %w", dialStepNames[s.n.Load()], err)
}
