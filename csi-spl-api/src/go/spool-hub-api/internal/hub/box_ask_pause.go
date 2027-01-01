package hub

import (
	"context"
	"net/http"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// askPauseTopicGate is the hub half of parking a declined spawn ask back as
// paused (spec 179 5.2 row 9, SPL-7075, CSI-144; R7 a-341 W1.1): a pause on
// a declined row applies only when the row's discussion is a topic that is
// paused right now, read as the lanes and the placer read it
// (laneTopicPause). A declined ask of a live topic, or of none, stays closed:
// parked, nothing would ever re-queue it. A pause on an open row is not
// gated here; the store's askPauseReopens refuses a declined row that never
// was a queued spawn ask (no class or no enqueued_at).
func (s *Server) askPauseTopicGate(ctx context.Context, x *session, fleet, askID string) *issueErr {
	as, err := retryPureReadOnBrokenConn(ctx, func() ([]store.FleetAsk, error) {
		return s.o.Store.ListFleetAsks(ctx, x.tenant, fleet, "", true, s.o.Now())
	})
	if err != nil {
		s.o.Log.Error().Err(err).Str("fleet", fleet).Str("ask", askID).Msg("fleet ask pause: read")
		return &issueErr{http.StatusInternalServerError, "internal", "asks unavailable"}
	}
	var a store.FleetAsk
	for _, r := range as {
		if r.AskID == askID {
			a = r
			break
		}
	}
	if a.State != "declined" {
		return nil
	}
	refuse := &issueErr{http.StatusConflict, "ask_op_refused",
		"pause parks a declined ask only while its discussion topic is paused (spec 179 5.2 row 9)"}
	if !uuidRe.MatchString(a.Discussion) {
		return refuse
	}
	lp, err := retryPureReadOnBrokenConn(ctx, func() (lanePause, error) { // a scope per try: it keeps its error
		return s.laneTopicPause(ctx, &laneScope{s: s, tenant: x.tenant, fleet: fleet}, a.Discussion)
	})
	if err != nil {
		s.o.Log.Error().Err(err).Str("fleet", fleet).Str("ask", askID).Msg("fleet ask pause: topic read")
		return &issueErr{http.StatusInternalServerError, "internal", "asks unavailable"}
	}
	if !lp.p.Paused() {
		return refuse
	}
	return nil
}
