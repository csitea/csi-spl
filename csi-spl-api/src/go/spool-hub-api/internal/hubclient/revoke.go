package hubclient

import (
	"context"
	"time"

	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/spool"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// revokeAckWriteTimeout bounds the TRevokeAck write on a dying socket.
const revokeAckWriteTimeout = 5 * time.Second

// revokeFrame handles one hub TRevoke frame (spec 195 4.3, D4, D5): moves
// every local copy of f.MsgIDs under SpoolRoot and FleetRoot into
// <root>/<id>/revoked/<subdir>/<file>, then sends TRevokeAck with the same
// revoke_id. Runs on readLoop so a subsequent REVOKED notice is delivered only
// after the local copies have been moved out of inbox/. If the move fails, no
// ack is sent so the hub retries on the next hello.
func (s *Session) revokeFrame(f wire.Frame) {
	log := s.c.Log.With().Str("revoke_id", f.RevokeID).Int("n_msgs", len(f.MsgIDs)).Logger()
	if f.RevokeID == "" {
		log.Warn().Msg("revoke frame without revoke_id dropped")
		return
	}
	moved, err := spool.New(s.c.Cfg).Revoke(f.MsgIDs)
	if err != nil {
		log.Warn().Err(err).Msg("revoke local move failed; not acking so hub retries")
		return
	}
	log.Info().Int("moved", moved).Msg("revoke local copies moved")
	s.revokeAck(f.RevokeID)
}

// revokeAck writes a fire-and-forget TRevokeAck frame back to the hub.
func (s *Session) revokeAck(revokeID string) {
	ctx, cancel := context.WithTimeout(s.ctx, revokeAckWriteTimeout)
	defer cancel()
	if err := wsjson.Write(ctx, s.conn, wire.RevokeAckFrame(revokeID)); err != nil {
		s.c.Log.Warn().Err(err).Str("revoke_id", revokeID).Msg("revoke_ack not sent; hub will resend on next hello")
	}
}
