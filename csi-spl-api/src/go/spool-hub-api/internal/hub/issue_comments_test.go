package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 212 row M4 part (a) (SPL-9441): GET /v1/issues/{ref}/comments, the
// issue's own comments merged with the messages that name it.
//
//	go test ./internal/hub -run IssueComments -v

// feedRig is a workspace with one issue, filed by HUM-1.
type feedRig struct {
	e              *env
	tid, key, task string
	at             time.Time
}

func newFeedRig(t *testing.T) *feedRig {
	t.Helper()
	f := &feedRig{e: tagEnv(t), at: time.Now().UTC().Truncate(time.Microsecond).Add(-time.Hour)}
	f.tid, _ = f.e.tenant()
	f.key, f.task = f.issue(t, "the billing page")
	return f
}

func (f *feedRig) issue(t *testing.T, title string) (key, task string) {
	t.Helper()
	code, out := call(t, f.e, f.tid, http.MethodPost, "/v1/issues", "HUM-1", map[string]any{"title": title})
	if code != http.StatusCreated {
		t.Fatalf("file an issue: %d %v", code, out)
	}
	i := issueOf(t, out)
	return i["key"].(string), i["task_id"].(string)
}

// put stores body in topic task, channel ch ("" = a DM to CLE-07), min
// minutes into the rig's hour.
func (f *feedRig) put(t *testing.T, task, ch, from, body string, min int) string {
	t.Helper()
	id, at := uuidV4(), f.at.Add(time.Duration(min)*time.Minute)
	b, _ := json.Marshal(body)
	m := store.Message{TenantID: f.tid, MsgID: id, TaskID: task, Channel: ch, IsParent: 0, TS: at, FromBox: hub.WUIBox,
		FromID: from, ToBox: "box-b", ToID: "CLE-07", Kind: "note", Body: body, Files: []byte(`[]`),
		Msg: []byte(`{"v":1,"body":` + string(b) + `}`), Env: []byte(`{"id":"` + id + `"}`), ReceivedAt: at, ExpiresAt: at.Add(30 * 24 * time.Hour)}
	if _, err := f.e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	return id
}

// feed is the comments of the rig's issue as member as: the rows and the body.
func (f *feedRig) feed(t *testing.T, as, query string) ([]map[string]any, map[string]any) {
	t.Helper()
	code, out := call(t, f.e, f.tid, http.MethodGet, "/v1/issues/"+f.key+"/comments"+query, as, nil)
	if code != http.StatusOK {
		t.Fatalf("GET comments%s as %s: %d %v", query, as, code, out)
	}
	rows := []map[string]any{}
	for _, m := range asSlice(out["messages"]) {
		rows = append(rows, m.(map[string]any))
	}
	return rows, out
}

func feedIDs(rows []map[string]any) []string {
	out := []string{}
	for _, m := range rows {
		id, _ := m["env"].(map[string]any)["id"].(string)
		out = append(out, id)
	}
	return out
}

func wantFeed(t *testing.T, what string, rows []map[string]any, want ...string) {
	t.Helper()
	if got := feedIDs(rows); !reflect.DeepEqual(got, append([]string{}, want...)) {
		t.Errorf("%s: %v, want %v", what, got, want)
	}
}

