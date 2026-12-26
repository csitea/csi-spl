package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 153 section 3.8, case C213 (SPL-8006; owner HUM-10, t1 aab86a9a, msg
// cb7082d5: "the queue must also show all of the linked objects the same way
// the live lanes do it"): a queued row links what the hub holds for its ask
// as a live row links its own. Measured on prd 2026-12-14: 44 queued asks,
// 34 whose topic names no hub topic (32 dispatch-<word>, 2 other tasks), 29
// of them with their discussion stored. RED CONTROL (master 708c98d11): the topic is "" for
// a dispatch-<word> ask that names its discussion, and no row carries its
// brief.

// queueAskDisc is queueAsk with the ask's discussion.
func queueAskDisc(t *testing.T, r *wsLanesRig, topic, disc, summary, placement string) {
	t.Helper()
	ctx, id, box := context.Background(), uid.New(), r.opBox.id
	at := time.Now().Add(-time.Minute)
	if _, _, err := r.e.st.PutFleetAsk(ctx, r.op, store.FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task",
		From: "c-002@" + box, Topic: topic, Discussion: disc, Summary: summary}, box, at); err != nil {
		t.Fatalf("ask %s: %v", placement, err)
	}
	if _, err := r.e.st.UpdateFleetAsk(ctx, r.op, store.AskUpdate{Fleet: "main", AskID: id, Op: store.AskQueue,
		By: "c-001@" + box, Placement: placement, Class: "bug", IssueKey: "SPL-1"}, box, at.Add(time.Second)); err != nil {
		t.Fatalf("queue %s: %v", placement, err)
	}
}

// queuedLinkRow is the part of a lanes row C213 reads.
type queuedLinkRow struct {
	State      string `json:"state"`
	Brief      string `json:"brief"`
	Scope      string `json:"scope"`
	TopicID    string `json:"topic_id"`
	TopicTitle string `json:"topic_title"`
	Workspace  string `json:"workspace"`
	Discussion string `json:"discussion"`
}

func queuedLinkRows(t *testing.T, raw []byte) map[string]queuedLinkRow {
	t.Helper()
	var v struct {
		Lanes []queuedLinkRow `json:"lanes"`
	}
	if err := json.Unmarshal(raw, &v); err != nil {
		t.Fatal(err)
	}
	out := map[string]queuedLinkRow{}
	for _, l := range v.Lanes {
		if l.State == "queued" {
			out[l.Brief+"|"+l.Scope] = l
		}
	}
	return out
}

// C213.
func TestLanesQueuedLinkedObjects(t *testing.T) {
	r := newWSLanesRig(t)
	queueAskDisc(t, r, "dispatch-spec206-r08", r.opTopic, "QUEUE op row", "claude:c003-spec206-r08")
	queueAskDisc(t, r, "dispatch-w1-row", r.t1, "QUEUE w1 row", "claude:c003-w1-row")
	queueAskDisc(t, r, "gc-sat", noTopicDisc, "", "mistral:c001-gc")

	code, body := call(t, r.e, r.op, http.MethodGet, fleetLanesPath, r.admin, nil)
	raw, _ := json.Marshal(body)
	if code != http.StatusOK {
		t.Fatalf("operator lanes: %d %s", code, raw)
	}
	got := queuedLinkRows(t, raw)
	want := []queuedLinkRow{
		// the ask's topic names no hub topic: its discussion is the row's topic
		{State: "queued", Brief: "c003-spec206-r08", Scope: "QUEUE op row", TopicID: r.opTopic, TopicTitle: "Operator only", Workspace: r.op, Discussion: r.opTopic},
		// a discussion of another workspace places the row there (3.8)
		{State: "queued", Brief: "c003-w1-row", Scope: "QUEUE w1 row", TopicID: r.t1, Workspace: r.w1, Discussion: r.t1},
		// a discussion no workspace holds: no title, the operator's; no summary: the scope is the brief slug
		{State: "queued", Brief: "c001-gc", Scope: "c001-gc", TopicID: noTopicDisc, Workspace: r.op, Discussion: noTopicDisc},
	}
	for _, w := range want {
		g, ok := got[w.Brief+"|"+w.Scope]
		if !ok {
			t.Errorf("C213: no queued row %s|%s in %s", w.Brief, w.Scope, raw)
			continue
		}
		if g.TopicTitle != "" && w.TopicTitle == "" {
			w.TopicTitle = g.TopicTitle // another workspace's title: the door decides, not this case
		}
		if g != w {
			t.Errorf("C213 row %s:\n got %+v\nwant %+v", w.Brief, g, w)
		}
	}

	// The workspace route lists w1's queued row on its topic, never the brief slug (C40).
	v, wraw := wsLanes(t, r, r.w1, r.w1Admin, http.StatusOK)
	n := 0
	for _, l := range v.Lanes {
		if l.State == "queued" {
			n++
			if l.TopicID != r.t1 || l.Scope != "QUEUE w1 row" {
				t.Errorf("C213 w1 queued row: %+v", l)
			}
		}
	}
	if n != 1 {
		t.Errorf("C213: w1 sees %d queued rows, want 1: %s", n, wraw)
	}
	for _, leak := range []string{"c003-w1-row", "c003-spec206-r08", "Operator only"} {
		if strings.Contains(wraw, leak) {
			t.Errorf("C213: %q in w1's answer: %s", leak, wraw)
		}
	}
}
