package hub

import (
	"context"
	"sync"

	"github.com/rs/zerolog"
)

// A relay-loop call that keeps failing (a DB restart of a minute is 12 ticks)
// logs its first failure at ERROR, every repeat at WARN while it keeps
// failing, and one INFO when it works again (alerts fix round row 02,
// SPL-3194): the error_logs policy counts ERROR lines, so one outage is one
// line, not one per tick and call site.

// loopLog is the failing state of each relay-loop call, by site, tenant and
// box ("" for a tenant-wide call).
type loopLog struct {
	mu      sync.Mutex
	failing map[[3]string]int // failures in a row
}

// fail counts one failure and logs it, the site as the message: ERROR the
// first time, WARN after.
func (l *loopLog) fail(log *zerolog.Logger, site, tenant, box string, err error) {
	k := [3]string{site, tenant, box}
	l.mu.Lock()
	if l.failing == nil {
		l.failing = map[[3]string]int{}
	}
	l.failing[k]++
	n := l.failing[k]
	l.mu.Unlock()
	ev := log.Warn()
	if n == 1 {
		ev = log.Error()
	}
	withBox(ev.Err(err).Int("failures", n).Str("tenant", tenant), box).Msg(site)
}

// ok records a working call; after failures it logs one INFO line, the
// site's message with recovered=true.
func (l *loopLog) ok(log *zerolog.Logger, site, tenant, box string) {
	k := [3]string{site, tenant, box}
	l.mu.Lock()
	n, was := l.failing[k]
	delete(l.failing, k)
	l.mu.Unlock()
	if was {
		withBox(log.Info().Bool("recovered", true).Int("failures", n).Str("tenant", tenant), box).Msg(site)
	}
}

// stopped logs a loop call whose own context has ended as one INFO line with
// stopped=true and counts no failure; false on a live context. The hub's
// shutdown cancels the relay tick mid-pass, so err is the stop, not a failed
// read (SPL-8155, as reconcileStopped, SPL-8159): on prd 2026-12-16 a
// rollout's 56 `context canceled` ERROR lines paged the error_logs policy.
func stopped(ctx context.Context, log *zerolog.Logger, site, tenant, box string, err error) bool {
	if ctx.Err() == nil {
		return false
	}
	withBox(errOrStopped(ctx, log).Err(err).Str("tenant", tenant), box).Msg(site)
	return true
}

// errOrStopped is log.Error(), or an INFO event with stopped=true once the
// caller's own context has ended (the client went away, the hub shuts down).
// A failure on a live context stays ERROR, whatever its own error says.
func errOrStopped(ctx context.Context, log *zerolog.Logger) *zerolog.Event {
	if ctx.Err() != nil {
		return log.Info().Bool("stopped", true)
	}
	return log.Error()
}

func withBox(ev *zerolog.Event, box string) *zerolog.Event {
	if box == "" {
		return ev
	}
	return ev.Str("box", box)
}
