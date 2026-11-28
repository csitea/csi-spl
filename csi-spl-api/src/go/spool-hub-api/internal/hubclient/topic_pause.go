package hubclient

import (
	"context"
	"encoding/json"

	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// TopicPause relays a person's pause (pause true) or resume of the agents of
// topic taskID, acting as agent as, for the person who wrote cause, a message
// in that topic (spec 179 3.2 layer B2), and returns the hub's answer object
// {task_id, paused, paused_at, paused_by, pause_reason}.
func (c *Client) TopicPause(ctx context.Context, taskID, as, cause string, pause bool) (json.RawMessage, error) {
	sess, err := c.Dial(ctx, wire.RoleCLI)
	if err != nil {
		return nil, err
	}
	defer sess.Close()
	op := "resume"
	if pause {
		op = "pause"
	}
	id := uid.New()
	f, err := sess.request(ctx, wire.Frame{Type: wire.TTopicPause, MsgID: id, TaskID: taskID, PauseOp: op, As: as, CauseMsgID: cause}, wire.TTopicPause,
		func(f wire.Frame) bool { return f.MsgID == id || (f.Type == wire.TError && f.MsgID == "") })
	if err != nil {
		return nil, err
	}
	return f.TopicPause, nil
}
