package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// SPL-8900 (spec 034, re-incarnate a discussion; owner HUM-10, t1
// 35d083a3): the open issues of the old topic move to its re-incarnation.
// RED CONTROLS (n=1 each): without moveDoor's link check "unrelated target"
// answers 200 and moves the issue; with humanTenant in place of issueWriter
// the demo visitor (no topics.manage) answers 200 and moves it. The guest and
// the other workspace's admin are refused by the read door already.

// reincFix is one workspace with an old topic, its re-incarnation (whose
// opening post links /t/<old>), an unrelated topic, one open and one done
// issue on the old topic.
type reincFix struct {
	tid, old, nu, plain, open, done string
}

func newReincFix(t *testing.T, e *env, tid, dev string) reincFix {
	t.Helper()
	f := reincFix{tid: tid, old: uid.New(), nu: uid.New(), plain: uid.New()}
	lobbyTopic(t, e, tid, f.old, "## Login breaks\n\nsteps ...")
	lobbyTopic(t, e, tid, f.nu, "## Login breaks 2026-12-21\n\nGist of /t/"+f.old+" ...")
	lobbyTopic(t, e, tid, f.plain, "## Something else\n\nrow")
	mk := func(title string) string {
		code, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, map[string]any{"title": title, "discussions": []string{f.old}})
		if code != http.StatusCreated {
			t.Fatalf("create %s: %d %v", title, code, out)
		}
		return issueOf(t, out)["key"].(string)
	}
	f.open, f.done = mk("open one"), mk("done one")
	if _, err := e.st.(store.TopicLoopStore).AddTopicLoop(context.Background(), tid, store.TopicLoop{TaskID: f.old, Prompt: "watch the build",
		Triggers: []string{store.LoopAfterAgentReply}, SetBy: dev, SetAt: time.Now().UTC()}); err != nil {
		t.Fatalf("loop: %v", err)
	}
	if code, out := call(t, e, tid, http.MethodPatch, "/v1/issues/"+f.done, dev, map[string]any{"status": "done"}); code != http.StatusOK {
		t.Fatalf("close: %d %v", code, out)
	}
	return f
}

// linksOf is the topics an issue links, read back by dev.
func reincLinks(t *testing.T, e *env, tid, dev, key string) string {
	t.Helper()
	code, out := call(t, e, tid, http.MethodGet, "/v1/view/issues/"+key, dev, nil)
	if code != http.StatusOK {
		t.Fatalf("read %s: %d %v", key, code, out)
	}
	ids := []string{}
	for _, d := range discussionsOf(t, issueOf(t, out)) {
		ids = append(ids, d["task_id"].(string))
	}
	return strings.Join(ids, ",")
}

