package hubclient

import (
	"context"
	"encoding/json"

	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Lane writes one row (op "put", row = the lane object) or lists every row
// (op "list", row nil; row {"state": "live"} lists that state's only,
// SPL-4630) of the fleet-wide lane map over a one-shot role=cli
// session (CLE-77920). It returns the hub's answer {fleet, lanes}. A refusal
// is a *HubError.
func (c *Client) Lane(ctx context.Context, op, fleet string, row json.RawMessage) (json.RawMessage, error) {
	sess, err := c.Dial(ctx, wire.RoleCLI)
	if err != nil {
		return nil, err
	}
	defer sess.Close()
	return sess.Lane(ctx, op, fleet, row)
}

// Lane is Client.Lane over this session: a caller with several lane frames (a
// list read page by page) pays for one connection, not one a frame (SPL-10070).
func (s *Session) Lane(ctx context.Context, op, fleet string, row json.RawMessage) (json.RawMessage, error) {
	id := uid.New()
	f, err := s.request(ctx, wire.Frame{Type: wire.TLane, MsgID: id, LaneOp: op, Fleet: fleet, Lane: row}, wire.TLane,
		func(f wire.Frame) bool { return f.MsgID == id || (f.Type == wire.TError && f.MsgID == "") })
	if err != nil {
		return nil, err
	}
	return f.Lane, nil
}
