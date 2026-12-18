package action

import (
	"strings"
	"testing"
)

// TestAskBodyPosition pins the position op's body (spec 153 3.22.7, SPL-8454):
// the hub's askPositionReq {ask_id, by, before, after, owner_msg} with the
// unset neighbour null, and what the client refuses before dialling.
func TestAskBodyPosition(t *testing.T) {
	const next, owner = "0b6f3c1e-3333-4a2b-8c3d-000000000009", "eeed6de1-ff09-4572-9685-6b49e7390c95"
	good := AskArgs{Op: "position", AskID: askID, By: "c-003@sat", Before: next, OwnerMsg: owner}
	refused := []struct {
		name string
		edit func(*AskArgs)
		want string
	}{
		{"no by", func(a *AskArgs) { a.By = "" }, "position needs --by"},
		{"bad id", func(a *AskArgs) { a.AskID = "nope" }, "--id must be"},
		{"no owner msg", func(a *AskArgs) { a.OwnerMsg = "" }, "needs --owner-msg"},
		{"owner msg not a uuid", func(a *AskArgs) { a.OwnerMsg = "eeed6de1" }, "needs --owner-msg"},
		{"neither neighbour", func(a *AskArgs) { a.Before = "" }, "exactly one of --before and --after"},
		{"both neighbours", func(a *AskArgs) { a.After = next }, "exactly one of --before and --after"},
		{"bad neighbour", func(a *AskArgs) { a.Before = "NOPE" }, "--before must be"},
		{"own neighbour", func(a *AskArgs) { a.Before, a.After = "", askID }, "--after must be"},
		{"flags on another op", func(a *AskArgs) { a.Op = "ack" }, "go with position only"},
	}
	for _, c := range refused {
		t.Run(c.name, func(t *testing.T) {
			in := good
			c.edit(&in)
			if raw, err := askBody(in); err == nil || !strings.Contains(err.Error(), c.want) {
				t.Fatalf("body %s, err %v: want %q", raw, err, c.want)
			}
		})
	}
	for _, c := range []struct {
		name          string
		before, after string
	}{{"before", next, ""}, {"after", "", next}} {
		in := good
		in.Before, in.After = c.before, c.after
		raw, err := askBody(in)
		if err != nil {
			t.Fatalf("%s: %v", c.name, err)
		}
		got := holdsDecode(t, raw)
		want := map[string]any{"ask_id": askID, "by": "c-003@sat", "owner_msg": owner, "before": nil, "after": nil}
		want[c.name] = next
		if len(got) != len(want) {
			t.Fatalf("%s: body %s, want keys %v", c.name, raw, want)
		}
		for k, v := range want {
			if x, ok := got[k]; !ok || x != v {
				t.Errorf("%s: body %s: %s = %v, want %v", c.name, raw, k, x, v)
			}
		}
	}
}
