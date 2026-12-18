package main

import (
	"encoding/json"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// TestAskVerbPosition (spec 153 3.22.7, SPL-8454): `spool ask position` sends
// one ask_op position frame {ask_id, by, before, after, owner_msg} and prints
// the hub's answer (the moved row with its position and priority); bad flags
// exit 1 before the hub.
func TestAskVerbPosition(t *testing.T) {
	const id, next, owner = "0b6f3c1e-3333-4a2b-8c3d-000000000003", "0b6f3c1e-3333-4a2b-8c3d-000000000009", "eeed6de1-ff09-4572-9685-6b49e7390c95"
	h := newScriptHub(t, echoAnswer(wire.TAsk, func(r *wire.Frame, f wire.Frame) {
		r.Ask, _ = json.Marshal(map[string]any{"fleet": f.Fleet, "op": f.AskOp,
			"asks": []any{map[string]any{"ask_id": id, "position": 2, "priority": 2}}})
	}), nil)
	cfg := hubCfg(t, h.URL)
	base := []string{"position", "--fleet", "csi", "--id", id, "--by", "c-003@sat"}
	with := func(extra ...string) []string { return append(append([]string{}, base...), extra...) }
	runVerbCases(t, func(a []string) int { return cmdAsk(cfg, a) }, []verbCase{
		{"no owner msg", with("--before", next), 1, "needs --owner-msg"},
		{"owner msg not a uuid", with("--before", next, "--owner-msg", "eeed6de1"), 1, "needs --owner-msg"},
		{"neither neighbour", with("--owner-msg", owner), 1, "exactly one of --before and --after"},
		{"both neighbours", with("--owner-msg", owner, "--before", next, "--after", next), 1, "exactly one of --before and --after"},
		{"owner msg on ack", []string{"ack", "--fleet", "csi", "--id", id, "--by", "c-003@sat", "--owner-msg", owner}, 1, "go with position only"},
	})
	if fr := h.Frames(); len(fr) != 0 {
		t.Fatalf("bad input reached the hub: %+v", fr)
	}
	runVerbCases(t, func(a []string) int { return cmdAsk(cfg, a) }, []verbCase{
		{"before", with("--owner-msg", owner, "--before", next), 0, `"position":2`},
		{"after", with("--owner-msg", owner, "--after", next), 0, `"priority":2`},
	})
	fr := h.Frames()
	if len(fr) != 2 {
		t.Fatalf("hub read %d frames, want 2", len(fr))
	}
	for i, side := range []string{"before", "after"} {
		var body map[string]any
		if err := json.Unmarshal(fr[i].Ask, &body); err != nil {
			t.Fatal(err)
		}
		other := map[string]string{"before": "after", "after": "before"}[side]
		if fr[i].AskOp != "position" || fr[i].Fleet != "csi" || body["ask_id"] != id || body["by"] != "c-003@sat" ||
			body["owner_msg"] != owner || body[side] != next || body[other] != nil || len(body) != 5 {
			t.Errorf("%s frame: op %q fleet %q ask %s", side, fr[i].AskOp, fr[i].Fleet, fr[i].Ask)
		}
	}
}