// TestIssueCommentsMerge: own comments and mirrored messages in one list,
// oldest first; a comment that names its own issue is there once, as a
// comment; a mirrored one names its topic, title and channel; a message that
// names another issue is not there; an edit and a delete of the source show.
// RED CONTROL: issueFeedSQL.page with UNION ALL -> the comment that names its
// own issue comes twice (Postgres).
func TestIssueCommentsMerge(t *testing.T) {
	f := newFeedRig(t)
	otherKey, otherTask := f.issue(t, "the other one")
	T := uuidV4()
	f.put(t, T, "lobby", "HUM-2", "Release plan\nmore", 1)
	mirror := f.put(t, T, "lobby", "HUM-2", "waits for "+f.key, 3)
	own1 := f.put(t, f.task, "issues", "HUM-1", "started", 2)
	own2 := f.put(t, f.task, "issues", "HUM-1", f.key+" is done", 4)
	cross := f.put(t, otherTask, "issues", "HUM-3", "same cause as "+f.key, 5)
	f.put(t, T, "lobby", "HUM-2", "only "+otherKey+" and "+f.key+"9", 6)

	rows, out := f.feed(t, "HUM-3", "")
	wantFeed(t, "feed", rows, own1, mirror, own2, cross)
	if out["key"] != f.key || out["task_id"] != f.task || out["next"] != nil {
		t.Errorf("body: %v", out)
	}
	for k, want := range []map[string]any{
		{},
		{"mirrored": true, "source_task_id": T, "source_topic_title": "Release plan", "source_channel": "lobby"},
		{},
		{"mirrored": true, "source_task_id": otherTask, "source_topic_title": otherKey + " the other one", "source_channel": "issues"},
	} {
		got := map[string]any{}
		for _, key := range []string{"mirrored", "source_task_id", "source_topic_title", "source_channel"} {
			if v, ok := rows[k][key]; ok {
				got[key] = v
			}
		}
		if !reflect.DeepEqual(got, want) {
			t.Errorf("row %d source: %v, want %v", k, got, want)
		}
	}

	ed := store.Edit{Body: "no key now", Msg: []byte(`{"v":1}`), Env: []byte(`{"id":"` + mirror + `"}`), EditedBy: "HUM-2", EditedAt: f.at.Add(time.Hour)}
	if _, err := f.e.st.ApplyEdit(context.Background(), f.tid, mirror, ed); err != nil {
		t.Fatal(err)
	}
	if err := f.e.st.DeleteMessage(context.Background(), f.tid, cross); err != nil {
		t.Fatal(err)
	}
	rows, _ = f.feed(t, "HUM-3", "")
	wantFeed(t, "after the edit and the delete", rows, own1, own2)
}

// TestIssueCommentsDoors is caller x what names the issue: a private
// channel's message is there for its members only, a DM for its end only,
// whatever the caller's role (HUM-8 biz owner, HUM-9 admin), and the title of
// a topic never quotes a message the reader may not see. Another workspace,
// a missing and a deleted issue are 404.
// RED CONTROL: issueFeedSQL.door / issueFeedDoorLocked without the reader's
// rule -> HUM-2, HUM-8 and HUM-9 read the private channel's message and the DM.
func TestIssueCommentsDoors(t *testing.T) {
	f := newFeedRig(t)
	privateChannel(t, f.e, f.tid, "priv", "HUM-1", "HUM-3")
	T := uuidV4()
	own := f.put(t, f.task, "issues", "HUM-1", "started", 1)
	priv := f.put(t, uuidV4(), "priv", "HUM-1", "secret about "+f.key, 2)
	dm := f.put(t, T, "", "HUM-1", "a DM about "+f.key, 3)
	open := f.put(t, T, "lobby", "HUM-2", "open words on "+f.key, 4)
	for as, want := range map[string][]string{
		"HUM-1": {own, priv, dm, open},
		"HUM-3": {own, priv, open},
		"HUM-2": {own, open},
		"HUM-8": {own, open},
		"HUM-9": {own, open},
	} {
		rows, out := f.feed(t, as, "")
		wantFeed(t, as, rows, want...)
		if as == "HUM-1" {
			continue
		}
		if title := rows[len(rows)-1]["source_topic_title"]; title != "open words on "+f.key {
			t.Errorf("%s: title %q quotes a message it may not read", as, title)
		}
		if raw, _ := json.Marshal(out); as != "HUM-3" && strings.Contains(string(raw), priv) {
			t.Errorf("%s: the body names the private message: %s", as, raw)
		}
		// a page boundary beside the hidden rows counts and names none of them
		if rows, out := f.feed(t, as, "?limit=1"); len(rows) != 1 || out["next"] != rows[0]["cursor"] {
			t.Errorf("%s: first page %v next %v", as, feedIDs(rows), out["next"])
		}
	}
	other, _ := f.e.tenant()
	path := "/v1/issues/" + f.key + "/comments"
	for _, c := range []struct{ what, tenant, path string }{
		{"another workspace", other, path},
		{"no such issue", f.tid, "/v1/issues/SPL-999/comments"},
		{"not a ref", f.tid, "/v1/issues/x_y/comments"},
	} {
		if code, out := call(t, f.e, c.tenant, http.MethodGet, c.path, "HUM-1", nil); code != http.StatusNotFound || out["error"] != "not_found" {
			t.Errorf("%s: %d %v, want 404 not_found", c.what, code, out)
		}
	}
	if code, out := call(t, f.e, f.tid, http.MethodPost, "/v1/issues/"+f.key+"/archive", "HUM-1", nil); code != http.StatusOK {
		t.Fatalf("archive: %d %v", code, out)
	}
	rows, _ := f.feed(t, "HUM-2", "")
	wantFeed(t, "an archived issue", rows, own, open)
	if err := deleteIssue(f); err != nil {
		t.Fatal(err)
	}
	if code, out := call(t, f.e, f.tid, http.MethodGet, path, "HUM-1", nil); code != http.StatusNotFound {
		t.Errorf("a deleted issue: %d %v, want 404", code, out)
	}
}

