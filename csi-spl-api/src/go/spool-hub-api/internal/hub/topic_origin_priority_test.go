package hub_test

import (
	"context"
	"crypto/ed25519"
	"net/http"
	"testing"
	"time"

	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
)

// Spec 150 section 3.3.3 (SPL-9415; owner HUM-10, t1 d32137c3 msg
// b002184d): a new discussion takes the priority of the discussion or issue
// it was started from, named by the send's optional `origin` frame field
// (browser and box), or, for an #issues topic, its own issue. Order: a
// prio:N token, the origin, the channel default, unset. Only an origin of
// the workspace the poster can read counts. Memory store, and Postgres with
// SPOOL_TEST_PG_DSN.
// RED CONTROLS (each turns a case below red):
//   - drop the originPriority call in channelDefaultNewTopic: every "takes"
//     case reads the channel default or 3 (origin_test RED in the commit);
//   - drop the originReadable check: "private" reads 1 for the outsider;
//   - gate wuiAfterStore's / commitRowTyped's call on is_parent 1: the
//     "first comment" cases read 3 (a browser and an agent comment are
//     posted at is_parent 0);
//   - drop agentComment's withTopicOrigin: the agent's first comment reads 3;
//   - drop the guest check in originPriority: "a guest" reads 1;
//   - ask canReadChannel, not canReadTopic: "a locked box" reads 1;
//   - read the claim in wuiSend only (not onSend): "box" reads 3;
//   - drop the openingCard check: "reply" sets the existing topic.

// originSend posts body as member into task of channel as a browser
// opening post (is_parent 1), claiming origin ("" = none). id, when given,
// is the msg_id (a resend), else a fresh one.
func originSend(t *testing.T, e *env, tid, member, channel, task, body, origin string, id ...string) {
	t.Helper()
	mid := uuidV4()
	if len(id) > 0 {
		mid = id[0]
	}
	f := map[string]any{"msg_id": mid, "task_id": task, "body": body, "is_parent": 1, "channel": channel}
	if origin != "" {
		f["origin"] = origin
	}
	originFrame(t, e, tid, member, f)
}

// issueComment posts body into the issue discussion task as the WUI's issue
// pane does (useIssueComments.ts sendToDiscussion): #issues, is_parent 0.
func issueComment(t *testing.T, e *env, tid, member, task, body string) {
	t.Helper()
	originFrame(t, e, tid, member, map[string]any{"msg_id": uuidV4(), "task_id": task, "body": body, "is_parent": 0, "channel": store.ChannelIssues})
}

// originFrame sends f as member ("" = a guest); the token frame after it is
// the barrier for the after-ack steps (sendInto's).
func originFrame(t *testing.T, e *env, tid, member string, f map[string]any) {
	t.Helper()
	as := member
	if as == "" {
		as = "Guest"
	}
	c := dialMember(t, e, tid, as, member)
	f["type"], f["kind"] = "send", "note"
	wsjson.Write(context.Background(), c, f) //nolint:errcheck
	if ack := readType(t, c, "ack"); ack["type"] != "ack" {
		t.Fatalf("%s %q: %v", as, f["body"], ack)
	}
	wsjson.Write(context.Background(), c, map[string]string{"type": "token"}) //nolint:errcheck
	if tok := readType(t, c, "token"); tok["type"] != "token" {
		t.Fatalf("token barrier: %v", tok)
	}
}

// originBox is a pinned box running GRK-03.
func originBox(t *testing.T, e *env, tid string) *box {
	t.Helper()
	b := e.box(tid, "box-a", "GRK-03")
	e.pin(tid, b)
	return b
}

// originBoxTopic opens a new #lobby topic from GRK-03 on b, its frame
// claiming origin, and answers its id.
func originBoxTopic(t *testing.T, b *box, origin string) string {
	t.Helper()
	s, err := b.c.Dial(context.Background(), wire.RoleCLI)
	if err != nil {
		t.Fatal(err)
	}
	defer closeWait(s)
	task := uuidV4()
	env := signedIn(t, b, hub.WUIBox, store.ChannelLobby, "", chanMsg(task, hub.BroadcastID, "note", "a box topic"))
	if _, err := s.SendClaims(context.Background(), env, hubclient.Claims{Origin: origin}); err != nil {
		t.Fatal(err)
	}
	return task
}

