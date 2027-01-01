package hub_test

import (
	"context"
	"crypto/ed25519"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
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

// C238: the queue op is refused without a discussion, without an issue, both,
// or on a discussion the hub holds nowhere, naming what is missing; the ask stays open. TWINS: the same ask with both links is queued,
// and an ask that is only a message keeps neither link and is acked and closed.
func TestAskQueueNeedsLiveLinks(t *testing.T) {
	e, tid, task, _, home, _ := boxArchiveRig(t)
	for _, c := range []struct{ name, disc, issue, want string }{
		{"no discussion", "", "SPL-1", "needs a discussion"},
		{"no issue", task, "", "needs an issue"},
		{"neither", "", "", "needs a discussion (put the ask again with one) and an issue"},
		{"an unknown discussion", noTopicDisc, "SPL-1", "holds no discussion " + noTopicDisc},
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

// C239: a queue op on an archived discussion is parked (paused, with why),
// never refused, for a new row (B) and for one back in line (C, claimed
// before the archive), in the same stored state as a row the archive itself
// parked (A); the unarchive puts all three back. The asks are the operator
// workspace's, the discussion another workspace's topic (topicHeld,
// laneTopicArchivedAt read it there).
func TestAskQueueOnArchivedIsParked(t *testing.T) {
	op := newTenantID("op")
	e := archiveEnv(t, func(o *hub.Options) { o.OperatorTenant = op })
	ctx := context.Background()
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := e.st.CreateTenant(ctx, store.Tenant{ID: op, RootPubKey: pub}); err != nil {
		t.Fatal(err)
	}
	home := e.box(op, "box-h", "c-001")
	e.pin(op, home)
	tid, _ := e.tenant()
	b := e.box(tid, "box-b", "CLE-08")
	e.pin(tid, b)
	task := uuidV4()
	putCard(t, e, tid, task, "", "HUM-1", hub.WUIBox, 1, time.Now().UTC())
	rowA, rowB, rowC := linkAsk(t, home, task), linkAsk(t, home, task), linkAsk(t, home, task)
	for _, id := range []string{rowA, rowC} {
		if out, err := linkQueue(home, id, "SPL-1"); err != nil || strings.Contains(out, "parked") {
			t.Fatalf("C239 queue on a live discussion: %s %v", out, err)
		}
	}
	askCall(t, home, action.AskArgs{Fleet: "main", Op: "ack", AskID: rowC, By: "c-001@" + home.id})
	archive := func(un bool) {
		if _, err := action.Archive(ctx, b.cfg, action.ArchiveArgs{TaskID: task, As: "CLE-08", Unarchive: un, Hub: b.c}); err != nil {
			t.Fatalf("archive %v: %v", un, err)
		}
	}
	archive(false)
	for _, id := range []string{rowB, rowC} {
		if out, err := linkQueue(home, id, "SPL-1"); err != nil || !strings.Contains(out, `"state":"paused"`) || !strings.Contains(out, task+" is archived") {
			t.Errorf("C239 queue op %s on an archived discussion: %s %v, want parked naming it", id[:8], out, err)
		}
	}
	st := askStates(t, e, op)
	for _, id := range []string{rowB, rowC} {
		if a, w := st[id], st[rowA]; a.State != "paused" || a.HoldReason != w.HoldReason || a.QueueRank != w.QueueRank || a.EnqueuedAt.IsZero() {
			t.Errorf("C239 stored %s %+v, want the archive's park %+v", id[:8], a, w)
		}
	}
	archive(true)
	for id, a := range askStates(t, e, op) {
		if a.State != "queued" {
			t.Errorf("C239 after the unarchive %s is %s, want queued", id[:8], a.State)
		}
	}
}