// deleteIssue brings the rig's issue back from the archive and deletes it.
func deleteIssue(f *feedRig) error {
	n, _ := store.ParseIssueRef(f.key)
	is := f.e.st.(store.Issues)
	if _, _, err := is.UnarchiveIssue(context.Background(), f.tid, n, "HUM-1", time.Now(), false); err != nil {
		return err
	}
	_, err := is.DeleteIssue(context.Background(), f.tid, n, "HUM-1", time.Now())
	return err
}

// TestIssueCommentsPages pages as the topic read: oldest first by next=,
// newest first by order=desc and before=, no message lost or twice; a bad
// window is 400; an archived message is not mirrored, an issue with no
// comment answers an empty list.
func TestIssueCommentsPages(t *testing.T) {
	f := newFeedRig(t)
	rows, out := f.feed(t, "HUM-1", "")
	if len(rows) != 0 || out["messages"] == nil || out["next"] != nil {
		t.Fatalf("no comment yet: %v", out)
	}
	var all []string
	for k := 0; k < 5; k++ {
		task, ch := f.task, "issues"
		if k%2 == 1 {
			task, ch = uuidV4(), "lobby"
		}
		all = append(all, f.put(t, task, ch, "HUM-1", "line on "+f.key, k))
	}
	for _, c := range []struct{ first, next string }{{"?limit=2", "&after="}, {"?limit=2&order=desc", "&before="}} {
		var got []string
		for q, n := c.first, 0; q != "" && n < 5; n++ {
			rows, out := f.feed(t, "HUM-2", q)
			got, q = append(got, feedIDs(rows)...), ""
			if next, ok := out["next"].(string); ok {
				q = c.first + c.next + next
			}
		}
		want := append([]string{}, all...)
		if strings.Contains(c.first, "desc") {
			for i, j := 0, len(want)-1; i < j; i, j = i+1, j-1 {
				want[i], want[j] = want[j], want[i]
			}
		}
		if !reflect.DeepEqual(got, want) {
			t.Errorf("%s: %v, want %v", c.first, got, want)
		}
	}
	for q, token := range map[string]string{"?after=nope": "bad_cursor", "?order=up": "bad_json", "?before=x": "bad_json"} {
		if code, out := call(t, f.e, f.tid, http.MethodGet, "/v1/issues/"+f.key+"/comments"+q, "HUM-1", nil); code != http.StatusBadRequest || out["error"] != token {
			t.Errorf("%s: %d %v, want 400 %s", q, code, out, token)
		}
	}
	card := tagCard(t, f.e, f.tid, uuidV4(), "lobby", "HUM-1", "")
	if code, out := addMsgTag(t, f.e, f.tid, card, "HUM-1", f.key); code != http.StatusOK {
		t.Fatalf("tag by hand: %d %v", code, out)
	}
	rows, _ = f.feed(t, "HUM-1", "")
	wantFeed(t, "with a card tagged by hand", rows, append(all, card)...)
	if code, out := call(t, f.e, f.tid, http.MethodPut, "/v1/messages/"+card+"/archive", "HUM-1", nil); code != http.StatusOK {
		t.Fatalf("archive the card: %d %v", code, out)
	}
	rows, _ = f.feed(t, "HUM-1", "")
	wantFeed(t, "its card archived", rows, all...)
}

