package hub_test

import (
	"context"
	"crypto/ed25519"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 153 3.44 (SPL-9351; owner HUM-10, t1 3830d600): the hub keeps no queue
// row and opens no lane without a live discussion and an issue. The boxes call
// it through the real front end (action.Ask, action.Lane).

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

// C238: the queue op is refused without a discussion, without an issue, on a
// discussion the hub does not hold and on an archived one, each naming what is
// missing; the ask stays open. TWINS: the same ask with both links is queued,
// and an ask that is only a message keeps neither link and is acked and closed.
func TestAskQueueNeedsLiveLinks(t *testing.T) {
	e, tid, task, _, home, _ := boxArchiveRig(t)
	if _, err := e.st.SetArchived(context.Background(), tid, laneDisc2, "HUM-1", time.Now().UTC(), true); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct{ name, disc, issue, want string }{
		{"no discussion", "", "SPL-1", "needs a discussion"},
		{"no issue", task, "", "needs an issue"},
		{"neither", "", "", "needs a discussion (put the ask again with one) and an issue"},
		{"an unknown discussion", noTopicDisc, "SPL-1", "holds no discussion " + noTopicDisc},
		{"an archived discussion", laneDisc2, "SPL-1", "discussion " + laneDisc2 + " is archived"},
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

// C239: a row that was in the queue before its discussion was archived is
// never refused (the placer puts a stalled one back each tick): it is parked,
// and the end of the archive puts it back.
func TestAskQueueOnArchivedParksOldRow(t *testing.T) {
	op := newTenantID("op")
	e := archiveEnv(t, func(o *hub.Options) { o.OperatorTenant = op })
	home := linkOpBox(t, e, op)
	lobbyTopic(t, e, op, laneDisc1, "## A live discussion")
	id := linkAsk(t, home, laneDisc1)
	if out, err := linkQueue(home, id, "SPL-1"); err != nil {
		t.Fatalf("queue: %s %v", out, err)
	}
	askCall(t, home, action.AskArgs{Fleet: "main", Op: "ack", AskID: id, By: "c-001@" + home.id})
	if _, err := e.st.SetArchived(context.Background(), op, laneDisc1, "HUM-1", time.Now().UTC(), true); err != nil {
		t.Fatal(err)
	}
	if out, err := linkQueue(home, id, "SPL-1"); err != nil || !strings.Contains(out, `"state":"paused"`) {
		t.Errorf("C239 back in line on an archived discussion: %s %v, want it parked", out, err)
	}
	if a := askStates(t, e, op)[id]; a.State != "paused" {
		t.Errorf("C239 stored %+v, want paused", a)
	}
	if n, err := e.st.(store.TopicPauseStore).PauseTopicAsks(context.Background(), op, laneDisc1, time.Now().UTC(), false); err != nil || n != 1 {
		t.Errorf("C239 the unarchive puts %d rows back (%v), want 1", n, err)
	}
}

// linkOpBox is a pinned box of the new operator workspace op.
func linkOpBox(t *testing.T, e *env, op string) *box {
	t.Helper()
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := e.st.CreateTenant(context.Background(), store.Tenant{ID: op, RootPubKey: pub}); err != nil {
		t.Fatal(err)
	}
	b := e.box(op, "box-b", "c-001")
	e.pin(op, b)
	return b
}

// C240: an open lane put is refused without a discussion or an issue
// ("unknown" is none), and on a discussion the hub does not hold or that is
// archived. TWINS: a role seat and a box row pass; a lane whose discussion is
// archived under it still writes its row, live and done; a new lane there is
// refused.
func TestLanePutNeedsLiveLinks(t *testing.T) {
	e, tid, task, _, home, _ := boxArchiveRig(t)
	row := func(id, topic, issue, state string) string {
		return fmt.Sprintf(`{"agent_id":%q,"agent_box":"box-b","topic":%q,"issue_key":%q,"state":%q}`, id, topic, issue, state)
	}
	put := func(name, r, want string) {
		t.Helper()
		_, err := lanePut(t, home, r)
		if want == "" && err != nil {
			t.Errorf("C240 %s: refused %v", name, err)
		}
		if want != "" && (err == nil || !strings.Contains(err.Error(), want)) {
			t.Errorf("C240 %s: %v, want %q", name, err, want)
		}
	}
	put("unknown issue", row("c-801", task, "unknown", "live"), "issue")
	put("unknown discussion", row("c-801", "unknown", "SPL-1", "live"), "discussion")
	put("not held", row("c-801", noTopicDisc, "SPL-1", "live"), "lane_unlinked")
	put("a name, no id", row("c-801", "t-1", "SPL-1", "live"), "lane_unlinked")
	put("linked", row("c-801", laneDisc2, "SPL-1", "live"), "")
	put("role seat", row("c-001", "unknown", "unknown", "live"), "")
	put("box row", row("BOX-0", "unknown", "unknown", "live"), "")
	if _, err := e.st.SetArchived(context.Background(), tid, laneDisc2, "HUM-1", time.Now().UTC(), true); err != nil {
		t.Fatal(err)
	}
	put("a new lane on an archived discussion", row("c-802", laneDisc2, "SPL-1", "live"), "is archived")
	put("the lane that was there", row("c-801", laneDisc2, "SPL-1", "live"), "")
	put("its done write", row("c-801", laneDisc2, "SPL-1", "done"), "")
	put("a new start after done", row("c-801", laneDisc2, "SPL-1", "live"), "is archived")
	put("an old row's done write", row("c-803", "unknown", "unknown", "done"), "")
}
