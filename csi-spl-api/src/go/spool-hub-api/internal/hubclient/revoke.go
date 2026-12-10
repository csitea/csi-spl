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

// revokeFrame enqueues one hub TRevoke frame (spec 195 4.3, D4, D5) for the
// session's serialized revoke worker. Returning immediately keeps readLoop
// free to read keepalive pongs (coder/websocket reads pongs only while a
// Reader runs) and other frames even while a large spool tree is walked.
//
// f.TaskIDs is decoded per spec 195 4.3 / http-v1 1b for box-side effect
// walkers; local file retraction keys on f.MsgIDs because the hub expands
// topic revokes into msg_ids.
func (s *Session) revokeFrame(f wire.Frame) {
	log := s.c.Log.With().Str("revoke_id", f.RevokeID).Int("n_msgs", len(f.MsgIDs)).Logger()
	if f.RevokeID == "" {
		log.Warn().Msg("revoke frame without revoke_id dropped")
		return
	}
	s.revokeMu.Lock()
	s.revokeQueue = append(s.revokeQueue, f)
	start := !s.revokeBusy
	s.revokeBusy = true
	s.revokeMu.Unlock()
	if start {
		go s.drainRevokes()
	}
}

// drainRevokes processes queued TRevoke frames in FIFO order off readLoop.
func (s *Session) drainRevokes() {
	for {
		s.revokeMu.Lock()
		if len(s.revokeQueue) == 0 || s.ctx.Err() != nil {
			s.revokeQueue = nil
			s.revokeBusy = false
			s.revokeMu.Unlock()
			return
		}
		f := s.revokeQueue[0]
		s.revokeQueue = s.revokeQueue[1:]
		s.revokeMu.Unlock()
		s.runRevoke(f)
	}
}

// runRevoke moves local copies of f.MsgIDs under SpoolRoot and FleetRoot into
// <root>/<id>/revoked/<subdir>/<file> and replies with TRevokeAck. If the move
// fails or the session closes, no ack is sent so the hub retries on next hello.
func (s *Session) runRevoke(f wire.Frame) {
	log := s.c.Log.With().Str("revoke_id", f.RevokeID).Int("n_msgs", len(f.MsgIDs)).Logger()
	s.c.revokeMu.Lock()
	moved, err := s.doRevoke(s.ctx, f.MsgIDs)
	s.c.revokeMu.Unlock()
	if err != nil {
		log.Warn().Err(err).Msg("revoke local move failed; not acking so hub retries")
		return
	}
	log.Info().Int("moved", moved).Msg("revoke local copies moved")
	s.revokeAck(f.RevokeID)
}

func (s *Session) doRevoke(ctx context.Context, msgIDs []string) (int, error) {
	if s.c.revokeRun != nil {
		return s.c.revokeRun(ctx, msgIDs)
	}
	return spool.New(s.c.Cfg).RevokeContext(ctx, msgIDs)
}

// revokeAck writes a fire-and-forget TRevokeAck frame back to the hub.
func (s *Session) revokeAck(revokeID string) {
	ctx, cancel := context.WithTimeout(s.ctx, revokeAckWriteTimeout)
	defer cancel()
	if err := wsjson.Write(ctx, s.conn, wire.RevokeAckFrame(revokeID)); err != nil {
		s.c.Log.Warn().Err(err).Str("revoke_id", revokeID).Msg("revoke_ack not sent; hub will resend on next hello")
	}
}
