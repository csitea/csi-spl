package hub_test

import (
	"context"
	"encoding/base64"
	"net/http"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 212 row M3 (SPL-9440): GET /v1/view/messages?tag= and GET
// /v1/topics/{task_id}/messages[?tag=], and the tags on the topic reads.
// tagEnv and tagCard are topic_tags_test.go's, addMsgTag message_tags_test.go's.
//
//	go test ./internal/hub -run MessageTagReads -v

const viewMessages = "/v1/view/messages"

func topicMessages(task string) string { return "/v1/topics/" + task + "/messages" }

// msgIDsOf is the msg_ids of a read's messages, by their cursors.
func msgIDsOf(t *testing.T, out map[string]any) []string {
	t.Helper()
	ids := []string{}
	for _, x := range asSlice(out["messages"]) {
		m, _ := x.(map[string]any)
		cur, _ := m["cursor"].(string)
		raw, err := base64.RawURLEncoding.DecodeString(cur)
		_, id, ok := strings.Cut(string(raw), "|")
		if err != nil || !ok {
			t.Fatalf("a message without a cursor: %v", m)
		}
		ids = append(ids, id)
	}
	return ids
}

// taggedCard is tagCard with tags.
func taggedCard(t *testing.T, e *env, tid, task, ch, as string, tags ...string) string {
	t.Helper()
	id := tagCard(t, e, tid, task, ch, as, "")
	for _, tag := range tags {
		if _, err := e.st.(store.MessageTagStore).AddMessageTag(context.Background(), store.MessageTagWrite{Tenant: tid, MsgID: id, Raw: tag, By: as, At: time.Now()}); err != nil {
			t.Fatal(err)
		}
	}
	return id
}

// Several tags are OR-combined, across topics and in one, oldest first, and
// each message names its tags and, across topics, its place; the topic reads
// carry the tags too; paging walks every match once.
// RED CONTROL: the store combining the tags with AND -> the cards carrying
// one of the two are missing.
func TestMessageTagReadsFilter(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	A, B := uuidV4(), uuidV4()
	a1 := taggedCard(t, e, tid, A, "lobby", "HUM-1", "spl-12")
	b1 := taggedCard(t, e, tid, B, "alerts", "HUM-1", "spl-123")
	plain := taggedCard(t, e, tid, A, "lobby", "HUM-1")
	both := taggedCard(t, e, tid, A, "lobby", "HUM-1", "spl-12", "spl-123")
	for _, c := range []struct {
		path string
		want []string
	}{
		{viewMessages + "?tag=spl-12,spl-123", []string{a1, b1, both}},
		{viewMessages + "?tag=%23SPL-12&tag=spl-123", []string{a1, b1, both}},
		{viewMessages + "?tag=spl-123", []string{b1, both}},
		{viewMessages + "?tag=none", []string{}},
		{topicMessages(A) + "?tag=spl-12,spl-123", []string{a1, both}},
		{topicMessages(A) + "?tag=none", []string{}},
		{topicMessages(A), []string{a1, plain, both}},
	} {
		if code, out := call(t, e, tid, http.MethodGet, c.path, "HUM-2", nil); code != http.StatusOK || !reflect.DeepEqual(msgIDsOf(t, out), c.want) {
			t.Errorf("GET %s: %d %v, want %v", c.path, code, msgIDsOf(t, out), c.want)
		}
	}
	_, out := call(t, e, tid, http.MethodGet, viewMessages+"?tag=spl-123", "HUM-2", nil)
	m := asSlice(out["messages"])[0].(map[string]any)
	if !reflect.DeepEqual(m["tags"], []any{"spl-123"}) || m["channel"] != "alerts" || m["task_id"] != B || m["topic_title"] != "topic "+b1 {
		t.Errorf("a message's place: %v", m)
	}
	for _, path := range []string{"/v1/view/topics/" + A, topicMessages(A), topicMessages(A) + "?tag=spl-12"} {
		_, out := call(t, e, tid, http.MethodGet, path, "HUM-2", nil)
		ms := asSlice(out["messages"])
		first, last := ms[0].(map[string]any), ms[len(ms)-1].(map[string]any)
		if !reflect.DeepEqual(first["tags"], []any{"spl-12"}) || !reflect.DeepEqual(last["tags"], []any{"spl-12", "spl-123"}) || first["topic_title"] != nil {
			t.Errorf("GET %s: tags %v and %v, title %v", path, first["tags"], last["tags"], first["topic_title"])
		}
	}
	got, path := []string{}, viewMessages+"?tag=spl-12,spl-123&limit=1"
	for page := path; page != ""; {
		_, out := call(t, e, tid, http.MethodGet, page, "HUM-2", nil)
		got, page = append(got, msgIDsOf(t, out)...), ""
		if next, ok := out["next"].(string); ok && len(got) < 9 {
			page = path + "&after=" + next
		}
	}
	if !reflect.DeepEqual(got, []string{a1, b1, both}) {
		t.Errorf("one by one: %v", got)
	}
}

// Who reads what: a private channel's message, a DM's and another
// workspace's reach only who may read them, by both routes, and next never
// points at one left out. Each refusal's code.
// RED CONTROLS: tagUnreadable dropped -> the topic route answers ?tag=%ZZ 200
// with every message; the store's read door dropped -> HUM-2 and the admin HUM-9
// read the private channel's message.
func TestMessageTagReadsDoors(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	privateChannel(t, e, tid, "priv", "HUM-1", "HUM-3")
	T, P := uuidV4(), uuidV4()
	card := taggedCard(t, e, tid, T, "lobby", "HUM-1", "x")
	priv := taggedCard(t, e, tid, P, "priv", "HUM-1", "x")
	dm := dmInTopic(t, e, tid, T, "HUM-1")
	if code, out := addMsgTag(t, e, tid, dm, "HUM-1", "x"); code != http.StatusOK {
		t.Fatalf("tag the DM: %d %v", code, out)
	}
	other, _ := e.tenant()
	ok, none := http.StatusOK, http.StatusNotFound
	for _, c := range []struct {
		name, tenant, path, as string
		code                   int
		want                   []string
	}{
		{"the author", tid, viewMessages + "?tag=x", "HUM-1", ok, []string{card, priv, dm}},
		{"a channel member", tid, viewMessages + "?tag=x", "HUM-3", ok, []string{card, priv}},
		{"an outsider", tid, viewMessages + "?tag=x", "HUM-2", ok, []string{card}},
		{"an admin outside", tid, viewMessages + "?tag=x", "HUM-9", ok, []string{card}},
		{"another workspace", other, viewMessages + "?tag=x", "HUM-1", ok, []string{}},
		{"the DM's end in the topic", tid, topicMessages(T) + "?tag=x", "HUM-1", ok, []string{card, dm}},
		{"not the DM's end", tid, topicMessages(T) + "?tag=x", "HUM-2", ok, []string{card}},
		{"a member's private topic", tid, topicMessages(P) + "?tag=x", "HUM-3", ok, []string{priv}},
		{"an outsider's private topic", tid, topicMessages(P) + "?tag=x", "HUM-2", none, []string{}},
		{"the same, no such tag", tid, topicMessages(P) + "?tag=y", "HUM-2", none, []string{}},
		{"the same, no filter", tid, topicMessages(P), "HUM-2", none, []string{}},
		{"another workspace's topic", other, topicMessages(T) + "?tag=x", "HUM-1", none, []string{}},
		{"no such topic", tid, topicMessages(uuidV4()) + "?tag=x", "HUM-1", none, []string{}},
	} {
		code, out := call(t, e, c.tenant, http.MethodGet, c.path, c.as, nil)
		if code != c.code || !reflect.DeepEqual(msgIDsOf(t, out), c.want) || out["next"] != nil {
			t.Errorf("%s: %d %v next %v, want %d %v", c.name, code, msgIDsOf(t, out), out["next"], c.code, c.want)
		}
	}
	if _, out := call(t, e, tid, http.MethodGet, viewMessages+"?tag=x&limit=1", "HUM-2", nil); out["next"] != nil {
		t.Errorf("next names a message the reader may not see: %v", out["next"])
	}
	many, ten := "?tag=x,b,c,d,e,f,g,h,i,j,k", "?tag=x,b,c,d,e,f,g,h,i,j"
	// the cap counts distinct tags, so the 10th is read and a repeat is none
	for _, path := range []string{viewMessages, topicMessages(T)} {
		for _, q := range []string{ten, ten + ",x", ten + "&tag=%23B,X"} {
			if code, out := call(t, e, tid, http.MethodGet, path+q, "HUM-2", nil); code != ok || !reflect.DeepEqual(msgIDsOf(t, out), []string{card}) {
				t.Errorf("GET %s%s: %d %v, want 200 [%s]", path, q, code, out, card)
			}
		}
	}
	// a broken escape elsewhere is no tag: the topic reads as without it
	if code, out := call(t, e, tid, http.MethodGet, topicMessages(T)+"?x=%ZZ", "HUM-2", nil); code != ok || !reflect.DeepEqual(msgIDsOf(t, out), []string{card}) {
		t.Errorf("no tag, another key broken: %d %v", code, out)
	}
	for _, c := range []struct{ path, token string }{
		{viewMessages, "bad_tag"}, {viewMessages + "?tag=", "bad_tag"}, {viewMessages + "?tag=a/b", "bad_tag"},
		{viewMessages + many, "too_many_tags"}, {topicMessages(T) + many, "too_many_tags"}, {topicMessages(T) + "?tag=", "bad_tag"},
		{viewMessages + "?tag=x&after=nope", "bad_cursor"}, {viewMessages + "?tag=x&order=desc", "bad_json"},
		{viewMessages + "?tag=%ZZ", "bad_tag"}, {topicMessages(T) + "?tag=%ZZ", "bad_tag"},
		{viewMessages + "?tag=x&tag=%ZZ", "bad_tag"}, {topicMessages(T) + "?tag=x&tag=%ZZ", "bad_tag"},
		{viewMessages + "?tag=x;y", "bad_tag"}, {topicMessages(T) + "?tag=x;y", "bad_tag"},
		{viewMessages + "?%74ag=x%2", "bad_tag"}, {topicMessages(T) + "?%74ag=x%2", "bad_tag"},
	} {
		if code, out := call(t, e, tid, http.MethodGet, c.path, "HUM-1", nil); code != http.StatusBadRequest || out["error"] != c.token {
			t.Errorf("GET %s: %d %v, want 400 %s", c.path, code, out, c.token)
		}
	}
}

// The topic's door past the message's: a topic that touches a box locked to
// another member is absent from both routes for an admin of its channel, and
// open to the lock's owner.
// RED CONTROL: taggedQuery without q.HideBoxes -> the admin reads ownMsg.
func TestMessageTagReadsLockedBox(t *testing.T) {
	r := newViewRig(t)
	for _, c := range []struct{ msg, as string }{{r.ownMsg, r.owner}, {r.shMsg, r.owner}} {
		if code, out := addMsgTag(t, r.e, r.tid, c.msg, c.as, "x"); code != http.StatusOK {
			t.Fatalf("tag: %d %v", code, out)
		}
	}
	for as, n := range map[string]int{r.owner: 2, r.admin: 1} {
		if code, out := call(t, r.e, r.tid, http.MethodGet, viewMessages+"?tag=x", as, nil); code != http.StatusOK || len(asSlice(out["messages"])) != n {
			t.Errorf("as %s: %d %v, want %d message(s)", as, code, out, n)
		}
	}
	if code, out := call(t, r.e, r.tid, http.MethodGet, topicMessages(r.ownTask)+"?tag=x", r.admin, nil); code != http.StatusNotFound {
		t.Errorf("admin, the locked topic: %d %v, want 404", code, out)
	}
}

// A hidden message (specs/077) is absent for a demo visitor, by both routes,
// and a topic left with nothing but it reads 404 whatever the tag; the
// moderator reads it, marked hidden.
// RED CONTROL: taggedQuery without q.HideMsgs -> the visitor reads head.
func TestMessageTagReadsHidden(t *testing.T) {
	m := newModRig(t)
	if code, out := addMsgTag(t, m.e, m.demo, m.head, m.dev, "x"); code != http.StatusOK {
		t.Fatalf("tag: %d %v", code, out)
	}
	count := func(path, as string) (int, int, map[string]any) {
		code, out := call(t, m.e, m.demo, http.MethodGet, path, as, nil)
		return code, len(asSlice(out["messages"])), out
	}
	if code, n, out := count(viewMessages+"?tag=x", m.v[3]); code != http.StatusOK || n != 1 {
		t.Fatalf("CONTROL: the visitor before the hide: %d %v", code, out)
	}
	if code, _ := call(t, m.e, m.demo, http.MethodPut, "/v1/messages/"+m.head+"/hidden", m.admin, nil); code != http.StatusOK {
		t.Fatalf("hide head: %d", code)
	}
	if code, n, out := count(viewMessages+"?tag=x", m.v[3]); code != http.StatusOK || n != 0 {
		t.Errorf("visitor: %d %v, want none", code, out)
	}
	for _, tag := range []string{"x", "y"} {
		if code, _, out := count(topicMessages(m.t2)+"?tag="+tag, m.v[3]); code != http.StatusNotFound {
			t.Errorf("visitor, the hidden topic by %s: %d %v, want 404", tag, code, out)
		}
	}
	code, n, out := count(viewMessages+"?tag=x", m.admin)
	if code != http.StatusOK || n != 1 || asSlice(out["messages"])[0].(map[string]any)["hidden"] != true {
		t.Errorf("moderator: %d %v, want head marked hidden", code, out)
	}
}
