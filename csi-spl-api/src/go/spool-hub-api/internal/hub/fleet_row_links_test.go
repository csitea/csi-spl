package hub_test

import (
	"context"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
)

// Spec 153 3.44 (SPL-9351; owner HUM-10, t1 3830d600): the hub keeps no queue
// row without its discussion and its issue. The boxes call it through the real
// front end (action.Ask).

// linkAsk puts an ask on disc and answers its id.
func linkAsk(t *testing.T, b *box, disc string) string {
	t.Helper()
	id := uuidV4()
	askCall(t, b, action.AskArgs{Fleet: "main", Op: "put", AskID: id, Kind: "task", From: "c-002@" + b.id,
		Topic: "dispatch-links", Discussion: disc, Summary: "SPAWN REQUEST links"})
	return id
}

// linkQueue queues ask id with issue and answers its state or the refusal.
func linkQueue(b *box, id, issue string) (string, error) {
	raw, err := action.Ask(context.Background(), b.cfg, action.AskArgs{Fleet: "main", Op: "queue", AskID: id, By: "c-001@" + b.id,
		Class: "bug", IssueKey: issue, Place: "claude:c001-links", Hub: b.c})
	return string(raw), err
}

// C238: the queue op is refused without a discussion, without an issue or both,
// naming what is missing; the ask stays open. TWINS: the same ask with both links is queued,
// and an ask that is only a message keeps neither link and is acked and closed.
func TestAskQueueNeedsLiveLinks(t *testing.T) {
	e, tid, task, _, home, _ := boxArchiveRig(t)
	for _, c := range []struct{ name, disc, issue, want string }{
		{"no discussion", "", "SPL-1", "needs a discussion"},
		{"no issue", task, "", "needs an issue"},
		{"neither", "", "", "needs a discussion (put the ask again with one) and an issue"},
	} {
		id := linkAsk(t, home, c.disc)
		if out, err := linkQueue(home, id, c.issue); err == nil || !strings.Contains(err.Error(), "ask_unlinked") || !strings.Contains(err.Error(), c.want) {
			t.Errorf("C238 %s: %s %v, want ask_unlinked and %q", c.name, out, err, c.want)
		}
		if a := askStates(t, e, tid)[id]; a.State != "open" || !a.EnqueuedAt.IsZero() {
			t.Errorf("C238 %s: a refused op left %+v, want it open", c.name, a)
		}
	}
	id := linkAsk(t, home, task)
	if out, err := linkQueue(home, id, "SPL-1"); err != nil || askStates(t, e, tid)[id].State != "queued" {
		t.Errorf("C238 twin: a linked ask: %s %v", out, err)
	}
	msg := linkAsk(t, home, "")
	for _, op := range []string{"ack", "done"} {
		askCall(t, home, action.AskArgs{Fleet: "main", Op: op, AskID: msg, By: "c-001@box-b", Reason: "answered"})
	}
	if a := askStates(t, e, tid)[msg]; a.State != "done" {
		t.Errorf("C238 twin: a plain ask with no link: %+v, want done", a)
	}
}
