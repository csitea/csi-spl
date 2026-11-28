package hub_test

import (
	"context"
	"crypto/ed25519"
	"net/http"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Spec 150 v1.8 section 3.3.2, row B18 (SPL-6776; owner HUM-10, t1
// b6c7b21c, poll ab1b0c08 answer A msg 81cbf77e, poll 9e0614a6 msg
// 1aa52a37): a channel's default priority, set by the workspace owner only,
// read on the members and tenant channel lists, and taken by a NEW topic of
// the channel, never by an existing one. Memory store, and Postgres with
// SPOOL_TEST_PG_DSN. The constant round trips of GET /v1/tenant/channels
// stay TestNPlus1RoundTripsTenantChannels's (the value rides its SetReads batch).
// RED CONTROLS (each turns a case below red):
//   - gate on rbac.TenantSettings instead of workspaceOwner: C416 "admin"
//     answers 200;
//   - drop the channelDefaultNewTopic call in commitRowTyped (the box door)
//     or in wuiAfterStore (the browser door): C417 "box" / "browser" read 3;
//   - drop the card.MsgID check: C417 "reply" sets the old topic;
//   - backfill on the PUT: C417 "later change" reads 5 on the old topic;
//   - copy the default to op as the member who sent the post (or drop the
//     operator check): C417 "operator" moves op's ask.

const dpOwner, dpAdmin = "HUM-8", "HUM-9"

// dpEnv is archiveEnv: HUM-8 the owner, HUM-9 an admin, others developers.
func dpEnv(t *testing.T) (*env, string) {
	t.Helper()
	e := archiveEnv(t)
	tid, _ := e.tenant()
	return e, tid
}

func putDefaultPrio(t *testing.T, e *env, tid, ch, as string, v any) (int, map[string]any) {
	t.Helper()
	return call(t, e, tid, http.MethodPut, "/v1/channels/"+ch+"/default-priority", as, map[string]any{"default_priority": v})
}

func mustDefaultPrio(t *testing.T, e *env, tid, ch string, v any) {
	t.Helper()
	if code, out := putDefaultPrio(t, e, tid, ch, dpOwner, v); code != http.StatusOK {
		t.Fatalf("owner PUT %s %v: %d %v", ch, v, code, out)
	}
}

// C416: the owner-only gate, the answer, the 400 / 404 and the read fields.
func TestChannelDefaultPriorityAPI(t *testing.T) {
	e, tid := dpEnv(t)
	if code, out := call(t, e, tid, http.MethodPost, "/v1/channels", "HUM-2", map[string]string{"channel": "ops", "name": "Ops"}); code != http.StatusCreated {
		t.Fatalf("create #ops: %d %v", code, out)
	}
	for _, c := range []struct{ name, as string }{
		{"admin", dpAdmin}, {"member", "HUM-3"}, {"channel creator, not the owner", "HUM-2"}, {"no member session", ""},
	} {
		code, out := putDefaultPrio(t, e, tid, "ops", c.as, 2)
		if code != http.StatusForbidden || out["permission"] != "tenant.owner" {
			t.Fatalf("%s: %d %v, want 403 tenant.owner", c.name, code, out)
		}
	}
	if got := membersDefault(t, e, tid, "ops"); got["default_priority"] != nil || got["effective_default_priority"] != float64(3) {
		t.Fatalf("a refused PUT changed #ops: %v", got)
	}
	code, out := putDefaultPrio(t, e, tid, "ops", dpOwner, 2)
	if code != http.StatusOK || out["channel"] != "ops" || out["default_priority"] != float64(2) ||
		out["effective_priority"] != float64(2) || out["set_by"] != dpOwner || out["set_at"] == "" {
		t.Fatalf("owner PUT: %d %v", code, out)
	}
	if got := membersDefault(t, e, tid, "ops"); got["default_priority"] != float64(2) || got["effective_default_priority"] != float64(2) {
		t.Fatalf("members after the PUT: %v", got)
	}
	mustDefaultPrio(t, e, tid, store.ChannelLobby, 4) // a default channel, no row yet
	rows := tenantChannelDefaults(t, e, tid)
	if rows["ops"] != [2]any{float64(2), float64(2)} || rows[store.ChannelLobby] != [2]any{float64(4), float64(4)} ||
		rows["alerts"] != [2]any{nil, float64(3)} {
		t.Fatalf("GET /v1/tenant/channels defaults: %v", rows)
	}
	if code, out := putDefaultPrio(t, e, tid, "ops", dpOwner, nil); code != http.StatusOK || out["default_priority"] != nil || out["effective_priority"] != float64(3) {
		t.Fatalf("owner PUT null: %d %v", code, out)
	}
	for _, v := range []any{0, 6, "2", 2.5, true} {
		if code, out := putDefaultPrio(t, e, tid, "ops", dpOwner, v); code != http.StatusBadRequest || out["error"] != "bad_json" {
			t.Fatalf("PUT %v: %d %v, want 400 bad_json", v, code, out)
		}
	}
	if code, out := call(t, e, tid, http.MethodPut, "/v1/channels/ops/default-priority", dpOwner, map[string]any{"priority": 2}); code != http.StatusBadRequest {
		t.Fatalf("PUT without default_priority: %d %v", code, out)
	}
	if code, out := putDefaultPrio(t, e, tid, "nope", dpOwner, 2); code != http.StatusNotFound || out["error"] != "unknown_channel" {
		t.Fatalf("unknown channel: %d %v", code, out)
	}
	if code, out := call(t, e, tid, http.MethodPut, "/v1/channels/ops/archive", "HUM-2", nil); code != http.StatusNoContent {
		t.Fatalf("archive #ops: %d %v", code, out)
	}
	if code, out := putDefaultPrio(t, e, tid, "ops", dpOwner, 2); code != http.StatusNotFound || out["error"] != "unknown_channel" {
		t.Fatalf("archived channel: %d %v", code, out)
	}
}

// C416: a demo visitor, in the demo workspace where its role reads, is
// refused by the owner gate too.
func TestChannelDefaultPriorityDemoVisitor(t *testing.T) {
	e, demo := demoEnv(t)
	visitor := seat(t, e, demo, rbac.DemoUser)
	if code, out := putDefaultPrio(t, e, demo, store.ChannelLobby, visitor, 2); code != http.StatusForbidden || out["permission"] != "tenant.owner" {
		t.Fatalf("demo visitor: %d %v, want 403 tenant.owner", code, out)
	}
}

func membersDefault(t *testing.T, e *env, tid, ch string) map[string]any {
	t.Helper()
	code, out := call(t, e, tid, http.MethodGet, "/v1/channels/"+ch+"/members", "HUM-2", nil)
	if code != http.StatusOK {
		t.Fatalf("GET members %s: %d %v", ch, code, out)
	}
	if _, ok := out["default_priority"]; !ok {
		t.Fatalf("no default_priority on GET members %s: %v", ch, out)
	}
	return out
}

// tenantChannelDefaults is each channel's [default_priority, effective_default_priority].
func tenantChannelDefaults(t *testing.T, e *env, tid string) map[string][2]any {
	t.Helper()
	code, out := call(t, e, tid, http.MethodGet, "/v1/tenant/channels", dpAdmin, nil)
	if code != http.StatusOK {
		t.Fatalf("GET /v1/tenant/channels: %d %v", code, out)
	}
	got := map[string][2]any{}
	for _, raw := range out["channels"].([]any) {
		row := raw.(map[string]any)
		got[row["channel"].(string)] = [2]any{row["default_priority"], row["effective_default_priority"]}
	}
	return got
}

// dpBoxes is the one box of each test env (a second e.box of the same id conflicts).
var dpBoxes = map[*env]*box{}

// boxTopic opens a new #lobby topic from GRK-03 on a box and answers its id.
func boxTopic(t *testing.T, e *env, tid string) string {
	t.Helper()
	b, ok := dpBoxes[e]
	if !ok {
		b = e.box(tid, "box-a", "GRK-03")
		e.pin(tid, b)
		dpBoxes[e] = b
		t.Cleanup(func() { delete(dpBoxes, e) })
	}
	s, err := b.c.Dial(context.Background(), wire.RoleCLI)
	if err != nil {
		t.Fatal(err)
	}
	defer closeWait(s)
	task := uuidV4()
	if _, err := s.Send(context.Background(), signedIn(t, b, hub.WUIBox, store.ChannelLobby, "", chanMsg(task, hub.BroadcastID, "note", "a box topic"))); err != nil {
		t.Fatal(err)
	}
	return task
}

// topicHasRow: someone (or the channel default) set task's priority.
func topicHasRow(t *testing.T, e *env, tid, task string) bool {
	t.Helper()
	set, err := e.st.(store.TopicPriorityStore).SetTopicPriorities(context.Background(), tid, []string{task})
	if err != nil {
		t.Fatal(err)
	}
	_, ok := set[task]
	return ok
}

// bornIssue creates a bug issue linked to task and answers its priority.
func bornIssue(t *testing.T, e *env, tid, task string) any {
	t.Helper()
	call(t, e, tid, http.MethodPost, "/v1/issue-labels", "HUM-2", map[string]string{"name": "bug"}) // 409 on the second call
	if code, out := call(t, e, tid, http.MethodPost, "/v1/issues", "HUM-2", map[string]any{"title": "epic", "kind": "epic"}); code != http.StatusCreated && code != http.StatusConflict {
		t.Fatalf("epic: %d %v", code, out)
	}
	code, out := call(t, e, tid, http.MethodPost, "/v1/issues", "HUM-2", map[string]any{"title": "a bug", "epic": "SPL-1",
		"labels": []string{"bug"}, "discussions": []string{task}})
	if code != http.StatusCreated {
		t.Fatalf("issue: %d %v", code, out)
	}
	return issueOf(t, out)["priority"]
}

// C417: a new topic takes the channel default, through both doors; the
// prio:N token beats it; a reply, an existing topic and an unset channel
// take nothing.
func TestChannelDefaultPriorityNewTopic(t *testing.T) {
	t.Run("box: a new topic starts at 2 and its issue is born at 2", func(t *testing.T) {
		e, tid := dpEnv(t)
		mustDefaultPrio(t, e, tid, store.ChannelLobby, 2)
		task := boxTopic(t, e, tid)
		if got := storedPriority(t, e, tid, task); got != 2 {
			t.Fatalf("box topic priority %d, want 2", got)
		}
		if got := bornIssue(t, e, tid, task); got != float64(2) {
			t.Fatalf("issue priority %v, want 2", got)
		}
	})
	t.Run("browser: a new topic starts at 2", func(t *testing.T) {
		e, tid := dpEnv(t)
		mustDefaultPrio(t, e, tid, store.ChannelLobby, 2)
		task := uuidV4()
		sendInto(t, e, tid, "HUM-2", task, "a browser topic", 1)
		if got := storedPriority(t, e, tid, task); got != 2 {
			t.Fatalf("browser topic priority %d, want 2", got)
		}
	})
	t.Run("an explicit 4 beats the bug class default", func(t *testing.T) {
		e, tid := dpEnv(t)
		mustDefaultPrio(t, e, tid, store.ChannelLobby, 4)
		task := uuidV4()
		sendInto(t, e, tid, "HUM-2", task, "a slow channel", 1)
		if got := bornIssue(t, e, tid, task); got != float64(4) {
			t.Fatalf("issue priority %v, want 4 (the channel's, over bug = 2)", got)
		}
	})
	t.Run("an explicit 3 is a stored row too", func(t *testing.T) {
		e, tid := dpEnv(t)
		mustDefaultPrio(t, e, tid, store.ChannelLobby, 3)
		task := boxTopic(t, e, tid)
		if !topicHasRow(t, e, tid, task) {
			t.Fatal("channel default 3 wrote no topic_priorities row")
		}
		if got := bornIssue(t, e, tid, task); got != float64(3) {
			t.Fatalf("issue priority %v, want 3", got)
		}
	})
	t.Run("a trailing prio:4 token beats the channel default", func(t *testing.T) {
		e, tid := dpEnv(t)
		mustDefaultPrio(t, e, tid, store.ChannelLobby, 2)
		task := uuidV4()
		if body := sendInto(t, e, tid, "HUM-2", task, "this one is low prio:4", 1); body != "this one is low" {
			t.Fatalf("stored body %q", body)
		}
		if got := storedPriority(t, e, tid, task); got != 4 {
			t.Fatalf("topic priority %d, want the token's 4", got)
		}
	})
	t.Run("later change: existing topics keep 2, a new one starts at 5", func(t *testing.T) {
		e, tid := dpEnv(t)
		mustDefaultPrio(t, e, tid, store.ChannelLobby, 2)
		old := boxTopic(t, e, tid)
		mustDefaultPrio(t, e, tid, store.ChannelLobby, 5)
		if got := storedPriority(t, e, tid, old); got != 2 {
			t.Fatalf("existing topic %d after the change, want 2", got)
		}
		if got := storedPriority(t, e, tid, boxTopic(t, e, tid)); got != 5 {
			t.Fatalf("new topic %d, want 5", got)
		}
	})
	t.Run("reply: a topic opened before the default stays unset", func(t *testing.T) {
		e, tid := dpEnv(t)
		task := uuidV4()
		sendInto(t, e, tid, "HUM-2", task, "opened while unset", 1)
		mustDefaultPrio(t, e, tid, store.ChannelLobby, 1)
		sendInto(t, e, tid, "HUM-3", task, "a reply", 0)
		if topicHasRow(t, e, tid, task) {
			t.Fatalf("a reply set the topic to %d", storedPriority(t, e, tid, task))
		}
	})
	t.Run("unset channel: no row, the bug class default holds", func(t *testing.T) {
		e, tid := dpEnv(t)
		mustDefaultPrio(t, e, tid, store.ChannelLobby, 4)
		mustDefaultPrio(t, e, tid, store.ChannelLobby, nil)
		task := boxTopic(t, e, tid)
		if topicHasRow(t, e, tid, task) {
			t.Fatal("an unset channel wrote a topic_priorities row")
		}
		if got := bornIssue(t, e, tid, task); got != float64(2) {
			t.Fatalf("issue priority %v, want the bug class 2", got)
		}
	})
}

// C417, v1.6 holds: the default a workspace's own owner set never reorders
// the operator workspace's queue; the operator's owner's default does copy.
func TestChannelDefaultPriorityOperatorQueue(t *testing.T) {
	for _, c := range []struct {
		name, setter  string
		want, wantRow int
	}{
		{"the operator workspace's owner", "HUM-7", 1, 1},
		{"the topic workspace's owner only", "HUM-8", 2, unsetTopicPriority},
	} {
		t.Run(c.name, func(t *testing.T) {
			op := newTenantID("op")
			roles := tenantRoles{op: {"HUM-7": rbac.BizOwner}}
			e := archiveEnv(t, func(o *hub.Options) {
				o.OperatorTenant = op
				o.Authorizer = roles
			})
			pub, _, _ := ed25519.GenerateKey(nil)
			if err := e.st.CreateTenant(context.Background(), store.Tenant{ID: op, RootPubKey: pub}); err != nil {
				t.Fatal(err)
			}
			tid, _ := e.tenant()
			roles[tid] = map[string]string{"HUM-7": rbac.BizOwner, "HUM-8": rbac.BizOwner}
			q := prioQueue{e: e, tid: op, task: uuidV4(), askTopic: uuidV4(), askOther: uuidV4()}
			queuePrioAsks(t, e, op, q)
			if code, out := putDefaultPrio(t, e, tid, store.ChannelLobby, c.setter, 1); code != http.StatusOK {
				t.Fatalf("%s PUT: %d %v", c.setter, code, out)
			}
			sendInto(t, e, tid, "HUM-2", q.task, "the topic the ask works for", 1)
			if got := storedPriority(t, e, tid, q.task); got != 1 {
				t.Fatalf("the topic's own priority %d, want 1", got)
			}
			if got := storedPriority(t, e, op, q.task); got != c.wantRow {
				t.Fatalf("op's row %d, want %d", got, c.wantRow)
			}
			if got := q.position(t); got != c.want {
				t.Fatalf("op's ask at %d, want %d", got, c.want)
			}
		})
	}
}
