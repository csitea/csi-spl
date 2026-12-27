package hubclient

import (
	"context"
	"encoding/json"

	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Ask sends one ask frame (op put | list | ack | done | decline | raise |
// escalate, body = the op's ask object) over a one-shot role=cli session
// (CLE-77929). It returns the hub's answer {fleet, created, asks}. A refusal
// is a *HubError.
func (c *Client) Ask(ctx context.Context, op, fleet string, body json.RawMessage) (json.RawMessage, error) {
	var out json.RawMessage
	err := c.AskEach(ctx, op, fleet, body, func(raw json.RawMessage) (bool, error) {
		out = raw
		return false, nil
	})
	return out, err
}

// AskEach is Ask for an answer of several frames (SPL-9765): each gets every
// answer in order and says whether the hub sends one more on this socket
// unasked. Every answer has the client's timeout to itself, as a request has.
func (c *Client) AskEach(ctx context.Context, op, fleet string, body json.RawMessage, each func(json.RawMessage) (more bool, err error)) error {
	sess, err := c.Dial(ctx, wire.RoleCLI)
	if err != nil {
		return err
	}
	defer sess.Close()
	id := uid.New()
	match := func(f wire.Frame) bool { return f.MsgID == id || (f.Type == wire.TError && f.MsgID == "") }
	f, err := sess.request(ctx, wire.Frame{Type: wire.TAsk, MsgID: id, AskOp: op, Fleet: fleet, Ask: body}, wire.TAsk, match)
	for err == nil {
		var more bool
		if more, err = each(f.Ask); err != nil || !more {
			return err
		}
		wctx, cancel := context.WithTimeout(ctx, c.timeout())
		f, err = sess.await(wctx, wire.TAsk, match)
		cancel()
	}
	return err
}
