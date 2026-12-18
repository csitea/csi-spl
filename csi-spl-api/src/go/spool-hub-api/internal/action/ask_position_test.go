package action

import (
	"strings"
	"testing"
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