// setPrio sets task's priority in tid as the owner, through the store.
func setPrio(t *testing.T, e *env, tid, task string, p int) {
	t.Helper()
	if _, err := e.st.(store.TopicPriorityStore).SetTopicPriority(context.Background(), tid, task, p, dpOwner, time.Now().UTC()); err != nil {
		t.Fatal(err)
	}
}

// originTopic stores an opening card of a #lobby topic and answers its id.
func originTopic(t *testing.T, e *env, tid string) string {
	t.Helper()
	task := uuidV4()
	putCard(t, e, tid, task, "", "HUM-2", hub.WUIBox, 1, time.Now().UTC().Add(-time.Minute))
	return task
}

// agentIssueComment is `spool issue comment <key>` by GRK-03 on b: the
// hub's agentComment, is_parent 0.
func agentIssueComment(t *testing.T, b *box, key, body string) {
	t.Helper()
	ctx := context.Background()
	s, err := b.c.Dial(ctx, wire.RoleBox) // announces GRK-03
	if err != nil {
		t.Fatal(err)
	}
	defer closeWait(s)
	if _, err := action.Issue(ctx, b.cfg, action.IssueArgs{Op: "comment", As: "GRK-03", Ref: key, Body: body, Hub: b.c}); err != nil {
		t.Fatal(err)
	}
}

// privTopic is a topic at 1 in the private channel #priv, HUM-1 its only
// person.
func privTopic(t *testing.T, e *env, tid string) string {
	t.Helper()
	ctx, now := context.Background(), time.Now().UTC()
	if err := e.st.CreateChannel(ctx, store.Channel{TenantID: tid, ChannelID: "priv", Name: "priv", CreatedBy: "HUM-1", CreatedAt: now}); err != nil {
		t.Fatal(err)
	}
	if err := e.st.AddChannelHumans(ctx, tid, "priv", []string{"HUM-1"}, "HUM-1", now); err != nil {
		t.Fatal(err)
	}
	from := uuidV4()
	putRow(t, e, tid, from, "priv", "HUM-1", "CLE-07", "private", now.Add(-time.Minute))
	setPrio(t, e, tid, from, 1)
	return from
}

// originIssue creates an issue at priority p and answers its key and topic.
func originIssue(t *testing.T, e *env, tid string, p int) (string, string) {
	t.Helper()
	if code, out := call(t, e, tid, http.MethodPost, "/v1/issues", "HUM-2", map[string]any{"title": "epic", "kind": "epic"}); code != http.StatusCreated && code != http.StatusConflict {
		t.Fatalf("epic: %d %v", code, out)
	}
	code, out := call(t, e, tid, http.MethodPost, "/v1/issues", "HUM-2", map[string]any{"title": "the issue", "epic": "SPL-1", "priority": p})
	if code != http.StatusCreated {
		t.Fatalf("issue: %d %v", code, out)
	}
	i := issueOf(t, out)
	key, _ := i["key"].(string)
	task, _ := i["task_id"].(string)
	if key == "" || task == "" {
		t.Fatalf("issue without key or task: %v", i)
	}
	return key, task
}

