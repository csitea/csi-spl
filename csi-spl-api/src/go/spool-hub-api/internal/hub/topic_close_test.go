package hub_test

import (
	"context"
	"crypto/ed25519"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 186 7.1.9 definitions 3 and 4 (SPL-7064; owner poll 2aa904ee, msg
// be784a9c): PUT /v1/topics/{task_id}/close = Archive + Free up resources
// now; PUT /v1/topics/{task_id}/discard = the topic's open and queued spawn
// asks declined, then Close.

func closePath(task, act string) string { return "/v1/topics/" + task + "/" + act }

// closeEnv is pauseEnv with an operator workspace, which holds the asks.
func closeEnv(t *testing.T) (*env, string) {
	t.Helper()
	op := newTenantID("op")
	e := pauseEnv(t, func(o *hub.Options) { o.OperatorTenant = op })
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := e.st.CreateTenant(context.Background(), store.Tenant{ID: op, RootPubKey: pub}); err != nil {
		t.Fatal(err)
	}
	return e, op
}

// putAsk stores an orch ask of discussion in op's fleet main, then applies
// ops (queue, ack) to it, and answers its id.
func putAsk(t *testing.T, e *env, op, discussion string, ops ...string) string {
	t.Helper()
	ctx, now := context.Background(), time.Now().UTC()
	id := uuidV4()
	if _, _, err := e.st.PutFleetAsk(ctx, op, store.FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task",
		From: "c-002@box-a", Topic: "dispatch-" + discussion[:8], Summary: "SPAWN REQUEST " + id[:8], Discussion: discussion}, "box-a", now); err != nil {
		t.Fatal(err)
	}
	for _, o := range ops {
		u := store.AskUpdate{Fleet: "main", AskID: id, Op: o, By: "c-001@box-a", Class: "feature", IssueKey: "SPL-1"}
		if _, err := e.st.UpdateFleetAsk(ctx, op, u, "box-a", now); err != nil {
			t.Fatalf("%s: %v", o, err)
		}
	}
	return id
}

// askStates is each ask of op's fleet main by id, the closed ones too.
func askStates(t *testing.T, e *env, op string) map[string]store.FleetAsk {
	t.Helper()
	as, err := e.st.ListFleetAsks(context.Background(), op, "main", "", true, time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}
	out := map[string]store.FleetAsk{}
	for _, a := range as {
		out[a.AskID] = a
	}
	return out
}

func archivedAt(t *testing.T, e *env, tid, card string) time.Time {
	t.Helper()
	st, err := e.st.CardState(context.Background(), tid, card, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	return st.ArchivedAt
}

// Discard declines the topic's open, queued and paused asks (paused: a
// queued ask parked by the topic's pause, rdb 0346; not an acked one, not
// another topic's), stores a Free up request (scope all) with its notice,
// archives the topic and sets its open linked issue diss. Close does the
// same without touching any ask. HUM-8 owns every workspace here (roleOf),
// the operator one too, so may decline op's asks (discardOperatorTenant). RED CONTROL: drop the
// declineDiscussionAsks call in topicClose -> "declined 0, want 3".
func TestTopicCloseAndDiscard(t *testing.T) {
	e, op := closeEnv(t)
	tid, _ := e.tenant()
	now := time.Now().UTC()
	D, C := uuidV4(), uuidV4()
	dCard := putCard(t, e, tid, D, "", "HUM-1", hub.WUIBox, 1, now)
	cCard := putCard(t, e, tid, C, "", "HUM-1", hub.WUIBox, 1, now)
	i := followIssue(t, e, tid, "HUM-1", D)
	open, queued, acked := putAsk(t, e, op, D), putAsk(t, e, op, D, store.AskQueue), putAsk(t, e, op, D, store.AskAck)
	parked := putAsk(t, e, op, D, store.AskQueue, store.AskPause)
	cAsk := putAsk(t, e, op, C)

	code, out := call(t, e, tid, http.MethodPut, closePath(D, "discard"), "HUM-8", nil)
	if code != http.StatusOK || out["act"] != "discard" || out["declined"] != float64(3) || out["scope"] != "all" || out["archived_at"] == nil {
		t.Fatalf("discard: %d %v, want declined 3", code, out)
	}
	as := askStates(t, e, op)
	for _, id := range []string{open, queued, parked} {
		if a := as[id]; a.State != "declined" || !strings.HasPrefix(a.Reason, "discussion discarded by HUM-8") {
			t.Fatalf("ask %s: %s %q, want declined", id[:8], a.State, a.Reason)
		}
	}
	if as[acked].State != "acked" || as[cAsk].State != "open" {
		t.Fatalf("acked %s, other topic's %s: both must stay", as[acked].State, as[cAsk].State)
	}
	if f, ok := storedFree(t, e, tid, D); !ok || f.Scope != store.TopicFreeAll || f.RequestedBy != "HUM-8" {
		t.Fatalf("free request %+v %v", f, ok)
	}
	if archivedAt(t, e, tid, dCard).IsZero() {
		t.Fatal("a discarded topic must be archived")
	}
	if n := countContaining(topicBodies(t, e, tid, "HUM-2", D), "Discussion discarded"); n != 1 {
		t.Fatalf("%d discard notices, want 1", n)
	}
	if got, err := e.st.(store.Issues).GetIssue(context.Background(), tid, i.Number); err != nil || got.Status != store.IssueDiss {
		t.Fatalf("the linked issue must go diss: %v %v", got.Status, err)
	}

	code, out = call(t, e, tid, http.MethodPut, closePath(C, "close"), "HUM-2", nil)
	if code != http.StatusOK || out["act"] != "close" || out["declined"] != float64(0) || out["requested_by"] != "HUM-2" {
		t.Fatalf("close: %d %v", code, out)
	}
	if archivedAt(t, e, tid, cCard).IsZero() || askStates(t, e, op)[cAsk].State != "open" {
		t.Fatal("close must archive and leave the asks")
	}
	if n := countContaining(topicBodies(t, e, tid, "HUM-2", C), "Discussion closed (archived) by @HUM-2"); n != 1 {
		t.Fatalf("%d close notices, want 1", n)
	}
	// a second close: the topic is archived
	if code, out = call(t, e, tid, http.MethodPut, closePath(C, "close"), "HUM-1", nil); code != http.StatusConflict || out["error"] != "topic_archived" {
		t.Fatalf("second close: %d %v", code, out)
	}
}

// R7 W1 of SPL-7064: a Discard declines op's asks only for op's own topic
// or a member who owns op (priorityOperatorTenant's rule). HUM-8 owns the
// topic's workspace but not op, HUM-2 is a developer there: their Discard
// closes the topic and declines nothing; HUM-7, op's owner, declines.
// RED CONTROL: make discardOperatorTenant answer op without the owner check
// -> "HUM-8: 200 map[... declined:1 ...], declined want 0".
func TestTopicDiscardOtherWorkspace(t *testing.T) {
	op := newTenantID("op")
	roles := tenantRoles{op: {"HUM-7": rbac.BizOwner}}
	e := pauseEnv(t, func(o *hub.Options) {
		o.OperatorTenant = op
		o.Authorizer = roles
	})
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := e.st.CreateTenant(context.Background(), store.Tenant{ID: op, RootPubKey: pub}); err != nil {
		t.Fatal(err)
	}
	tid, _ := e.tenant()
	roles[tid] = map[string]string{"HUM-7": rbac.BizOwner, "HUM-8": rbac.BizOwner}
	now := time.Now().UTC()
	for _, c := range []struct {
		as   string
		want float64
	}{{"HUM-8", 0}, {"HUM-2", 0}, {"HUM-7", 1}} {
		D := uuidV4()
		card := putCard(t, e, tid, D, "", "HUM-1", hub.WUIBox, 1, now)
		ask := putAsk(t, e, op, D)
		code, out := call(t, e, tid, http.MethodPut, closePath(D, "discard"), c.as, nil)
		if code != http.StatusOK || out["declined"] != c.want {
			t.Fatalf("%s: %d %v, declined want %v", c.as, code, out, c.want)
		}
		if st := askStates(t, e, op)[ask].State; (c.want == 0) != (st == "open") {
			t.Fatalf("%s: op's ask is %s", c.as, st)
		}
		if archivedAt(t, e, tid, card).IsZero() {
			t.Fatalf("%s: the topic must be archived", c.as)
		}
	}
}

// The doors: no session 403, the lobby 409, an unreadable topic 404, a
// policy that does not allow the caller 403; a paused topic is closed (the
// archive lifts the pause). A refused Discard declines nothing, archives
// nothing.
func TestTopicCloseDoors(t *testing.T) {
	e, op := closeEnv(t)
	tid, _ := e.tenant()
	now := time.Now().UTC()
	T, P := uuidV4(), uuidV4()
	card := putCard(t, e, tid, T, "", "HUM-1", hub.WUIBox, 1, now)
	pCard := putCard(t, e, tid, P, "", "HUM-1", hub.WUIBox, 1, now)
	putCard(t, e, tid, lobby, "", "HUM-1", hub.WUIBox, 1, now)
	ask := putAsk(t, e, op, T)
	for _, c := range []struct {
		name, task, act, as string
		code                int
		token               string
	}{
		{"no member session", T, "discard", "", http.StatusForbidden, ""},
		{"the lobby", lobby, "close", "HUM-1", http.StatusConflict, "lobby_task"},
		{"no uuid", "not-a-uuid", "discard", "HUM-1", http.StatusNotFound, "not_found"},
	} {
		code, out := call(t, e, tid, http.MethodPut, closePath(c.task, c.act), c.as, nil)
		if code != c.code || (c.token != "" && out["error"] != c.token) {
			t.Fatalf("%s: %d %v, want %d %s", c.name, code, out, c.code, c.token)
		}
	}
	setArchivePolicy(t, e, tid, store.ArchivePolicyAdmins)
	if code, out := call(t, e, tid, http.MethodPut, closePath(T, "discard"), "HUM-2", nil); code != http.StatusForbidden || out["error"] != "not_allowed" {
		t.Fatalf("policy admins, a developer: %d %v", code, out)
	}
	setArchivePolicy(t, e, tid, store.ArchivePolicyEveryone)
	if askStates(t, e, op)[ask].State != "open" || !archivedAt(t, e, tid, card).IsZero() {
		t.Fatal("a refused discard must decline and archive nothing")
	}
	if _, ok := storedFree(t, e, tid, T); ok {
		t.Fatal("a refused discard stored a free-up request")
	}
	if code, out := call(t, e, tid, http.MethodPut, pausePath(P), "HUM-1", nil); code != http.StatusOK {
		t.Fatalf("pause: %d %v", code, out)
	}
	if code, out := call(t, e, tid, http.MethodPut, closePath(P, "close"), "HUM-1", nil); code != http.StatusOK {
		t.Fatalf("close a paused topic: %d %v", code, out)
	}
	if storedPause(t, e, tid, P).Paused() || archivedAt(t, e, tid, pCard).IsZero() {
		t.Fatal("closing a paused topic must lift the pause and archive it")
	}
}
