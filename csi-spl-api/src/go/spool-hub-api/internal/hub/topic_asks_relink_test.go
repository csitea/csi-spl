package hub_test

import (
	"context"
	"crypto/ed25519"
	"net/http"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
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

// wantQueueRow checks where the row id stands; pos -1: at any place.
func wantQueueRow(t *testing.T, r *wsLanesRig, step, id, state, disc string, pos int) {
	t.Helper()
	as, err := r.e.st.ListFleetAsks(context.Background(), r.op, "main", "", false, time.Now())
	i := slices.IndexFunc(as, func(a store.FleetAsk) bool { return a.AskID == id })
	if err != nil || i < 0 {
		t.Fatalf("%s: ask %s: %v", step, id, err)
	}
	if a := as[i]; a.State != state || a.Discussion != disc || (pos >= 0 && a.Position != pos) {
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

// C245 (SPL-9351, spec 153 3.45): a discussion is archived. The queue row of
// an issue with another live discussion goes there and keeps its place; one
// whose issue has none, only an archived one or the issue backlog leaves the
// queue; one note names both. The unarchive brings back the parked ones only,
// and an archive with no row writes no note.
func TestTopicArchiveRelinksOrParksQueueRows(t *testing.T) {
	_, key, _ := ed25519.GenerateKey(nil)
	r := newWSLanesRig(t, func(o *hub.Options) { o.WUIKey = key })
	at := time.Now().UTC().Add(-time.Hour)
	live, gone := uuidV4(), uuidV4()
	lobbyTopic(t, r.e, r.w1, live, "## Goes on here")
	lobbyTopic(t, r.e, r.w1, gone, "## Over")
	arch := func(method, task string) {
		t.Helper()
		if code, out := call(t, r.e, r.w1, method, "/v1/messages/"+task+"/archive", r.w1Admin, nil); code != http.StatusOK {
			t.Fatalf("%s archive: %d %v", method, code, out)
		}
	}
	arch(http.MethodPut, gone)
	row := func(n int, discs ...string) (string, string) {
		t.Helper()
		code, out := call(t, r.e, r.w1, http.MethodPost, "/v1/issues", r.w1Admin, map[string]any{"title": "x", "discussions": discs})
		if code != http.StatusCreated {
			t.Fatalf("issue: %d %v", code, out)
		}
		k := issueOf(t, out)["key"].(string)
		return queueRow(t, r, r.t1, k, at.Add(time.Duration(n)*time.Minute)), k
	}
	only, k1 := row(1, r.t1)
	moved, k2 := row(2, r.t1, live)
	backlog, k3 := row(3, r.t1, store.IssueDiscussionDefault(r.w1))
	notes := func(task string) []string {
		return slices.DeleteFunc(topicBodies(t, r.e, r.w1, r.w1Admin, task), func(b string) bool { return !strings.Contains(b, "ueue") })
	}
	arch(http.MethodPut, r.t1)
	wantQueueRow(t, r, "no other discussion", only, "paused", r.t1, 0)
	wantQueueRow(t, r, "a live one", moved, "queued", live, 1)
	wantQueueRow(t, r, "the issue backlog only", backlog, "paused", r.t1, 0)
	want := []string{"Out of the queue, because this discussion is archived: " + k1 + ", " + k3 +
		". Unarchive it to queue them again.\n\nStill queued, under another live discussion of the issue: " + k2 + " (now /t/" + live + ")."}
	if got := notes(r.t1); !slices.Equal(got, want) {
		t.Errorf("notes %q, want %q", got, want)
	}
	if got := notes(gone); len(got) != 0 {
		t.Errorf("a topic with no row got %q", got)
	}
	arch(http.MethodDelete, r.t1)
	wantQueueRow(t, r, "unarchived", only, "queued", r.t1, -1) // both in one instant: their ids decide
	wantQueueRow(t, r, "unarchived too", backlog, "queued", r.t1, -1)
	wantQueueRow(t, r, "stays moved", moved, "queued", live, 1)
}
