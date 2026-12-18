package action

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"sync"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// TestAskPositionCheck pins what the client refuses before dialling (spec
// 153 3.22.7, SPL-8454), and that ids are lowercased first.
func TestAskPositionCheck(t *testing.T) {
	const next, owner = "0b6f3c1e-3333-4a2b-8c3d-000000000009", "eeed6de1-ff09-4572-9685-6b49e7390c95"
	good := AskArgs{Op: "position", AskID: askID, By: "c-003@sat", Above: next, OwnerMsg: owner}
	refused := []struct {
		name string
		edit func(*AskArgs)
		want string
	}{
		{"no by", func(a *AskArgs) { a.By = "" }, "position needs --by"},
		{"bad id", func(a *AskArgs) { a.AskID = "nope" }, "--id must be"},
		{"no owner msg", func(a *AskArgs) { a.OwnerMsg = "" }, "needs --owner-msg"},
		{"owner msg not a uuid", func(a *AskArgs) { a.OwnerMsg = "eeed6de1" }, "needs --owner-msg"},
		{"neither anchor", func(a *AskArgs) { a.Above = "" }, "exactly one of --above and --below"},
		{"both anchors", func(a *AskArgs) { a.Below = next }, "exactly one of --above and --below"},
		{"bad anchor", func(a *AskArgs) { a.Above = "nope" }, "--above must be"},
		{"own anchor", func(a *AskArgs) { a.Above, a.Below = "", askID }, "--below must be"},
		{"flags on another op", func(a *AskArgs) { a.Op = "ack" }, "go with position only"},
	}
	for _, c := range refused {
		t.Run(c.name, func(t *testing.T) {
			in := good
			c.edit(&in)
			if raw, err := askBody(askPositionLower(in)); err == nil || !strings.Contains(err.Error(), c.want) {
				t.Fatalf("body %s, err %v: want %q", raw, err, c.want)
			}
		})
	}
	upper := good
	upper.AskID, upper.Above, upper.OwnerMsg = strings.ToUpper(askID), " "+strings.ToUpper(next), strings.ToUpper(owner)
	if got := askPositionLower(upper); got.AskID != askID || got.Above != next || got.OwnerMsg != owner {
		t.Fatalf("lowercased %+v", got)
	}
	if _, err := askBody(askPositionLower(upper)); err != nil {
		t.Fatalf("an upper-case pasted id: %v", err)
	}
}

// TestAskPositionSlot: the anchor plus its neighbour on the other side, in
// the moved row's role, the moved row left out (rows A..E, positions 1..5).
func TestAskPositionSlot(t *testing.T) {
	ids := map[string]string{}
	rows := []askQueueRow{}
	for i, n := range []string{"A", "B", "C", "D", "E"} {
		ids[n] = "0b6f3c1e-3333-4a2b-8c3d-00000000000" + string(rune('1'+i))
		rows = append(rows, askQueueRow{AskID: ids[n], Role: "orch", State: "queued", Position: i + 1})
	}
	rows = append(rows, askQueueRow{AskID: "0b6f3c1e-3333-4a2b-8c3d-0000000000f1", Role: "od", State: "queued", Position: 1},
		askQueueRow{AskID: "0b6f3c1e-3333-4a2b-8c3d-0000000000f2", Role: "orch", State: "open"})
	for _, c := range []struct {
		moved, above, below string
		before, after       string
	}{
		{"E", "B", "", "A", "B"}, {"E", "A", "", "", "A"}, {"A", "E", "", "D", "E"},
		{"E", "", "A", "A", "B"}, {"E", "", "C", "C", "D"}, {"A", "", "E", "E", ""}, {"B", "", "A", "A", "C"},
	} {
		in := AskArgs{AskID: ids[c.moved], Above: ids[c.above], Below: ids[c.below]}
		b, a, err := askPositionSlot(rows, in)
		if err != nil || b != ids[c.before] || a != ids[c.after] {
			t.Errorf("%s above %q below %q: before %q after %q (%v), want %s / %s", c.moved, c.above, c.below, b, a, err, c.before, c.after)
		}
	}
	for _, c := range []struct {
		name string
		in   AskArgs
		want string
	}{
		{"moved not queued", AskArgs{AskID: "0b6f3c1e-3333-4a2b-8c3d-0000000000f2", Above: ids["A"]}, "is not a queued ask"},
		{"anchor in another role", AskArgs{AskID: ids["A"], Above: "0b6f3c1e-3333-4a2b-8c3d-0000000000f1"}, "not a queued ask of role orch"},
		{"anchor unknown", AskArgs{AskID: ids["A"], Below: "0b6f3c1e-3333-4a2b-8c3d-0000000000ff"}, "--below"},
	} {
		if _, _, err := askPositionSlot(rows, c.in); err == nil || !strings.Contains(err.Error(), c.want) {
			t.Errorf("%s: err %v, want %q", c.name, err, c.want)
		}
	}
}