func TestTopicIssueMoveRoute(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	other, _ := e.tenant()
	owner, dev := seat(t, e, tid, rbac.BizOwner), seat(t, e, tid, rbac.Developer)
	guest, otherAdmin := seat(t, e, tid, rbac.ChannelGuest), seat(t, e, other, rbac.Admin)
	f := newReincFix(t, e, tid, dev)
	move := func(as, from, to string) (int, map[string]any) {
		return call(t, e, tid, http.MethodPost, "/v1/topics/"+from+"/issues/move", as, map[string]any{"to": to})
	}
	// caller x action: who may not, and what a refusal leaves.
	for _, c := range []struct {
		name, as, from, to string
		code               int
		tok                string
	}{
		{"guest", guest, f.old, f.nu, http.StatusForbidden, ""},
		{"other workspace admin", otherAdmin, f.old, f.nu, http.StatusForbidden, ""},
		{"same topic", dev, f.old, f.old, http.StatusBadRequest, "same_topic"},
		{"unrelated target", dev, f.old, f.plain, http.StatusConflict, "not_reincarnation"},
		{"unknown old topic", dev, uid.New(), f.nu, http.StatusNotFound, "not_found"},
		{"unknown new topic", dev, f.old, uid.New(), http.StatusNotFound, "not_found"},
		{"not a topic id", dev, f.old, "SPL-1", http.StatusBadRequest, "bad_request"},
	} {
		code, out := move(c.as, c.from, c.to)
		if code != c.code || (c.tok != "" && out["error"] != c.tok) {
			t.Errorf("%s: %d %v, want %d %s", c.name, code, out, c.code, c.tok)
		}
		if got := reincLinks(t, e, tid, dev, f.open); got != f.old {
			t.Fatalf("%s moved the open issue: %s", c.name, got)
		}
	}
	// The owner (a /t/ link as `to`, as the seat may give it) moves the open issue only.
	code, out := move(owner, f.old, "https://x.example.com/t/"+f.nu)
	if code != http.StatusOK || out["to"] != f.nu {
		t.Fatalf("owner move: %d %v", code, out)
	}
	if moved, _ := json.Marshal(out["moved"]); string(moved) != `["`+f.open+`"]` {
		t.Fatalf("moved %s, want [%s]", moved, f.open)
	}
	if got := reincLinks(t, e, tid, dev, f.open); got != f.nu {
		t.Fatalf("open issue links %s, want %s", got, f.nu)
	}
	/* owner poll 75fe30e5 answer 3 B: the loops move with the topic */
	if out["loops_moved"] != float64(1) {
		t.Fatalf("loops_moved %v, want 1", out["loops_moved"])
	}
	ls := e.st.(store.TopicLoopStore)
	if on, err := ls.TopicLoops(context.Background(), tid, f.nu); err != nil || len(on) != 1 || on[0].Prompt != "watch the build" {
		t.Fatalf("new topic loops %+v %v", on, err)
	}
	if got := reincLinks(t, e, tid, dev, f.done); got != f.old {
		t.Fatalf("done issue links %s, want %s (a closed issue stays)", got, f.old)
	}
	// A member (developer) may too; nothing is left to move.
	if code, out := move(dev, f.old, f.nu); code != http.StatusOK || len(out["moved"].([]any)) != 0 {
		t.Fatalf("second move: %d %v", code, out)
	}
}

// The agent op move-open: a box of the workspace moves; a box of another
// workspace finds no such topic.
func TestTopicIssueMoveAgentOp(t *testing.T) {
	r := newFleetTokensRig(t)
	f := newReincFix(t, r.e, r.op, r.dev)
	moveAs := func(tid string) (map[string]any, error) {
		ctx := context.Background()
		b := r.e.box(tid, "box-"+newTenantID(""), "CLE-07")
		r.e.pin(tid, b)
		sa, err := b.c.Dial(ctx, wire.RoleBox)
		if err != nil {
			t.Fatal(err)
		}
		defer closeWait(sa)
		raw, err := action.Issue(ctx, b.cfg, action.IssueArgs{Op: "move-open", As: "CLE-07", Query: "from=" + f.old + "&to=" + f.nu, Hub: b.c})
		if err != nil {
			return nil, err
		}
		var out map[string]any
		if err := json.Unmarshal(raw, &out); err != nil {
			t.Fatalf("reply %s: %v", raw, err)
		}
		return out, nil
	}
	if _, err := moveAs(r.other); err == nil || !strings.Contains(err.Error(), "not_found") {
		t.Fatalf("other workspace's box: %v, want not_found", err)
	}
	if got := reincLinks(t, r.e, r.op, r.dev, f.open); got != f.old {
		t.Fatalf("other workspace moved it: %s", got)
	}
	out, err := moveAs(r.op)
	if err != nil {
		t.Fatal(err)
	}
	if moved, _ := json.Marshal(out["moved"]); string(moved) != `["`+f.open+`"]` {
		t.Fatalf("agent moved %s, want [%s]", moved, f.open)
	}
	if got := reincLinks(t, r.e, r.op, r.dev, f.open); got != f.nu {
		t.Fatalf("open issue links %s after the agent move", got)
	}
}

// A demo visitor reads and posts but manages no topics (rbac DemoUser has no
// topics.manage): 403, and the open issue stays on the old topic.
func TestTopicIssueMoveDemoVisitor(t *testing.T) {
	e, demo := demoEnv(t)
	dev, visitor := seat(t, e, demo, rbac.Developer), seat(t, e, demo, rbac.DemoUser)
	f := newReincFix(t, e, demo, dev)
	code, out := call(t, e, demo, http.MethodPost, "/v1/topics/"+f.old+"/issues/move", visitor, map[string]any{"to": f.nu})
	if code != http.StatusForbidden {
		t.Fatalf("demo visitor: %d %v, want 403", code, out)
	}
	if got := reincLinks(t, e, demo, dev, f.open); got != f.old {
		t.Fatalf("demo visitor moved it: %s", got)
	}
}