// TestIssueCommentsLock (spec 025 row B5): a message of a topic that touches
// a box locked to another member is not mirrored to an admin of its channel;
// the lock's owner reads it.
// RED CONTROL: issueCommentQuery without HideBoxes -> the admin reads it too.
func TestIssueCommentsLock(t *testing.T) {
	r := newViewRig(t)
	code, out := call(t, r.e, r.tid, http.MethodPost, "/v1/issues", r.owner, map[string]any{"title": "x"})
	if code != http.StatusCreated {
		t.Fatalf("issue: %d %v", code, out)
	}
	key := issueOf(t, out)["key"].(string)
	for _, m := range []string{r.ownMsg, r.shMsg} {
		if code, out := addMsgTag(t, r.e, r.tid, m, r.owner, key); code != http.StatusOK {
			t.Fatalf("tag %s: %d %v", m, code, out)
		}
	}
	for as, want := range map[string][]string{r.owner: {r.ownTask, r.shTask}, r.admin: {r.shTask}} {
		_, out := call(t, r.e, r.tid, http.MethodGet, "/v1/issues/"+key+"/comments", as, nil)
		var got []string
		for _, m := range asSlice(out["messages"]) {
			got = append(got, m.(map[string]any)["source_task_id"].(string))
		}
		if !reflect.DeepEqual(got, want) {
			t.Errorf("%s reads the topics %v, want %v", as, got, want)
		}
	}
}

// TestIssueCommentsHidden (specs/077 T016): a message a moderator hid is gone
// for a visitor and marked hidden for the moderator.
// RED CONTROL: issueCommentQuery without HideMsgs -> the visitor reads it.
func TestIssueCommentsHidden(t *testing.T) {
	m := newModRig(t)
	code, out := call(t, m.e, m.demo, http.MethodPost, "/v1/issues", m.admin, map[string]any{"title": "x"})
	if code != http.StatusCreated {
		t.Fatalf("issue: %d %v", code, out)
	}
	key := issueOf(t, out)["key"].(string)
	if code, out := addMsgTag(t, m.e, m.demo, m.head, m.admin, key); code != http.StatusOK {
		t.Fatalf("tag: %d %v", code, out)
	}
	read := func(as string) []any {
		_, out := call(t, m.e, m.demo, http.MethodGet, "/v1/issues/"+key+"/comments", as, nil)
		return asSlice(out["messages"])
	}
	if got := read(m.v[3]); len(got) != 1 {
		t.Fatalf("CONTROL: the visitor reads the shown message: %v", got)
	}
	if code, _ := call(t, m.e, m.demo, http.MethodPut, "/v1/messages/"+m.head+"/hidden", m.admin, nil); code != http.StatusOK {
		t.Fatalf("hide: %d", code)
	}
	if got := read(m.v[3]); len(got) != 0 {
		t.Errorf("the visitor reads the hidden message: %v", got)
	}
	if got := read(m.admin); len(got) != 1 || got[0].(map[string]any)["hidden"] != true {
		t.Errorf("the moderator's read: %v", got)
	}
}
