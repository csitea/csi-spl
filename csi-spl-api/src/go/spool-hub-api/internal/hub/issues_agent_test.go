package hub_test

import (
	"context"
	"encoding/json"
	"errors"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// specs/039 FR-008: an agent files and advances its work as issues over its
// own box socket, through the real front end (action.Issue == `spool issue`
// == the MCP tool), as itself - and only as an agent its box announced. A
// progress comment lands in the issue's discussion at reply level, so it
// is not a card in any feed. Browsers see every change live.
func TestAgentIssues(t *testing.T) {
	e := followEnv(t)
	tid, _ := e.tenant()
	ctx := context.Background()
	a := e.box(tid, "box-a", "CLE-07")
	e.pin(tid, a)
	sa, err := a.c.Dial(ctx, wire.RoleBox) // announces CLE-07
	if err != nil {
		t.Fatal(err)
	}
	defer closeWait(sa)
	watcher := dialMember(t, e, tid, "Tess", "HUM-1")

	do := func(in action.IssueArgs) (map[string]any, error) {
		in.Hub = a.c
		in.Issue = withDefaultDiscussion(tid, in.Op, in.Issue)
		raw, err := action.Issue(ctx, a.cfg, in)
		out := map[string]any{}
		if err == nil {
			if jerr := json.Unmarshal(raw, &out); jerr != nil {
				t.Fatalf("reply %s: %v", raw, jerr)
			}
		}
		return out, err
	}
	hubErr := func(err error) string {
		var he *hubclient.HubError
		if errors.As(err, &he) {
			return he.Token
		}
		return ""
	}

	// Not announced by this box: refused before anything is written.
	if _, err := do(action.IssueArgs{Op: "create", As: "GRK-99", Issue: json.RawMessage(`{"title":"x"}`)}); hubErr(err) != wire.TokenFromNotAnnounced {
		t.Fatalf("unannounced agent: %v", err)
	}
	if _, err := do(action.IssueArgs{Op: "label", As: "CLE-07", Issue: json.RawMessage(`{"name":"infra"}`)}); err != nil {
		t.Fatal(err)
	}
	readType(t, watcher, "issue_label")
	// SPL-18: the agent files its epic first, then the issue under it.
	if out, err := do(action.IssueArgs{Op: "create", As: "CLE-07", Issue: json.RawMessage(`{"title":"Relay","kind":"epic"}`)}); err != nil ||
		out["issue"].(map[string]any)["kind"] != "epic" {
		t.Fatalf("agent epic: %v %v", err, out)
	}
	readType(t, watcher, "issue")
	if _, err := do(action.IssueArgs{Op: "create", As: "CLE-07", Issue: json.RawMessage(`{"title":"no such epic","epic":"SPL-9"}`)}); hubErr(err) != "unknown_parent" {
		t.Fatalf("agent issue under an unknown epic: %v", err)
	}
	out, err := do(action.IssueArgs{Op: "create", As: "CLE-07", Issue: json.RawMessage(
		`{"epic":"SPL-1","title":"Rotate the relay key","description":"spec: ...","priority":2,"level":2,"assignee":"CLE-07","labels":["infra"],"deadline":"2026-10-02T09:00:00Z"}`)})
	if err != nil {
		t.Fatal(err)
	}
	iss := out["issue"].(map[string]any)
	if iss["key"] != "SPL-2" || iss["epic"] != "SPL-1" || iss["created_by"] != "CLE-07" || iss["assignee"] != "CLE-07" {
		t.Fatalf("agent create %v", iss)
	}
	if f := readType(t, watcher, "issue"); f["op"] != "create" {
		t.Fatalf("browser frame %v", f)
	}
	if _, err := do(action.IssueArgs{Op: "create", As: "CLE-07", Issue: json.RawMessage(`{"title":"x","bogus":1}`)}); hubErr(err) != "bad_json" {
		t.Fatalf("unknown field: %v", err)
	}
	// SPL-1593: link / unlink one discussion; the last one stays.
	if _, err := do(action.IssueArgs{Op: "unlink", As: "CLE-07", Ref: "SPL-2", Body: store.IssueDiscussionDefault(tid)}); hubErr(err) != "last_discussion" {
		t.Fatalf("agent unlink of the last discussion: %v", err)
	}
	if _, err := do(action.IssueArgs{Op: "link", As: "CLE-07", Ref: "SPL-2", Body: "/t/" + uid.New()}); hubErr(err) != "unknown_discussion" {
		t.Fatalf("agent link of an unknown topic: %v", err)
	}
	if got, err := do(action.IssueArgs{Op: "get", As: "CLE-07", Ref: "SPL-2"}); err != nil ||
		len(discussionsOf(t, got["issue"].(map[string]any))) != 1 {
		t.Fatalf("agent get carries the discussion: %v %v", err, got)
	}
	if _, err := do(action.IssueArgs{Op: "update", As: "CLE-07", Ref: "SPL-2", Issue: json.RawMessage(`{"status":"in_progress"}`)}); err != nil {
		t.Fatal(err)
	}
	if f := readType(t, watcher, "issue"); f["op"] != "update" || f["issue"].(map[string]any)["updated_by"] != "CLE-07" {
		t.Fatalf("update frame %v", f)
	}
	out, err = do(action.IssueArgs{Op: "list", As: "CLE-07", Query: "assignee=me&status=in_progress&kind=issue"})
	if err != nil || len(out["issues"].([]any)) != 1 {
		t.Fatalf("list mine: %v %v", err, out)
	}
	if _, err := do(action.IssueArgs{Op: "get", As: "CLE-07", Ref: "SPL-9"}); hubErr(err) != "not_found" {
		t.Fatalf("get missing: %v", err)
	}

	// Progress goes onto the issue, at reply level, in the issue channel (SPL-68).
	out, err = do(action.IssueArgs{Op: "comment", As: "CLE-07", Ref: "SPL-2", Body: "key rotated on dev, prd next"})
	if err != nil || out["issue"] != "SPL-2" || out["task_id"] != iss["task_id"] {
		t.Fatalf("comment: %v %v", err, out)
	}
	msgs, _ := e.st.ViewTopic(ctx, tid, store.TopicMsgQuery{TaskID: iss["task_id"].(string), Now: time.Now()})
	if len(msgs) != 1 || msgs[0].IsParent != 0 {
		t.Fatalf("stored comment: %+v", msgs)
	}
	env, err := wire.ParseEnvelope(msgs[0].Env)
	if err != nil {
		t.Fatal(err)
	}
	if m, err := env.Inner(); err != nil || m.From != "CLE-07" || m.Body != "key rotated on dev, prd next" || env.Channel != store.ChannelIssues || env.FromBox != "box-a" {
		t.Fatalf("comment envelope: %+v %+v %v", env, m, err)
	}
	// Not a topic of the unfiltered list (the Topics tab)...
	if code, out := call(t, e, tid, "GET", "/v1/view/topics", "HUM-1", nil); code != 200 || len(out["topics"].([]any)) != 0 {
		t.Fatalf("topics lists the issue's discussion: %d %v", code, out)
	}
	// ...but the topic of SPL-2 in #issues (SPL-9231), the comment counted.
	if code, out := call(t, e, tid, "GET", "/v1/view/topics?channel=issues", "HUM-1", nil); code != 200 || !issueTopicListed(out, iss["task_id"].(string), 2) {
		t.Fatalf("topics?channel=issues: %d %v (want SPL-2's topic, count 2)", code, out)
	}
	// ...CONTROL: the store holds it as an issue-channel topic; only the filter hides it.
	if rows, _ := e.st.ViewTopics(ctx, tid, store.TopicQuery{Now: time.Now(), Channel: store.ChannelIssues}); len(rows) != 1 {
		t.Fatalf("control: %+v", rows)
	}
	if rows, _ := e.st.ViewTopics(ctx, tid, store.TopicQuery{Now: time.Now(), Channel: store.ChannelIssues, NoIssues: true}); len(rows) != 0 {
		t.Fatalf("store NoIssues: %+v", rows)
	}
	// The issue's own topic read still has it (the right pane).
	if code, out := call(t, e, tid, "GET", "/v1/view/topics/"+iss["task_id"].(string), "HUM-1", nil); code != 200 || len(out["messages"].([]any)) != 1 {
		t.Fatalf("issue topic read: %d %v", code, out)
	}
	if _, err := do(action.IssueArgs{Op: "comment", As: "CLE-07", Ref: "SPL-2", Body: "  "}); hubErr(err) != "bad_issue" {
		t.Fatalf("empty comment: %v", err)
	}
	// SPL-1131: delete. An agent holds no tenant role, so a non-creator agent is
	// refused and the issue stays; the creator deletes its own, and browsers hear it.
	if code, out := call(t, e, tid, "POST", "/v1/issues", "HUM-1", map[string]any{"title": "a member's", "epic": "SPL-1"}); code != 201 ||
		out["issue"].(map[string]any)["key"] != "SPL-3" {
		t.Fatalf("member create: %d %v", code, out)
	}
	readType(t, watcher, "issue")
	if _, err := do(action.IssueArgs{Op: "delete", As: "CLE-07", Ref: "SPL-3"}); hubErr(err) != "forbidden" {
		t.Fatalf("non-creator agent delete: %v", err)
	}
	if _, err := do(action.IssueArgs{Op: "get", As: "CLE-07", Ref: "SPL-3"}); err != nil {
		t.Fatalf("CONTROL the refused delete left the issue: %v", err)
	}
	if _, err := do(action.IssueArgs{Op: "delete", As: "CLE-07", Ref: "SPL-2"}); err != nil {
		t.Fatalf("creator agent delete: %v", err)
	}
	if f := readType(t, watcher, "issue"); f["op"] != "delete" || f["issue"].(map[string]any)["key"] != "SPL-2" {
		t.Fatalf("delete frame %v", f)
	}
	if _, err := do(action.IssueArgs{Op: "get", As: "CLE-07", Ref: "SPL-2"}); hubErr(err) != "not_found" {
		t.Fatalf("get after delete: %v", err)
	}
	if _, err := do(action.IssueArgs{Op: "delete", As: "CLE-07", Ref: "SPL-9"}); hubErr(err) != "not_found" {
		t.Fatalf("delete missing: %v", err)
	}
	// HUM-10: archive and unarchive, the browser route's store call and answer
	// {issue, descendants}. A live parent without cascade is refused; an agent
	// archives and restores a member's issue (it holds no tenant role); Query
	// cascade=yes / true takes the epic's subtree along.
	arch := func(op, ref, query string) (map[string]any, error) {
		return do(action.IssueArgs{Op: op, As: "CLE-07", Ref: ref, Query: query})
	}
	descs := func(v any) []any { d, _ := v.([]any); return d }
	if _, err := arch("archive", "SPL-1", ""); hubErr(err) != "issue_has_children" {
		t.Fatalf("non-cascade archive of a parent: %v", err)
	}
	if out, err := arch("archive", "SPL-3", ""); err != nil || out["issue"].(map[string]any)["key"] != "SPL-3" || len(descs(out["descendants"])) != 0 {
		t.Fatalf("agent archive of a member's issue: %v %v", err, out)
	}
	if f := readType(t, watcher, "issue"); f["op"] != "archive" || f["issue"].(map[string]any)["key"] != "SPL-3" {
		t.Fatalf("archive frame %v", f)
	}
	// SPL-2607: an archived issue answers, flagged archived.
	if out, err := do(action.IssueArgs{Op: "get", As: "CLE-07", Ref: "SPL-3"}); err != nil ||
		out["issue"].(map[string]any)["archived"] != true || out["issue"].(map[string]any)["auto_closed"] != false {
		t.Fatalf("archived issue get: %v %v", err, out)
	}
	if _, err := arch("unarchive", "SPL-3", ""); err != nil {
		t.Fatalf("agent unarchive: %v", err)
	}
	if f := readType(t, watcher, "issue"); f["op"] != "create" || f["issue"].(map[string]any)["key"] != "SPL-3" {
		t.Fatalf("unarchive frame %v", f)
	}
	if out, err := arch("archive", "SPL-1", "cascade=yes"); err != nil || len(descs(out["descendants"])) != 1 || descs(out["descendants"])[0] != "SPL-3" {
		t.Fatalf("cascade archive: %v %v", err, out)
	}
	if f := readType(t, watcher, "issue"); f["op"] != "archive" || len(descs(f["descendants"])) != 1 {
		t.Fatalf("cascade archive frame %v", f)
	}
	if out, err := do(action.IssueArgs{Op: "get", As: "CLE-07", Ref: "SPL-3"}); err != nil || out["issue"].(map[string]any)["archived"] != true {
		t.Fatalf("cascade left the child live: %v %v", err, out)
	}
	if out, err := arch("unarchive", "SPL-1", "cascade=true"); err != nil || len(descs(out["descendants"])) != 1 {
		t.Fatalf("cascade unarchive: %v %v", err, out)
	}
	readType(t, watcher, "issue")
	if out, err := do(action.IssueArgs{Op: "get", As: "CLE-07", Ref: "SPL-3"}); err != nil || out["issue"].(map[string]any)["archived"] != nil {
		t.Fatalf("CONTROL cascade unarchive restored the child: %v %v", err, out)
	}
	if _, err := arch("archive", "SPL-9", ""); hubErr(err) != "not_found" {
		t.Fatalf("archive missing: %v", err)
	}
	if _, err := do(action.IssueArgs{Op: "drop", As: "CLE-07"}); err == nil {
		t.Fatal("unknown op accepted")
	}
}

// issueTopicListed reports whether a topics body lists task with count n.
func issueTopicListed(out map[string]any, task string, n int) bool {
	list, _ := out["topics"].([]any)
	for _, x := range list {
		if r := x.(map[string]any); r["task_id"] == task {
			return r["count"] == float64(n)
		}
	}
	return false
}
