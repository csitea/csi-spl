package hub

import (
	"context"
	"crypto/subtle"
	"errors"
	"net/http"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/gcal"
	"github.com/csitea/csi-spl/spool-hub-api/internal/marketing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Google tells the hub that the target calendar changed (spec 149 section
// 2.6, build row B7, SPL-9962): one push channel per connection, on the
// hub's own calendar. A push only marks the connection due, the ticker syncs
// it; a lost push costs latency, since every connection is due on its own.

// GcalPushPath is where Google posts, on the hub's API origin.
const GcalPushPath = "/api/v1/webhooks/google-calendar"

// gcalWatchAhead: a channel ending within it is replaced.
const gcalWatchAhead = 24 * time.Hour

// gcalWatchRetry is how long a connection whose channel Google refused waits
// before the next try; it is stored as the expiry of a watch with no channel.
const gcalWatchRetry = time.Hour

// POST /api/v1/webhooks/google-calendar: no session, the channel token is
// the credential. Every mismatch is the same 403.
func (s *Server) handleGcalPush(w http.ResponseWriter, r *http.Request) {
	g := s.o.Gcal
	gs, has := s.o.Store.(store.Gcal)
	id := r.Header.Get("X-Goog-Channel-ID")
	refuse := func() { writeErr(w, http.StatusForbidden, "invalid_channel", "") }
	if !g.configured() || !has || id == "" {
		refuse()
		return
	}
	c, err := gs.GcalConnectionByWatch(r.Context(), id)
	if err == nil {
		want := g.Google.WatchToken(c.ID).Reveal()
		if subtle.ConstantTimeCompare([]byte(r.Header.Get("X-Goog-Channel-Token")), []byte(want)) != 1 ||
			c.WatchExpiry == nil || !c.WatchExpiry.After(s.o.Now()) || !g.listed(c.Tenant) {
			refuse()
			return
		}
		if r.Header.Get("X-Goog-Resource-State") != "sync" { // "sync" = the channel was opened
			err = gs.MarkGcalDue(r.Context(), c.Tenant, c.Human, s.o.Now())
		}
	}
	switch {
	case errors.Is(err, store.ErrNotFound): // unknown, or disconnected meanwhile
		refuse()
	case err != nil: // Google sends it again on a 5xx
		s.o.Log.Error().Str("err", err.Error()).Msg("gcal: push not taken")
		writeErr(w, http.StatusInternalServerError, "internal", "push not taken")
	default:
		w.WriteHeader(http.StatusOK)
	}
}

// gcalWatchTick keeps the cycle's connection on a live push channel: opened
// when it has none, replaced when it ends within gcalWatchAhead. The new one
// is stored before the old one stops, so no change falls between them. A
// refusal by Google is logged and never fails the sync; only an error of the
// store or of the grant ends the cycle.
func (s *Server) gcalWatchTick(ctx context.Context, cy *gcalCycle) error {
	c, now, live := &cy.c, cy.now(), time.Duration(0)
	if c.WatchChannelID != "" {
		live = gcalWatchAhead
	}
	if cy.g.PushURL == "" || (c.WatchExpiry != nil && c.WatchExpiry.After(now.Add(live))) {
		return nil
	}
	var ch gcal.Channel
	err := cy.call(ctx, func(a marketing.Plaintext) (err error) {
		ch, err = cy.g.Google.Watch(ctx, a, c.CalendarID, gcal.Channel{ID: uid.New(), Address: cy.g.PushURL,
			Token: cy.g.Google.WatchToken(c.ID)})
		return err
	})
	if errors.Is(err, store.ErrGcalLeaseLost) || errors.Is(err, gcal.ErrInvalidGrant) {
		return err
	}
	if err != nil {
		s.o.Log.Warn().Str("tenant", c.Tenant).Str("connection", c.ID).Str("err", err.Error()).Msg("gcal: no push channel, the ticker still syncs")
		if c.WatchChannelID != "" && c.WatchExpiry != nil && c.WatchExpiry.After(now) {
			return nil // the old one still works
		}
		retry := now.Add(gcalWatchRetry)
		return cy.gs.SetGcalWatch(ctx, cy.l, store.GcalWatch{Expiry: &retry}, now)
	}
	if err := cy.gs.SetGcalWatch(ctx, cy.l, store.GcalWatch{ChannelID: ch.ID, ResourceID: ch.ResourceID, Expiry: &ch.Expiration}, now); err != nil {
		s.gcalWatchStop(ctx, c.ID, cy.access, ch.ID, ch.ResourceID) // disconnected meanwhile
		return err
	}
	s.gcalWatchStop(ctx, c.ID, cy.access, c.WatchChannelID, c.WatchResourceID)
	return nil
}

// gcalWatchEnd stops the channel of a connection that is being cut, before
// its grant is revoked. A stored access token that expired is refreshed.
func (s *Server) gcalWatchEnd(ctx context.Context, c store.GcalConnection, tok store.GcalTokens) {
	if c.WatchChannelID == "" {
		return
	}
	g := s.o.Gcal
	access, err := g.Sealer.Open(ctx, tok.AccessSealed)
	if err == nil && !tok.AccessExpiry.After(s.o.Now()) {
		var refresh marketing.Plaintext
		if refresh, err = g.Sealer.Open(ctx, tok.RefreshSealed); err == nil {
			var fresh gcal.Token
			fresh, err = g.Google.Refresh(ctx, refresh, s.o.Now())
			access = fresh.Access
		}
	}
	if err != nil {
		s.o.Log.Warn().Str("connection", c.ID).Str("err", err.Error()).Msg("gcal: push channel not stopped")
		return
	}
	s.gcalWatchStop(ctx, c.ID, access, c.WatchChannelID, c.WatchResourceID)
}

// gcalWatchStop stops one channel. A failure is logged: Google ends the
// channel by itself, and until then its pushes find no connection (403).
func (s *Server) gcalWatchStop(ctx context.Context, conn string, access marketing.Plaintext, channel, resource string) {
	if channel == "" {
		return
	}
	if err := s.o.Gcal.Google.StopChannel(ctx, access, channel, resource); err != nil {
		s.o.Log.Warn().Str("connection", conn).Str("err", err.Error()).Msg("gcal: push channel not stopped")
	}
}
