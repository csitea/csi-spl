package hub_test

import (
	"context"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 186 7.1.9 (SPL-7064): PUT /v1/topics/{task_id}/free stores a
// Free up resources (scope all) or Close lane (scope lanes) request and
// posts one notice; lane_op paused answers the live lanes of a topic with a
// young request, with topic_free_* and no topic_paused_at.

func freePath(task string) string { return "/v1/topics/" + task + "/free" }

func storedFree(t *testing.T, e *env, tid, task string) (store.TopicFree, bool) {
	t.Helper()
	f, ok, err := e.st.(store.TopicFreeStore).TopicFreeRequest(context.Background(), tid, task)
	if err != nil {
		t.Fatal(err)
	}
	return f, ok
}

// The route: scope all by default, lanes on request, one notice per
// request, the stored row; no issue is touched.
func TestTopicFreeRoute(t *testing.T) {
	e := pauseEnv(t)
	tid, _ := e.tenant()
	T := uuidV4()
	putCard(t, e, tid, T, "", "HUM-1", hub.WUIBox, 1, time.Now().UTC())
	i := followIssue(t, e, tid, "HUM-1", T)

	code, out := call(t, e, tid, http.MethodPut, freePath(T), "HUM-1", nil)
	if code != http.StatusOK || out["scope"] != "all" || out["requested_by"] != "HUM-1" || out["task_id"] != T || out["requested_at"] == "" {
		t.Fatalf("free: %d %v", code, out)
	}
	if f, ok := storedFree(t, e, tid, T); !ok || f.Scope != store.TopicFreeAll || f.RequestedBy != "HUM-1" {
		t.Fatalf("stored %+v %v", f, ok)
	}
	if n := countContaining(topicBodies(t, e, tid, "HUM-2", T), "Resources of this discussion freed by @HUM-1"); n != 1 {
		t.Fatalf("%d free notices, want 1", n)
	}
	code, out = call(t, e, tid, http.MethodPut, freePath(T), "HUM-2", map[string]any{"scope": "lanes"})
	if code != http.StatusOK || out["scope"] != "lanes" || out["requested_by"] != "HUM-2" {
		t.Fatalf("close lanes: %d %v", code, out)
	}
	if n := countContaining(topicBodies(t, e, tid, "HUM-2", T), "Lanes of this discussion closed by @HUM-2"); n != 1 {
		t.Fatalf("%d close-lanes notices, want 1", n)
	}
	got, err := e.st.(store.Issues).GetIssue(context.Background(), tid, i.Number)
	if err != nil || got.Status != store.IssueWIP {
		t.Fatalf("the issue must stay wip: %+v %v", got.Status, err)
	}
}

// The doors: no session 403, the lobby 409, an unreadable topic 404, a bad
// scope 400, a paused topic 409 topic_paused, an archived one 409
// topic_archived; a policy that does not allow the caller 403. Nothing is
// stored by any of them.
func TestTopicFreeDoors(t *testing.T) {
	e := pauseEnv(t)
	tid, _ := e.tenant()
	now := time.Now().UTC()
	T, P := uuidV4(), uuidV4()
	card := putCard(t, e, tid, T, "", "HUM-1", hub.WUIBox, 1, now)
	putCard(t, e, tid, P, "", "HUM-1", hub.WUIBox, 1, now)
	putCard(t, e, tid, lobby, "", "HUM-1", hub.WUIBox, 1, now)
	if code, out := call(t, e, tid, http.MethodPut, pausePath(P), "HUM-1", nil); code != http.StatusOK {
		t.Fatalf("pause: %d %v", code, out)
	}
	for _, c := range []struct {
		name, task, as string
		body           any
		code           int
		token          string
	}{
		{"no member session", T, "", nil, http.StatusForbidden, ""},
		{"the lobby", lobby, "HUM-1", nil, http.StatusConflict, "lobby_task"},
		{"no uuid", "not-a-uuid", "HUM-1", nil, http.StatusNotFound, "not_found"},
		{"a bad scope", T, "HUM-1", map[string]any{"scope": "some"}, http.StatusBadRequest, "bad_json"},
		{"a paused topic", P, "HUM-1", nil, http.StatusConflict, "topic_paused"},
	} {
		code, out := call(t, e, tid, http.MethodPut, freePath(c.task), c.as, c.body)
		if code != c.code || (c.token != "" && out["error"] != c.token) {
			t.Fatalf("%s: %d %v, want %d %s", c.name, code, out, c.code, c.token)
		}
	}
	setArchivePolicy(t, e, tid, store.ArchivePolicyAdmins)
	if code, out := call(t, e, tid, http.MethodPut, freePath(T), "HUM-2", nil); code != http.StatusForbidden || out["error"] != "not_allowed" {
		t.Fatalf("policy admins, a developer: %d %v", code, out)
	}
	setArchivePolicy(t, e, tid, store.ArchivePolicyEveryone)
	if code, out := call(t, e, tid, http.MethodPut, "/v1/messages/"+card+"/archive", "HUM-1", nil); code != http.StatusOK {
		t.Fatalf("archive: %d %v", code, out)
	}
	if code, out := call(t, e, tid, http.MethodPut, freePath(T), "HUM-1", nil); code != http.StatusConflict || out["error"] != "topic_archived" {
		t.Fatalf("archived topic: %d %v", code, out)
	}
	for _, task := range []string{T, P} {
		if _, ok := storedFree(t, e, tid, task); ok {
			t.Fatalf("a refused request stored %s", task)
		}
	}
}

// lane_op paused answers the live lanes of a topic with a request younger
// than the window, in either workspace, with topic_free_* and no
// topic_paused_at; a pause wins over a request; an old request answers
// nothing. RED CONTROL: drop laneFreeRow's append in lanePaused -> c-711
// and c-712 are not answered.
func TestFleetLaneFreeRows(t *testing.T) {
	r := newWSLanesRig(t)
	ctx, now := context.Background(), time.Now().UTC()
	fs := r.e.st.(store.TopicFreeStore)
	old := uid.New()
	lobbyTopic(t, r.e, r.op, old, "## Old request\n\nlive")
	laneAt(t, r.fleetTokensRig, "c-711", "box-a", r.opTopic, "", now)
	laneAt(t, r.fleetTokensRig, "c-712", "box-b", r.t1, "", now)
	laneAt(t, r.fleetTokensRig, "c-713", "box-a", old, "", now)
	rows := func(box string) map[string]hub.LaneRow {
		t.Helper()
		got := map[string]hub.LaneRow{}
		for _, l := range laneCall(t, r.opBox, action.LaneArgs{Fleet: "main", Paused: true, Box: box}).Lanes {
			got[l.AgentID] = l
		}
		return got
	}
	if got := rows(""); len(got) != 0 {
		t.Fatalf("no request yet, answered %v", got)
	}
	if _, err := fs.SetTopicFree(ctx, r.op, r.opTopic, store.TopicFreeLanes, "HUM-1", now); err != nil {
		t.Fatal(err)
	}
	if _, err := fs.SetTopicFree(ctx, r.w1, r.t1, store.TopicFreeAll, "HUM-7", now); err != nil {
		t.Fatal(err)
	}
	if _, err := fs.SetTopicFree(ctx, r.op, old, store.TopicFreeAll, "HUM-1", now.Add(-31*time.Minute)); err != nil {
		t.Fatal(err)
	}
	got := rows("")
	if len(got) != 2 || got["c-713"].AgentID != "" {
		t.Fatalf("free rows %v, want c-711 and c-712 (c-713's request is past the window)", got)
	}
	for id, want := range map[string][2]string{"c-711": {"HUM-1", "lanes"}, "c-712": {"HUM-7", "all"}} {
		l := got[id]
		if _, err := time.Parse(time.RFC3339, l.TopicFreeAt); err != nil || l.TopicFreeBy != want[0] || l.TopicFreeScope != want[1] || l.TopicPausedAt != "" || l.IssueHeld != nil {
			t.Errorf("%s: %+v, want free by %s scope %s, no pause fields", id, l, want[0], want[1])
		}
	}
	if got := rows("box-b"); len(got) != 1 || got["c-712"].AgentID == "" {
		t.Errorf("box-b: %v, want c-712 only", got)
	}
	if _, err := r.e.st.(store.TopicPauseStore).SetTopicPaused(ctx, r.w1, r.t1, "HUM-7", "", now, true); err != nil {
		t.Fatal(err)
	}
	if l := rows("box-b")["c-712"]; l.TopicPausedAt == "" || l.TopicFreeAt != "" {
		t.Errorf("a paused topic answers the pause, not the free-up: %+v", l)
	}
}
