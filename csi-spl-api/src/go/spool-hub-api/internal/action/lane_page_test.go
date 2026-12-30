package action

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// SPL-9286: laneListAll against a fake hub that pages by "after": the rows
// of every page come back in the store's order with no next; one page (or a
// hub without paging) comes back as the hub sent it; a hub that answers the
// same page twice, an answer that does not decode and a hub error each end
// the read with an error.

// pageHub answers a list frame with pages[after] (after "" = the first).
func pageHub(t *testing.T, pages map[string]string) *opHub {
	t.Helper()
	return newOpHub(t, func(f wire.Frame) wire.Frame {
		var req struct {
			After string `json:"after"`
		}
		_ = json.Unmarshal(f.Lane, &req)
		body, ok := pages[req.After]
		if f.Type != wire.TLane || !ok {
			return wire.Frame{Type: wire.TError, Error: "bad_frame", Status: 400, Detail: "no such page"}
		}
		return wire.Frame{Type: wire.TLane, MsgID: f.MsgID, Lane: []byte(body)}
	})
}

func pageRow(agent, box, state, at string) string {
	return `{"agent_id":"` + agent + `","agent_box":"` + box + `","state":"` + state + `","updated_at":"` + at + `"}`
}

func TestLaneListAllPages(t *testing.T) {
	ctx := context.Background()
	p1 := `{"fleet":"csi","lanes":[` + pageRow("c-1", "a", "done", "2026-12-01T00:00:00Z") + `,` +
		pageRow("c-2", "a", "live", "2026-11-01T00:00:00Z") + `],"next":"c-2@a"}`
	p2 := `{"fleet":"csi","lanes":[` + pageRow("c-3", "a", "done", "2026-12-02T00:00:00Z") + `,` +
		pageRow("c-3", "b", "done", "2026-12-02T00:00:00Z") + `,` + pageRow("c-4", "a", "live", "2026-12-03T00:00:00Z") + `]}`
	h := pageHub(t, map[string]string{"": p1, "c-2@a": p2})
	out, err := Lane(ctx, opCfg(t, h.url), LaneArgs{Fleet: "csi"})
	if err != nil {
		t.Fatal(err)
	}
	var got struct {
		Fleet string `json:"fleet"`
		Lanes []struct {
			AgentID  string `json:"agent_id"`
			AgentBox string `json:"agent_box"`
		} `json:"lanes"`
		Next *string `json:"next"`
	}
	if err := json.Unmarshal(out, &got); err != nil {
		t.Fatalf("%s: %v", out, err)
	}
	var keys []string
	for _, l := range got.Lanes {
		keys = append(keys, l.AgentID+"@"+l.AgentBox)
	}
	// live first, newest first; then done newest first, agent, box
	if want := "c-4@a c-2@a c-3@a c-3@b c-1@a"; strings.Join(keys, " ") != want || got.Fleet != "csi" || got.Next != nil {
		t.Fatalf("rows %v fleet %q next %v, want %s, csi, no next", keys, got.Fleet, got.Next, want)
	}
	if fs := h.of(wire.TLane); len(fs) != 2 {
		t.Fatalf("%d list frames, want 2", len(fs))
	}
	// SPL-10070: a dial per page cost 6 connections for a read of every row,
	// past the lane map's 7 s a try on a slow link.
	if n := h.dialed(); n != 1 {
		t.Fatalf("%d dials for 2 pages, want 1: every page of a list rides one session", n)
	}

	one := `{"ok":true}`
	if out, err := Lane(ctx, opCfg(t, pageHub(t, map[string]string{"": one}).url), LaneArgs{Fleet: "csi"}); err != nil || string(out) != one {
		t.Fatalf("one page: %s, %v; want it as sent", out, err)
	}

	loop := `{"lanes":[],"next":"c-1@a"}`
	bad := []struct {
		name  string
		pages map[string]string
		want  string
	}{
		{"same page twice", map[string]string{"": loop, "c-1@a": loop}, "the same page twice"},
		{"no decode", map[string]string{"": `{"lanes":7}`}, "do not decode"},
		{"hub error on page 2", map[string]string{"": loop}, "no such page"},
	}
	for _, c := range bad {
		t.Run(c.name, func(t *testing.T) {
			_, err := Lane(ctx, opCfg(t, pageHub(t, c.pages).url), LaneArgs{Fleet: "csi"})
			if err == nil || !strings.Contains(err.Error(), c.want) {
				t.Fatalf("err = %v, want %q", err, c.want)
			}
		})
	}
}
