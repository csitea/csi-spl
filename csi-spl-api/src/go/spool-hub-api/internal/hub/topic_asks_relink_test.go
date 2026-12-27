package hub_test

import (
	"context"
	"net/http"
	"slices"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// queueRow stores a queued spawn ask of issue key on topic disc, at at.
func queueRow(t *testing.T, r *wsLanesRig, disc, key string, at time.Time) string {
	t.Helper()
	ctx, id, by := context.Background(), uuidV4(), "c-002@"+r.opBox.id
	if _, _, err := r.e.st.PutFleetAsk(ctx, r.op, store.FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task",
		From: by, Topic: disc, Discussion: disc, IssueKey: key, Summary: "ask"}, r.opBox.id, at); err != nil {
		t.Fatal(err)
	}
	if _, err := r.e.st.UpdateFleetAsk(ctx, r.op, store.AskUpdate{Fleet: "main", AskID: id, Op: store.AskQueue,
		By: by, Class: "feature", IssueKey: key}, r.opBox.id, at); err != nil {
		t.Fatal(err)
	}
	return id
}

// wantQueueRow checks where the row id stands.
func wantQueueRow(t *testing.T, r *wsLanesRig, step, id, state, disc string, pos int) {
	t.Helper()
	as, err := r.e.st.ListFleetAsks(context.Background(), r.op, "main", "", false, time.Now())
	i := slices.IndexFunc(as, func(a store.FleetAsk) bool { return a.AskID == id })
	if err != nil || i < 0 {
		t.Fatalf("%s: ask %s: %v", step, id, err)
	}
	if a := as[i]; a.State != state || a.Discussion != disc || a.Position != pos {
		t.Errorf("%s: %s at %d on %s, want %s at %d on %s", step, a.State, a.Position, a.Discussion, state, pos, disc)
	}
}

// C244 (SPL-9351, spec 153 3.45): the queue rows of the open issues follow
// them to the re-incarnated topic, at their place; the closed issue's row
// stays. TWIN: another workspace with a topic of the same id, linked by an
// issue with the same key, moves none of the operator's rows.
func TestTopicIssueMoveTakesQueueRows(t *testing.T) {
	r := newWSLanesRig(t)
	f, at := newReincFix(t, r.e, r.w1, r.w1Admin), time.Now().UTC().Add(-time.Hour)
	first, other := queueRow(t, r, f.old, f.open, at), queueRow(t, r, r.t2, f.open, at.Add(time.Minute))
	closed := queueRow(t, r, f.old, f.done, at.Add(2*time.Minute))
	code, out := call(t, r.e, r.w1, http.MethodPost, "/v1/topics/"+f.old+"/issues/move", r.w1Admin, map[string]any{"to": f.nu})
	if code != http.StatusOK || out["asks_moved"] != float64(1) {
		t.Fatalf("move: %d %v, want asks_moved 1", code, out)
	}
	wantQueueRow(t, r, "moved", first, "queued", f.nu, 1)
	wantQueueRow(t, r, "another topic", other, "queued", r.t2, 2)
	wantQueueRow(t, r, "closed issue", closed, "queued", f.old, 3)

	g := newReincFix(t, r.e, r.w2, r.w2Admin)
	lobbyTopic(t, r.e, r.op, g.old, "## The operator's own\n\nsame id")
	own := queueRow(t, r, g.old, g.open, at.Add(3*time.Minute))
	code, out = call(t, r.e, r.w2, http.MethodPost, "/v1/topics/"+g.old+"/issues/move", r.w2Admin, map[string]any{"to": g.nu})
	if code != http.StatusOK || out["asks_moved"] != float64(0) {
		t.Fatalf("move of a same-id topic: %d %v, want asks_moved 0", code, out)
	}
	wantQueueRow(t, r, "the operator's own topic", own, "queued", g.old, 4)
}
