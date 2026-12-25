package hub_test

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// p1Open is the p1_open object of `spool ask list` as box b prints it, nil
// when the answer has none.
func p1Open(t *testing.T, b *box, in action.AskArgs) *struct {
	Discussions, Issues int
	Topics, Keys        []string
} {
	t.Helper()
	in.Hub, in.Fleet = b.c, "main"
	raw, err := action.Ask(context.Background(), b.cfg, in)
	if err != nil {
		t.Fatal(err)
	}
	var out struct {
		P1 *struct {
			Discussions, Issues int
			Topics, Keys        []string
		} `json:"p1_open"`
	}
	if err := json.Unmarshal(raw, &out); err != nil {
		t.Fatal(err)
	}
	return out.P1
}

// SPL-9515 (spec 150 3.4.1): the orch queue's list carries what is left of
// the priority-1 discussions, every workspace's for the operator workspace's
// box, its own for any other. A set in another workspace counts only by an
// owner of the operator workspace (SPL-5933). RED CONTROL: drop the
// opOwnerCached test -> the "HUM-1" set counts.
func TestAskListPrioOneOpen(t *testing.T) {
	r := newFleetTokensRig(t)
	ctx := context.Background()
	ps := r.e.st.(store.TopicPriorityStore)
	orch := action.AskArgs{Op: "list", Role: "orch"}
	got := p1Open(t, r.opBox, orch)
	if got == nil {
		t.Fatal("no p1_open in the orch list")
	}
	base := got.Issues // Postgres: another test's workspaces in the same database never count here
	if base != 0 || len(got.Topics) != 0 {
		t.Fatalf("nothing at 1: %+v", got)
	}
	talk, far := uid.New(), uid.New()
	lobbyTopic(t, r.e, r.op, talk, "## Own\n\nrow")
	lobbyTopic(t, r.e, r.other, far, "## Far\n\nrow")
	k := issueWithPrio(t, r.e, r.op, r.admin, "own", talk, 5)
	issueWithPrio(t, r.e, r.other, r.otherA, "far", far, 5)
	set := func(tid, task, by string) {
		t.Helper()
		if _, err := ps.SetTopicPriority(ctx, tid, task, 1, by, time.Now()); err != nil {
			t.Fatal(err)
		}
	}
	set(r.op, talk, "HUM-1")
	set(r.other, far, "HUM-1") // no owner of the operator workspace
	if got = p1Open(t, r.opBox, orch); got.Discussions != 1 || got.Issues != 1 || strings.Join(got.Topics, "") != talk || strings.Join(got.Keys, "") != k {
		t.Errorf("own discussion at 1: %+v, want %s %s", got, talk, k)
	}
	set(r.other, far, opOwnerSeat(t, r))
	if got = p1Open(t, r.opBox, orch); got.Discussions != 2 || got.Issues != 2 || strings.Join(got.Keys, "") != k {
		t.Errorf("the owner's far discussion too: %+v, want 2 and 2, own keys only", got)
	}
	if got = p1Open(t, r.otherBox, orch); got.Discussions != 1 || got.Issues != 1 || strings.Join(got.Topics, "") != far {
		t.Errorf("another workspace's box: %+v, want its own %s only", got, far)
	}
	for _, in := range []action.AskArgs{{Op: "list"}, {Op: "list", Role: "orch", All: true}} {
		if got = p1Open(t, r.opBox, in); got != nil {
			t.Errorf("%+v carries p1_open: %+v", in, got)
		}
	}
}