// C-origin: a new topic takes its origin's set priority, through both doors.
func TestTopicOriginPriorityTakes(t *testing.T) {
	t.Run("browser: from a discussion at 1, the new one reads 1", func(t *testing.T) {
		e, tid := dpEnv(t)
		from := originTopic(t, e, tid)
		setPrio(t, e, tid, from, 1)
		task := uuidV4()
		originSend(t, e, tid, "HUM-2", store.ChannelLobby, task, "a tangent", from)
		if got := storedPriority(t, e, tid, task); got != 1 {
			t.Fatalf("new topic %d, want the origin's 1", got)
		}
	})
	t.Run("box: from a discussion at 1, the new one reads 1", func(t *testing.T) {
		e, tid := dpEnv(t)
		from := originTopic(t, e, tid)
		setPrio(t, e, tid, from, 1)
		if got := storedPriority(t, e, tid, originBoxTopic(t, originBox(t, e, tid), from)); got != 1 {
			t.Fatalf("new box topic %d, want the origin's 1", got)
		}
	})
	t.Run("an explicit 3 on the origin beats a channel default of 2", func(t *testing.T) {
		e, tid := dpEnv(t)
		mustDefaultPrio(t, e, tid, store.ChannelLobby, 2)
		from := originTopic(t, e, tid)
		setPrio(t, e, tid, from, 3)
		task := uuidV4()
		originSend(t, e, tid, "HUM-2", store.ChannelLobby, task, "a tangent", from)
		if got := storedPriority(t, e, tid, task); got != 3 || !topicHasRow(t, e, tid, task) {
			t.Fatalf("new topic %d (row %v), want the origin's stored 3", got, topicHasRow(t, e, tid, task))
		}
	})
	t.Run("an origin with none set: the channel default 2 holds", func(t *testing.T) {
		e, tid := dpEnv(t)
		mustDefaultPrio(t, e, tid, store.ChannelLobby, 2)
		task := uuidV4()
		originSend(t, e, tid, "HUM-2", store.ChannelLobby, task, "a tangent", originTopic(t, e, tid))
		if got := storedPriority(t, e, tid, task); got != 2 {
			t.Fatalf("new topic %d, want the channel's 2", got)
		}
	})
	t.Run("an origin with none set and no channel default: unset", func(t *testing.T) {
		e, tid := dpEnv(t)
		task := uuidV4()
		originSend(t, e, tid, "HUM-2", store.ChannelLobby, task, "a tangent", originTopic(t, e, tid))
		if topicHasRow(t, e, tid, task) {
			t.Fatalf("an unset origin wrote %d", storedPriority(t, e, tid, task))
		}
	})
	t.Run("from an issue at 1: the issue's own priority", func(t *testing.T) {
		e, tid := dpEnv(t)
		mustDefaultPrio(t, e, tid, store.ChannelLobby, 4)
		key, _ := originIssue(t, e, tid, 1)
		task := uuidV4()
		originSend(t, e, tid, "HUM-2", store.ChannelLobby, task, "from the issue", key)
		if got := storedPriority(t, e, tid, task); got != 1 {
			t.Fatalf("new topic %d, want issue %s's 1", got, key)
		}
	})
	t.Run("a prio:4 token beats the origin's 1", func(t *testing.T) {
		e, tid := dpEnv(t)
		from := originTopic(t, e, tid)
		setPrio(t, e, tid, from, 1)
		task := uuidV4()
		originSend(t, e, tid, "HUM-2", store.ChannelLobby, task, "a slow tangent prio:4", from)
		if got := storedPriority(t, e, tid, task); got != 4 {
			t.Fatalf("new topic %d, want the token's 4", got)
		}
	})
	t.Run("a copy: a later change of the origin does not move it", func(t *testing.T) {
		e, tid := dpEnv(t)
		from := originTopic(t, e, tid)
		setPrio(t, e, tid, from, 1)
		task := uuidV4()
		originSend(t, e, tid, "HUM-2", store.ChannelLobby, task, "a tangent", from)
		setPrio(t, e, tid, from, 5)
		if got := storedPriority(t, e, tid, task); got != 1 {
			t.Fatalf("new topic %d after the origin moved to 5, want 1", got)
		}
	})
}

// SPL-10195: a box send may claim the priority itself (an alert starts at the
// one of its kind). RED CONTROL: drop the boxPrioRe case in originPriority and
// every box case reads the channel's 2; drop its !o.browser and the browser
// case reads 1.
func TestTopicOriginPriorityBoxClaim(t *testing.T) {
	e, tid := dpEnv(t)
	mustDefaultPrio(t, e, tid, store.ChannelLobby, 2)
	b := originBox(t, e, tid)
	for claim, want := range map[string]int{"prio:1": 1, "prio:4": 4, "prio:5": 5, "prio:0": 2, "prio:6": 2, "prio:12": 2, "xprio:1": 2, "prio:1\n": 1} {
		if got := storedPriority(t, e, tid, originBoxTopic(t, b, claim)); got != want {
			t.Errorf("box claim %q: new topic %d, want %d", claim, got, want)
		}
	}
	task := uuidV4()
	originSend(t, e, tid, "HUM-2", store.ChannelLobby, task, "a tangent", "prio:1")
	if got := storedPriority(t, e, tid, task); got != 2 {
		t.Errorf("browser claim prio:1: new topic %d, want the channel's 2", got)
	}
}