// TestAskPositionSendsBothNeighbours: Ask reads the queue page by page, then
// sends ask_op position with the slot's two neighbours (null at the top),
// and answers the hub's reply; a queue that does not decode, a refused list
// and a moved row that is not queued send no move.
func TestAskPositionSendsBothNeighbours(t *testing.T) {
	const a, b, owner = "0b6f3c1e-3333-4a2b-8c3d-000000000001", "0b6f3c1e-3333-4a2b-8c3d-000000000002", "eeed6de1-ff09-4572-9685-6b49e7390c95"
	var mu sync.Mutex
	moves := []map[string]any{}
	hub := pinsHub(t, func(f wire.Frame) wire.Frame {
		ans := func(s string) wire.Frame {
			return wire.Frame{Type: wire.TAsk, MsgID: f.MsgID, Fleet: f.Fleet, Ask: json.RawMessage(s)}
		}
		switch {
		case f.AskOp == "position":
			var m map[string]any
			json.Unmarshal(f.Ask, &m) //nolint:errcheck
			mu.Lock()
			moves = append(moves, m)
			mu.Unlock()
			return ans(`{"fleet":"main","asks":[{"ask_id":"` + b + `","position":1,"priority":2}]}`)
		case f.Fleet == "bad":
			return ans(`{"fleet":"bad","asks":{"no":1}}`)
		case f.Fleet == "refused":
			return wire.Frame{Type: wire.TError, MsgID: f.MsgID, Error: "forbidden", Status: http.StatusForbidden}
		}
		return ans(`{"fleet":"main","asks":[{"ask_id":"` + a + `","role":"orch","state":"queued","position":1},` +
			`{"ask_id":"` + b + `","role":"orch","state":"queued","position":2}]}`)
	})
	cfg := hubCfg(t, hub)
	in := AskArgs{Fleet: "main", Op: "position", AskID: b, By: "c-003@sat", Above: strings.ToUpper(a), OwnerMsg: owner}
	raw, err := Ask(context.Background(), cfg, in)
	if err != nil || !strings.Contains(string(raw), `"priority":2`) {
		t.Fatalf("answer %s, err %v", raw, err)
	}
	if len(moves) != 1 || moves[0]["before"] != nil || moves[0]["after"] != a || moves[0]["ask_id"] != b ||
		moves[0]["owner_msg"] != owner || moves[0]["by"] != "c-003@sat" {
		t.Fatalf("moves %v: want one {before null, after A}", moves)
	}
	for fleet, want := range map[string]string{"bad": "asks do not decode", "refused": "forbidden"} {
		in.Fleet = fleet
		if _, err := Ask(context.Background(), cfg, in); err == nil || !strings.Contains(err.Error(), want) {
			t.Errorf("fleet %s: err %v, want %q", fleet, err, want)
		}
	}
	in.Fleet, in.AskID, in.Above = "main", "0b6f3c1e-3333-4a2b-8c3d-000000000009", b
	if _, err := Ask(context.Background(), cfg, in); err == nil || !strings.Contains(err.Error(), "is not a queued ask") {
		t.Errorf("unqueued row: err %v", err)
	}
	if len(moves) != 1 {
		t.Fatalf("a refused move reached the hub: %v", moves)
	}
}
