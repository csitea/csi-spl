package hubclient

import (
	"context"
	"net"
	"time"
)

// One lost DNS packet costs Go's resolver 5 s before it asks again: most of a
// lane-map try (SPL-10013). So a dial with no connection after dialHedgeGap
// starts a second one beside it, up to dialHedgeMax in all.
const (
	dialHedgeGap = time.Second
	dialHedgeMax = 4
)

// hedgeDial returns the first connection any attempt makes and closes the
// others. The first attempt's error ends the dial, so a hub that is down is
// reported no later than by one plain dial; a later attempt's error is dropped.
func hedgeDial(ctx context.Context, gap time.Duration, dial func(context.Context) (net.Conn, error)) (net.Conn, error) {
	type result struct {
		conn  net.Conn
		err   error
		first bool
	}
	ctx, cancel := context.WithCancel(ctx)
	results := make(chan result, dialHedgeMax)
	started, ended := 0, 0
	start := func() {
		first := started == 0
		started++
		go func() {
			conn, err := dial(ctx)
			results <- result{conn, err, first}
		}()
	}
	defer func() {
		cancel()
		go func(left int) { // each attempt ends on the cancel; a late connection is closed
			for ; left > 0; left-- {
				if r := <-results; r.conn != nil {
					r.conn.Close() //nolint:errcheck
				}
			}
		}(started - ended)
	}()
	start()
	tick := time.NewTicker(gap)
	defer tick.Stop()
	for {
		select {
		case r := <-results:
			ended++
			if r.err == nil || r.first {
				return r.conn, r.err
			}
		case <-tick.C:
			if started < dialHedgeMax {
				start()
			}
		}
	}
}

// ownResolver is d with its own lookup group: lookups of one name on one
// resolver share a single query, a stalled one included.
func ownResolver(d *net.Resolver) *net.Resolver {
	return &net.Resolver{PreferGo: d.PreferGo, StrictErrors: d.StrictErrors, Dial: d.Dial}
}
