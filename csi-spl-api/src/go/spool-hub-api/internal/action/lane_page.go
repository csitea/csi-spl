package action

import (
	"cmp"
	"context"
	"encoding/json"
	"fmt"
	"slices"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// laneListPages caps the pages one list reads; laneListPageBytes asks a newer
// hub for a larger page over the compressed list socket (SPL-10312).
const (
	laneListPages     = 4000
	laneListPageBytes = 4 << 20
)

// laneListAll is a lane list read page by page (SPL-9286): every row of
// fleet main in one frame (2005 done rows, ~1.18 MB on prd) crossed the
// CLI's 1 MiB read limit and the socket closed. It follows next until the
// last page; a hub without paging answers every row with no next, as before.
// The answer is the first page's head with every page's rows, in the store's
// order (open first, newest first, then agent and box), and no next.
// Every page rides one session (SPL-10070): a dial per page made a 6-page read
// open 6 connections, past the lane map's 7 s a try on a slow link. The
// session is compressed (SPL-10312): 2926 rows were 1.5 MB on that link, 361 KB
// deflated.
func laneListAll(ctx context.Context, hc *hubclient.Client, fleet string, req map[string]any) (json.RawMessage, error) {
	sess, err := hc.DialCompressed(ctx, wire.RoleCLI)
	if err != nil {
		return nil, err
	}
	defer sess.Close()
	var head map[string]json.RawMessage
	rows := []laneListRow{}
	for n := 0; n < laneListPages; n++ {
		body, err := json.Marshal(req)
		if err != nil {
			return nil, err
		}
		raw, err := sess.Lane(ctx, "list", fleet, body)
		if err != nil {
			return nil, err
		}
		var got struct {
			Lanes []laneListRow `json:"lanes"`
			Next  string        `json:"next"`
		}
		if json.Unmarshal(raw, &got) != nil {
			return nil, fmt.Errorf("lane list: the hub's lanes do not decode")
		}
		if n == 0 && got.Next == "" {
			return raw, nil // one page, or a hub without paging: its answer as is
		}
		if head == nil && json.Unmarshal(raw, &head) != nil {
			return nil, fmt.Errorf("lane list: the hub's lanes do not decode")
		}
		rows = append(rows, got.Lanes...)
		if got.Next == "" {
			slices.SortStableFunc(rows, laneStoreOrder)
			head["lanes"], _ = json.Marshal(rows)
			delete(head, "next")
			return json.Marshal(head)
		}
		if got.Next == req["after"] {
			return nil, fmt.Errorf("lane list: the hub answered the same page twice (next %q)", got.Next)
		}
		req["after"] = got.Next
	}
	return nil, fmt.Errorf("lane list: more than %d pages", laneListPages)
}

// laneListRow is one row as the hub sent it, with the keys it sorts by.
type laneListRow struct {
	raw                       json.RawMessage
	agent, box, state, update string
}

func (r *laneListRow) UnmarshalJSON(b []byte) error {
	var k struct {
		AgentID   string `json:"agent_id"`
		AgentBox  string `json:"agent_box"`
		State     string `json:"state"`
		UpdatedAt string `json:"updated_at"`
	}
	if err := json.Unmarshal(b, &k); err != nil {
		return err
	}
	*r = laneListRow{raw: append(json.RawMessage(nil), b...), agent: k.AgentID, box: k.AgentBox, state: k.State,
		update: k.UpdatedAt}
	return nil
}

func (r laneListRow) MarshalJSON() ([]byte, error) { return r.raw, nil }

// laneStoreOrder is store.sortLanes on the wire: open (state live) first,
// then updated_at newest first (RFC 3339 UTC sorts as text), agent, box.
func laneStoreOrder(a, b laneListRow) int {
	if (a.state == "live") != (b.state == "live") {
		if a.state == "live" {
			return -1
		}
		return 1
	}
	return cmp.Or(cmp.Compare(b.update, a.update), cmp.Compare(a.agent, b.agent), cmp.Compare(a.box, b.box))
}