// C-origin doors: a claim that does not count is answered like none at all;
// a reply and a resend take nothing.
func TestTopicOriginPriorityDoors(t *testing.T) {
	t.Run("another workspace's topic: the same as an unknown one", func(t *testing.T) {
		e, tid := dpEnv(t)
		mustDefaultPrio(t, e, tid, store.ChannelLobby, 2)
		other := newTenantID("other")
		pub, _, _ := ed25519.GenerateKey(nil)
		if err := e.st.CreateTenant(context.Background(), store.Tenant{ID: other, RootPubKey: pub}); err != nil {
			t.Fatal(err)
		}
		from := uuidV4()
		putRow(t, e, other, from, store.ChannelLobby, "HUM-2", "CLE-07", "elsewhere", time.Now().UTC())
		setPrio(t, e, other, from, 1)
		for name, claim := range map[string]string{"other workspace": from, "unknown": uuidV4(), "no issue": "SPL-999"} {
			task := uuidV4()
			originSend(t, e, tid, "HUM-2", store.ChannelLobby, task, "a tangent", claim)
			if got := storedPriority(t, e, tid, task); got != 2 {
				t.Errorf("%s: new topic %d, want the channel's 2", name, got)
			}
		}
	})
	t.Run("a private channel the poster cannot read gives nothing", func(t *testing.T) {
		e, tid := dpEnv(t)
		from := privTopic(t, e, tid)
		outsider := uuidV4()
		originSend(t, e, tid, "HUM-2", store.ChannelLobby, outsider, "a tangent", from)
		if topicHasRow(t, e, tid, outsider) {
			t.Fatalf("an outsider's topic took the private origin's %d", storedPriority(t, e, tid, outsider))
		}
		member := uuidV4()
		originSend(t, e, tid, "HUM-1", store.ChannelLobby, member, "a tangent", from)
		if got := storedPriority(t, e, tid, member); got != 1 {
			t.Fatalf("CONTROL: the channel member's topic %d, want 1", got)
		}
	})
	t.Run("a reply into an existing topic takes nothing", func(t *testing.T) {
		e, tid := dpEnv(t)
		from := originTopic(t, e, tid)
		setPrio(t, e, tid, from, 1)
		old := originTopic(t, e, tid)
		originSend(t, e, tid, "HUM-3", store.ChannelLobby, old, "a later top-level post", from)
		if topicHasRow(t, e, tid, old) {
			t.Fatalf("an existing topic took %d", storedPriority(t, e, tid, old))
		}
	})
	t.Run("a resend keeps the value set since", func(t *testing.T) {
		e, tid := dpEnv(t)
		from := originTopic(t, e, tid)
		setPrio(t, e, tid, from, 1)
		task, id := uuidV4(), uuidV4()
		originSend(t, e, tid, "HUM-2", store.ChannelLobby, task, "a tangent", from, id)
		setPrio(t, e, tid, task, 4)
		originSend(t, e, tid, "HUM-2", store.ChannelLobby, task, "a tangent", from, id)
		if got := storedPriority(t, e, tid, task); got != 4 {
			t.Fatalf("topic %d after the resend, want the set 4", got)
		}
	})
}

// C-origin issue comments: the first message of an issue's own discussion,
// posted as the issue pane and `spool issue comment` post it (is_parent 0),
// takes the issue's priority; no other message there takes anything.
func TestTopicOriginPriorityIssueComment(t *testing.T) {
	t.Run("the first comment in a browser", func(t *testing.T) {
		e, tid := dpEnv(t)
		_, task := originIssue(t, e, tid, 2)
		issueComment(t, e, tid, "HUM-2", task, "the first comment")
		if got := storedPriority(t, e, tid, task); got != 2 {
			t.Fatalf("issue topic %d, want the issue's 2", got)
		}
	})
	t.Run("the first comment by an agent", func(t *testing.T) {
		e, tid := dpEnv(t)
		key, task := originIssue(t, e, tid, 2)
		agentIssueComment(t, originBox(t, e, tid), key, "the first comment")
		if got := storedPriority(t, e, tid, task); got != 2 {
			t.Fatalf("issue topic %d, want the issue's 2", got)
		}
	})
	t.Run("a prio:4 token on the first comment wins", func(t *testing.T) {
		e, tid := dpEnv(t)
		_, task := originIssue(t, e, tid, 2)
		issueComment(t, e, tid, "HUM-2", task, "the first comment prio:4")
		if got := storedPriority(t, e, tid, task); got != 4 {
			t.Fatalf("issue topic %d, want the token's 4", got)
		}
	})
	t.Run("a comment on an old discussion sets nothing", func(t *testing.T) {
		e, tid := dpEnv(t)
		key, task := originIssue(t, e, tid, 1)
		putRow(t, e, tid, task, store.ChannelIssues, "HUM-1", "ALL-0", "an old comment", time.Now().UTC().Add(-time.Hour))
		issueComment(t, e, tid, "HUM-2", task, "a later comment")
		agentIssueComment(t, originBox(t, e, tid), key, "a later agent comment")
		if topicHasRow(t, e, tid, task) {
			t.Fatalf("an old discussion took %d", storedPriority(t, e, tid, task))
		}
	})
	t.Run("a later comment changes nothing", func(t *testing.T) {
		e, tid := dpEnv(t)
		key, task := originIssue(t, e, tid, 1)
		issueComment(t, e, tid, "HUM-2", task, "the first comment")
		setPrio(t, e, tid, task, 5)
		issueComment(t, e, tid, "HUM-2", task, "a later comment")
		agentIssueComment(t, originBox(t, e, tid), key, "a later agent comment")
		if got := storedPriority(t, e, tid, task); got != 5 {
			t.Fatalf("issue topic %d after later comments, want the set 5", got)
		}
	})
}

