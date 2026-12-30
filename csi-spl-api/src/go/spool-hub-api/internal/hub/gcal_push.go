package hub

import (
	"crypto/subtle"
	"errors"
	"net/http"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Google tells the hub that the target calendar changed (spec 149 section
// 2.6, build row B7, SPL-9962): one push channel per connection, on the
// hub's own calendar. A push only marks the connection due, the ticker syncs
// it; a lost push costs latency, since every connection is due on its own.

// GcalPushPath is where Google posts, on the hub's API origin.
const GcalPushPath = "/api/v1/webhooks/google-calendar"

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
