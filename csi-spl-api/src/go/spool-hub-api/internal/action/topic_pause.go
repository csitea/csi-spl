package action

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
)

// TopicPauseArgs is one relayed pause or resume of a discussion's agents
// (spec 179 3.2 layer B2): the verb behind `spool topic-pause`. Cause is the
// person's message in the topic that asked for it; the hub acts for that
// person, never for the agent.
type TopicPauseArgs struct {
	TaskID string            `json:"task_id"`
	As     string            `json:"as"`
	Cause  string            `json:"cause_msg_id"`
	Resume bool              `json:"resume,omitempty"`
	Hub    *hubclient.Client `json:"-"` // nil = hubclient.New(cfg)
}

// TopicPause pauses (or resumes) the topic's agents and returns the hub's
// answer. Hub mode only: the pause lives on the hub.
func TopicPause(ctx context.Context, cfg *config.Config, in TopicPauseArgs) (json.RawMessage, error) {
	if cfg.HubURL == "" {
		return nil, fmt.Errorf("pausing a topic's agents needs hub mode ($SPOOL_HUB_URL is not set)")
	}
	task, cause := strings.ToLower(in.TaskID), strings.ToLower(in.Cause)
	if !editMsgIDRe.MatchString(task) {
		return nil, fmt.Errorf("--task must be the topic's task UUID")
	}
	if !editMsgIDRe.MatchString(cause) {
		return nil, fmt.Errorf("--cause must be the UUID of the person's message in the topic that asked for it")
	}
	if !msg.ValidID(in.As) {
		return nil, fmt.Errorf("--as (the acting agent id) is required")
	}
	hc := in.Hub
	if hc == nil {
		hc = hubclient.New(cfg)
	}
	return hc.TopicPause(ctx, task, in.As, cause, !in.Resume)
}
