package hubclient

import (
	"context"
	"net/http"
	"net/url"

	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// SplitKindRow is one task kind of the workspace's vendor split (spec 115):
// Set is false when the workspace saved no row, so the row is the default.
type SplitKindRow struct {
	Kind    string         `json:"kind"`
	Weights map[string]int `json:"weights"`
	Backup  string         `json:"backup"`
	Set     bool           `json:"set"`
}

// AgentSplit reads the vendor split per kind of this box's workspace
// (SPL-10431): GET /v1/boxes/{box}/agent-split on the box's own upload
// token, {box} = Cfg.BoxID. A hub refusal is a *HubError (door,
// box_mismatch, ...).
func (c *Client) AgentSplit(ctx context.Context) ([]SplitKindRow, error) {
	sess, err := c.Dial(ctx, wire.RoleCLI)
	if err != nil {
		return nil, err
	}
	defer sess.Close()
	var a struct {
		Kinds []SplitKindRow `json:"kinds"`
	}
	if err := sess.rest(ctx, http.MethodGet, "/v1/boxes/"+url.PathEscape(c.Cfg.BoxID)+"/agent-split", nil, &a); err != nil {
		return nil, err
	}
	return a.Kinds, nil
}