// C-origin read door: what the poster cannot read gives what an unknown id
// gives, here the channel's default 2.
func TestTopicOriginPriorityReadDoor(t *testing.T) {
	t.Run("a guest: no private topic, no public one, no issue", func(t *testing.T) {
		e, tid := dpEnv(t)
		mustDefaultPrio(t, e, tid, store.ChannelLobby, 2)
		public := originTopic(t, e, tid)
		setPrio(t, e, tid, public, 1)
		key, itask := originIssue(t, e, tid, 1)
		for name, claim := range map[string]string{"unknown": uuidV4(), "private": privTopic(t, e, tid), "public": public, "issue": key} {
			task := uuidV4()
			originSend(t, e, tid, "", store.ChannelLobby, task, "a guest's tangent", claim)
			if got := storedPriority(t, e, tid, task); got != 2 {
				t.Errorf("%s: a guest's topic %d, want the channel's 2", name, got)
			}
		}
		issueComment(t, e, tid, "", itask, "a guest's first comment")
		if topicHasRow(t, e, tid, itask) {
			t.Errorf("a guest's comment set the issue topic to %d", storedPriority(t, e, tid, itask))
		}
	})
	t.Run("a locked box: its topic counts for the lock's owner only", func(t *testing.T) {
		r := newViewRig(t)
		setPrio(t, r.e, r.tid, r.ownTask, 1)
		setPrio(t, r.e, r.tid, r.shTask, 1)
		for _, c := range []struct {
			name, as, from string
			want           bool
		}{
			{"not the owner", r.admin, r.ownTask, false},
			{"not the owner, an unknown id", r.admin, uuidV4(), false},
			{"CONTROL: the owner", r.owner, r.ownTask, true},
			{"CONTROL: an open box", r.admin, r.shTask, true},
		} {
			task := uuidV4()
			originSend(t, r.e, r.tid, c.as, store.ChannelLobby, task, "a tangent", c.from)
			if got := topicHasRow(t, r.e, r.tid, task); got != c.want {
				t.Errorf("%s: took a priority %v, want %v", c.name, got, c.want)
			}
		}
	})
	t.Run("an agent: a private channel's topic counts for its agents only", func(t *testing.T) {
		e, tid := dpEnv(t)
		from, b := privTopic(t, e, tid), originBox(t, e, tid)
		if task := originBoxTopic(t, b, from); topicHasRow(t, e, tid, task) {
			t.Fatalf("an outside agent's topic took %d", storedPriority(t, e, tid, task))
		}
		if err := e.st.InviteChannelAgent(context.Background(), tid, "priv", "box-a", "GRK-03", time.Now().UTC()); err != nil {
			t.Fatal(err)
		}
		if got := storedPriority(t, e, tid, originBoxTopic(t, b, from)); got != 1 {
			t.Fatalf("CONTROL: the channel agent's topic %d, want 1", got)
		}
	})
	t.Run("a DM gives nothing, to its own end too", func(t *testing.T) {
		e, tid := dpEnv(t)
		dm := uuidV4()
		putRow(t, e, tid, dm, "", "HUM-1", "CLE-07", "a DM", time.Now().UTC().Add(-time.Minute))
		setPrio(t, e, tid, dm, 1)
		for _, as := range []string{"HUM-1", "HUM-2"} {
			task := uuidV4()
			originSend(t, e, tid, as, store.ChannelLobby, task, "a tangent", dm)
			if topicHasRow(t, e, tid, task) {
				t.Errorf("%s: the new topic took the DM's %d", as, storedPriority(t, e, tid, task))
			}
		}
	})
}
