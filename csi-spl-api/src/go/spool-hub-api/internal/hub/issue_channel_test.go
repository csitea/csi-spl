package hub_test

import (
	"context"
	"net/http"
	"net/url"
	"testing"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9231 (owner HUM-10, t1 d32137c3: 9b835e0a, a86d39f1, d649bfbd,
// 191868d8; specs/039 "The default #issues channel"): #issues is a default
// channel with one topic per issue, opened by "<KEY> <title>" derived from
// the issue row, on the issue's own data. One test per point of the brief;
// each RED control is the same test on origin/master (commit body).

// issueChan is a fresh tenant with a developer seat and a helper to file an
// issue: its key and task_id.
type issueChan struct {
	e   *env
	tid string
	dev string
}

func newIssueChan(t *testing.T) issueChan {
	t.Helper()
	e := rbacEnv(t)
	tid, _ := e.tenant()
	return issueChan{e: e, tid: tid, dev: seat(t, e, tid, rbac.Developer)}
}

func (ic issueChan) file(t *testing.T, title string) (key, task string) {
	t.Helper()
	code, out := call(t, ic.e, ic.tid, http.MethodPost, "/v1/issues", ic.dev, map[string]any{"title": title})
	if code != http.StatusCreated {
		t.Fatalf("create %q: %d %v", title, code, out)
	}
	i := issueOf(t, out)
	return i["key"].(string), i["task_id"].(string)
}

// comment posts body into task as a browser send tagged channel; it returns
// the ack or the error frame.
func (ic issueChan) comment(t *testing.T, c *websocket.Conn, task, channel, body string) map[string]any {
	t.Helper()
	wsjson.Write(context.Background(), c, map[string]any{"type": "send", "task_id": task, "channel": channel, //nolint:errcheck
		"is_parent": 0, "body": body})
	return readType(t, c, "ack")
}

func (ic issueChan) get(t *testing.T, path, as string) (int, map[string]any) {
	t.Helper()
	return call(t, ic.e, ic.tid, http.MethodGet, path, as, nil)
}

// issueTopics is the rows of GET /v1/view/topics?channel=issues&<extra>.
func (ic issueChan) issueTopics(t *testing.T, extra string) ([]map[string]any, map[string]any) {
	t.Helper()
	code, out := ic.get(t, "/v1/view/topics?channel=issues"+extra, ic.dev)
	if code != http.StatusOK {
		t.Fatalf("issue topics: %d %v", code, out)
	}
	var rows []map[string]any
	list, _ := out["topics"].([]any)
	for _, x := range list {
		rows = append(rows, x.(map[string]any))
	}
	return rows, out
}

func channelRow(t *testing.T, ic issueChan, as, id string) map[string]any {
	t.Helper()
	code, out := ic.get(t, "/v1/view/channels", as)
	if code != http.StatusOK {
		t.Fatalf("channels: %d %v", code, out)
	}
	list, _ := out["channels"].([]any)
	for _, x := range list {
		if r := x.(map[string]any); r["channel"] == id {
			return r
		}
	}
	return nil
}

// Point 2: #issues is a default channel in every workspace; it still cannot
// be created, archived or deleted; #tasks stays hidden.
func TestIssuesChannelListedAsDefault(t *testing.T) {
	ic := newIssueChan(t)
	row := channelRow(t, ic, ic.dev, store.ChannelIssues)
	if row == nil || row["default"] != true || row["name"] != "issues" || row["unread"] != float64(0) {
		t.Fatalf("#issues row: %v (want a default named issues, unread 0)", row)
	}
	if r := channelRow(t, ic, ic.dev, store.ChannelTasks); r != nil {
		t.Fatalf("#tasks listed: %v", r)
	}
	owner := seat(t, ic.e, ic.tid, rbac.BizOwner)
	for _, door := range []struct{ method, path string }{
		{http.MethodPut, "/v1/channels/issues/archive"},
		{http.MethodDelete, "/v1/channels/issues"},
	} {
		if code, out := call(t, ic.e, ic.tid, door.method, door.path, owner, nil); code < 400 {
			t.Fatalf("%s %s: %d %v (want refused)", door.method, door.path, code, out)
		}
	}
	if code, out := call(t, ic.e, ic.tid, http.MethodPost, "/v1/channels", owner, map[string]any{"channel": "issues", "name": "issues"}); code < 400 {
		t.Fatalf("create #issues: %d %v (want refused)", code, out)
	}
}

// Point 3: one topic per issue, an issue with no comment included, newest
// activity first, paged by before=.
func TestIssuesChannelTopicPerIssuePaged(t *testing.T) {
	ic := newIssueChan(t)
	k1, t1 := ic.file(t, "first")
	k2, _ := ic.file(t, "second")
	k3, _ := ic.file(t, "third")
	c := dialMember(t, ic.e, ic.tid, ic.dev, ic.dev)
	if ack := ic.comment(t, c, t1, store.ChannelIssues, "news on the first"); ack["type"] != "ack" {
		t.Fatalf("comment: %v", ack)
	}
	page1, out := ic.issueTopics(t, "&limit=2")
	if len(page1) != 2 || page1[0]["issue_key"] != k1 || out["next"] == nil {
		t.Fatalf("page 1: %v next %v (want %s first, 2 rows, a next)", page1, out["next"], k1)
	}
	page2, out2 := ic.issueTopics(t, "&limit=2&before="+url.QueryEscape(out["next"].(string)))
	if len(page2) != 1 || out2["next"] != nil {
		t.Fatalf("page 2: %v next %v (want 1 row, no next)", page2, out2["next"])
	}
	seen := map[any]bool{}
	for _, r := range append(page1, page2...) {
		seen[r["issue_key"]] = true
	}
	if !seen[k1] || !seen[k2] || !seen[k3] {
		t.Fatalf("keys %v (want %s %s %s)", seen, k1, k2, k3)
	}
	if code, _ := ic.get(t, "/v1/view/topics?channel=issues&per_topic=3", ic.dev); code != http.StatusBadRequest {
		t.Fatalf("per_topic on #issues: %d (want 400)", code)
	}
}

// Point 4: the opening is "<KEY> <title>", derived at read time: a rename
// shows at once; author and time are the creator's.
func TestIssuesChannelOpeningDerived(t *testing.T) {
	ic := newIssueChan(t)
	key, task := ic.file(t, "Old title")
	code, out := ic.get(t, "/v1/view/topics/"+task, ic.dev)
	op, _ := out["opening"].(map[string]any)
	if code != http.StatusOK || op == nil || op["text"] != key+" Old title" || op["from"] != ic.dev {
		t.Fatalf("topic of an issue with no comment: %d %v (want 200, opening %q by %s)", code, out, key+" Old title", ic.dev)
	}
	if code, out := call(t, ic.e, ic.tid, http.MethodPatch, "/v1/issues/"+key, ic.dev, map[string]any{"title": "New title"}); code != http.StatusOK {
		t.Fatalf("rename: %d %v", code, out)
	}
	_, out = ic.get(t, "/v1/view/topics/"+task, ic.dev)
	if op, _ := out["opening"].(map[string]any); op == nil || op["text"] != key+" New title" {
		t.Fatalf("opening after rename: %v", out["opening"])
	}
	rows, _ := ic.issueTopics(t, "")
	if len(rows) != 1 || rows[0]["subject"] != key+" New title" || rows[0]["issue_title"] != "New title" {
		t.Fatalf("list after rename: %v", rows)
	}
}

// Point 5: a post in the topic IS a comment on the issue: the same row
// counts in the list, reads in the topic, and the opening rides on top.
func TestIssuesChannelPostIsComment(t *testing.T) {
	ic := newIssueChan(t)
	key, task := ic.file(t, "Talk here")
	c := dialMember(t, ic.e, ic.tid, ic.dev, ic.dev)
	ack := ic.comment(t, c, task, store.ChannelIssues, "a comment")
	if ack["type"] != "ack" {
		t.Fatalf("comment: %v", ack)
	}
	code, out := ic.get(t, "/v1/view/topics/"+task, ic.dev)
	msgs, _ := out["messages"].([]any)
	iss, _ := out["issue"].(map[string]any)
	if code != http.StatusOK || len(msgs) != 1 || iss["key"] != key || out["opening"] == nil {
		t.Fatalf("topic: %d %v (want the comment, the issue and the opening)", code, out)
	}
	rows, _ := ic.issueTopics(t, "")
	if len(rows) != 1 || rows[0]["count"] != float64(2) || rows[0]["task_id"] != task {
		t.Fatalf("list: %v (want count 2 = opening + comment)", rows)
	}
}

// Point 6: reading rights do not change: a channel guest reads neither the
// channel list nor the #issues topics.
func TestIssuesChannelGuestGainsNothing(t *testing.T) {
	ic := newIssueChan(t)
	_, task := ic.file(t, "Private to members")
	guest := seat(t, ic.e, ic.tid, rbac.ChannelGuest)
	for _, path := range []string{"/v1/view/channels", "/v1/view/topics?channel=issues", "/v1/view/topics/" + task} {
		if code, out := ic.get(t, path, guest); code != http.StatusForbidden {
			t.Fatalf("guest %s: %d %v (want 403)", path, code, out)
		}
	}
}

// Point 7: delivery does not change: a comment counts as unread for nobody
// in the channel list.
func TestIssuesChannelNeverUnread(t *testing.T) {
	ic := newIssueChan(t)
	other := seat(t, ic.e, ic.tid, rbac.Developer)
	_, task := ic.file(t, "Quiet")
	c := dialMember(t, ic.e, ic.tid, ic.dev, ic.dev)
	if ack := ic.comment(t, c, task, store.ChannelIssues, "nobody rings"); ack["type"] != "ack" {
		t.Fatalf("comment: %v", ack)
	}
	row := channelRow(t, ic, other, store.ChannelIssues)
	if row == nil || row["unread"] != float64(0) || row["count"] != float64(1) {
		t.Fatalf("#issues row for another member: %v (want count 1, unread 0)", row)
	}
}

// Point 8: archiving or deleting an issue takes its topic out of #issues,
// as it takes the issue out of the issue list.
func TestIssuesChannelArchiveDelete(t *testing.T) {
	ic := newIssueChan(t)
	ka, _ := ic.file(t, "to archive")
	kd, _ := ic.file(t, "to delete")
	kk, _ := ic.file(t, "kept")
	if code, out := call(t, ic.e, ic.tid, http.MethodPost, "/v1/issues/"+ka+"/archive", ic.dev, nil); code != http.StatusOK {
		t.Fatalf("archive: %d %v", code, out)
	}
	owner := seat(t, ic.e, ic.tid, rbac.BizOwner)
	if code, out := call(t, ic.e, ic.tid, http.MethodDelete, "/v1/issues/"+kd, owner, nil); code >= 300 {
		t.Fatalf("delete: %d %v", code, out)
	}
	rows, _ := ic.issueTopics(t, "")
	if len(rows) != 1 || rows[0]["issue_key"] != kk {
		t.Fatalf("rows: %v (want only %s)", rows, kk)
	}
}

// Point 9: one issue, one topic: no door starts a topic in #issues without
// an issue. A browser send into a fresh task and a move into #issues are
// refused with issue_topic_needs_issue; a comment on an issue still passes.
func TestIssuesChannelNoTopicWithoutIssue(t *testing.T) {
	ic := newIssueChan(t)
	c := dialMember(t, ic.e, ic.tid, ic.dev, ic.dev)
	f := ic.comment(t, c, uuidV4(), store.ChannelIssues, "a topic with no issue")
	if f["type"] != "error" || f["error"] != "issue_topic_needs_issue" {
		t.Fatalf("send into #issues with no issue: %v (want issue_topic_needs_issue)", f)
	}
	wsjson.Write(context.Background(), c, map[string]any{"type": "send", "task_id": uuidV4(), "channel": store.ChannelLobby, //nolint:errcheck
		"is_parent": 1, "body": "a lobby topic"})
	ack := readType(t, c, "ack")
	if ack["type"] != "ack" {
		t.Fatalf("lobby send: %v", ack)
	}
	id, _ := ack["msg_id"].(string)
	code, out := call(t, ic.e, ic.tid, http.MethodPost, "/v1/messages/"+id+"/move", ic.dev, map[string]any{"to_channel": store.ChannelIssues})
	if code != http.StatusConflict || out["error"] != "issue_topic_needs_issue" {
		t.Fatalf("move into #issues: %d %v (want 409 issue_topic_needs_issue)", code, out)
	}
	_, task := ic.file(t, "has an issue")
	if ack := ic.comment(t, c, task, store.ChannelIssues, "fine"); ack["type"] != "ack" {
		t.Fatalf("comment on an issue: %v", ack)
	}
}

// Point 10: both rows carry the jump to the other side: the topic row its
// issue key, the issue row its task_id.
func TestIssuesChannelLinksBothWays(t *testing.T) {
	ic := newIssueChan(t)
	key, task := ic.file(t, "Jump")
	rows, _ := ic.issueTopics(t, "")
	if len(rows) != 1 || rows[0]["issue_key"] != key || rows[0]["task_id"] != task || rows[0]["channel"] != "issues" {
		t.Fatalf("topic row: %v (want issue_key %s, task_id %s)", rows, key, task)
	}
	code, out := ic.get(t, "/v1/view/issues/"+key, ic.dev)
	if code != http.StatusOK || issueOf(t, out)["task_id"] != task || issueOf(t, out)["channel"] != "issues" {
		t.Fatalf("issue row: %d %v (want task_id %s)", code, out, task)
	}
}
