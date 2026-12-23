package hub_test

import (
	"context"
	"net/http"
	"net/url"
	"reflect"
	"strconv"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 212 row M1 (SPL-9334): GET/POST/DELETE /v1/messages/{msg_id}/tags and
// the message_tags frame. tagEnv and tagCard are topic_tags_test.go's.
//
//	go test ./internal/hub -run MessageTags -v

func msgTagsPath(msg string) string { return "/v1/messages/" + msg + "/tags" }

func addMsgTag(t *testing.T, e *env, tid, msg, as, tag string) (int, map[string]any) {
	t.Helper()
	return call(t, e, tid, http.MethodPost, msgTagsPath(msg), as, map[string]any{"tag": tag})
}

func removeMsgTag(t *testing.T, e *env, tid, msg, as, slug string) (int, map[string]any) {
	t.Helper()
	return call(t, e, tid, http.MethodDelete, msgTagsPath(msg)+"/"+url.PathEscape(slug), as, nil)
}

// msgTagSlugs is the slugs of an answer's or a frame's tags.
func msgTagSlugs(v any) []string {
	out := []string{}
	for _, x := range asSlice(v) {
		m, _ := x.(map[string]any)
		s, _ := m["slug"].(string)
		out = append(out, s)
	}
	return out
}

// The writes and the read: a normalised slug, an idempotent add and remove,
// the sorted tags with their source, the cap, and each refusal's code.
func TestMessageTagsWrites(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	T := uuidV4()
	msg := tagCard(t, e, tid, T, "lobby", "HUM-1", "")
	for _, c := range []struct{ tag, added string }{{"#Billing", "billing"}, {"q4 plan", "q4-plan"}, {"billing", "billing"}} {
		code, out := addMsgTag(t, e, tid, msg, "HUM-2", c.tag)
		if code != http.StatusOK || out["added"] != c.added || out["msg_id"] != msg || out["task_id"] != T || out["set_by"] != "HUM-2" {
			t.Fatalf("POST %q: %d %v", c.tag, code, out)
		}
	}
	code, out := call(t, e, tid, http.MethodGet, msgTagsPath(msg), "HUM-3", nil)
	want := []any{map[string]any{"slug": "billing", "source": "manual"}, map[string]any{"slug": "q4-plan", "source": "manual"}}
	if code != http.StatusOK || !reflect.DeepEqual(out["tags"], want) {
		t.Fatalf("GET: %d %v", code, out)
	}
	if code, out = removeMsgTag(t, e, tid, msg, "HUM-1", "Q4 Plan"); code != http.StatusOK || out["removed"] != "q4-plan" ||
		!reflect.DeepEqual(msgTagSlugs(out["tags"]), []string{"billing"}) {
		t.Fatalf("DELETE: %d %v", code, out)
	}
	if code, out = removeMsgTag(t, e, tid, msg, "HUM-1", "q4-plan"); code != http.StatusOK || !reflect.DeepEqual(msgTagSlugs(out["tags"]), []string{"billing"}) {
		t.Fatalf("DELETE again: %d %v", code, out)
	}
	checkMessageTagsRefusals(t, e, tid, msg)
}

// checkMessageTagsRefusals: each refusal's status and token.
func checkMessageTagsRefusals(t *testing.T, e *env, tid, msg string) {
	t.Helper()
	ms := e.st.(store.MessageTagStore)
	at := time.Now().UTC()
	if _, err := ms.AddMessageTag(context.Background(), store.MessageTagWrite{Tenant: tid, MsgID: msg, Raw: "SPL-12",
		Source: store.TagSourceAutoIssue, By: "hub", At: at}); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 8; i++ { // billing, spl-12 and these: 10
		if code, out := addMsgTag(t, e, tid, msg, "HUM-1", "t"+strconv.Itoa(i)); code != http.StatusOK {
			t.Fatalf("tag %d: %d %v", i, code, out)
		}
	}
	other, _ := e.tenant()
	for _, c := range []struct {
		name, tenant, method, path string
		body                       any
		code                       int
		token                      string
	}{
		{"11th tag", tid, http.MethodPost, msgTagsPath(msg), map[string]any{"tag": "eleven"}, 400, "too_many_tags"},
		{"bad tag", tid, http.MethodPost, msgTagsPath(msg), map[string]any{"tag": "a/b"}, 400, "bad_tag"},
		{"no tag", tid, http.MethodPost, msgTagsPath(msg), map[string]any{}, 400, "bad_json"},
		{"automatic tag", tid, http.MethodDelete, msgTagsPath(msg) + "/spl-12", nil, 409, "auto_tag"},
		{"no such message", tid, http.MethodPost, msgTagsPath(uuidV4()), map[string]any{"tag": "x"}, 404, "not_found"},
		{"not a uuid", tid, http.MethodGet, msgTagsPath("nope"), nil, 404, "not_found"},
		{"another workspace", other, http.MethodGet, msgTagsPath(msg), nil, 404, "not_found"},
		{"another workspace write", other, http.MethodPost, msgTagsPath(msg), map[string]any{"tag": "x"}, 404, "not_found"},
	} {
		if code, out := call(t, e, c.tenant, c.method, c.path, "HUM-1", c.body); code != c.code || out["error"] != c.token {
			t.Errorf("%s: %d %v, want %d %s", c.name, code, out, c.code, c.token)
		}
	}
}

// A member who cannot read the message's topic (a private channel they are
// not in) neither reads nor changes its tags: 404, as for a missing id, for
// a developer and an admin alike; a member of the channel reads them.
// RED CONTROL: messageTagDoor answering true without its two doors -> HUM-2
// gets 200 on GET and the "leak" tag is stored.
func TestMessageTagsCannotSee(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	priv := uuidV4()
	privateChannel(t, e, tid, "priv", "HUM-1", "HUM-3")
	msg := tagCard(t, e, tid, priv, "priv", "HUM-1", "")
	if code, out := addMsgTag(t, e, tid, msg, "HUM-1", "kept"); code != http.StatusOK {
		t.Fatalf("member POST: %d %v", code, out)
	}
	if code, out := call(t, e, tid, http.MethodGet, msgTagsPath(msg), "HUM-3", nil); code != http.StatusOK ||
		!reflect.DeepEqual(msgTagSlugs(out["tags"]), []string{"kept"}) {
		t.Fatalf("member GET: %d %v", code, out)
	}
	for _, as := range []string{"HUM-2", "HUM-9"} {
		if code, out := call(t, e, tid, http.MethodGet, msgTagsPath(msg), as, nil); code != http.StatusNotFound || out["error"] != "not_found" {
			t.Errorf("GET as %s: %d %v, want 404 not_found", as, code, out)
		}
		if code, out := addMsgTag(t, e, tid, msg, as, "leak"); code != http.StatusNotFound {
			t.Errorf("POST as %s: %d %v, want 404", as, code, out)
		}
		if code, out := removeMsgTag(t, e, tid, msg, as, "kept"); code != http.StatusNotFound {
			t.Errorf("DELETE as %s: %d %v, want 404", as, code, out)
		}
	}
	got, err := e.st.(store.MessageTagStore).MessageTags(context.Background(), tid, []string{msg})
	if err != nil || len(got[msg]) != 1 || got[msg][0].Slug != "kept" {
		t.Fatalf("a refused write changed the tags: %v %v", got, err)
	}
}

// A card whose msg_id is its task_id takes the same slug as a topic tag and
// as a message tag, in either order, through the two routes; each read sees
// its own.
func TestMessageTagsBesideTopicTag(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	for _, topicFirst := range []bool{true, false} {
		T := uuidV4()
		card := tagCard(t, e, tid, T, "lobby", "HUM-1", "")
		steps := []func() (int, map[string]any){
			func() (int, map[string]any) { return addTag(t, e, tid, T, "HUM-1", "SPL-7") },
			func() (int, map[string]any) { return addMsgTag(t, e, tid, card, "HUM-1", "SPL-7") },
		}
		if !topicFirst {
			steps[0], steps[1] = steps[1], steps[0]
		}
		for i, step := range steps {
			if code, out := step(); code != http.StatusOK {
				t.Fatalf("topic first %v, step %d: %d %v", topicFirst, i, code, out)
			}
		}
		if got := storedTags(t, e, tid, T); !reflect.DeepEqual(got, []string{"spl-7"}) {
			t.Errorf("topic first %v: topic tags %v", topicFirst, got)
		}
		if _, out := call(t, e, tid, http.MethodGet, msgTagsPath(card), "HUM-1", nil); !reflect.DeepEqual(msgTagSlugs(out["tags"]), []string{"spl-7"}) {
			t.Errorf("topic first %v: message tags %v", topicFirst, out)
		}
	}
}

// The live frame: a member watching the private topic gets message_tags with
// the message's tags; a member outside the channel, following everything,
// gets nothing.
// RED CONTROL: fanoutTopic sending to every socket of the workspace (no
// wuiConn.wants) -> the outsider receives the frame.
func TestMessageTagsFrame(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	ctx := context.Background()
	T := uuidV4()
	privateChannel(t, e, tid, "priv", "HUM-1", "HUM-3")
	msg := tagCard(t, e, tid, T, "priv", "HUM-1", "")
	member := dialMember(t, e, tid, "HUM-3", "HUM-3")
	wsjson.Write(ctx, member, map[string]string{"type": "subscribe", "task_id": T}) //nolint:errcheck
	readType(t, member, "subscribed")
	outsider := dialMember(t, e, tid, "HUM-2", "HUM-2")
	wsjson.Write(ctx, outsider, map[string]any{"type": "subscribe", "all": true}) //nolint:errcheck
	readType(t, outsider, "subscribed")
	if code, out := addMsgTag(t, e, tid, msg, "HUM-1", "Billing"); code != http.StatusOK {
		t.Fatalf("add: %d %v", code, out)
	}
	f := readType(t, member, "message_tags")
	if f["tenant_id"] != tid || f["task_id"] != T || f["msg_id"] != msg || f["channel"] != "priv" ||
		!reflect.DeepEqual(msgTagSlugs(f["tags"]), []string{"billing"}) {
		t.Fatalf("frame: %v", f)
	}
	if code, out := removeMsgTag(t, e, tid, msg, "HUM-1", "billing"); code != http.StatusOK {
		t.Fatalf("remove: %d %v", code, out)
	}
	if f := readType(t, member, "message_tags"); len(asSlice(f["tags"])) != 0 {
		t.Fatalf("remove frame: %v", f)
	}
	expectNoFrame(t, outsider, "message_tags")
	member.Close(websocket.StatusNormalClosure, "")   //nolint:errcheck
	outsider.Close(websocket.StatusNormalClosure, "") //nolint:errcheck
}

// The topic's door, past the message's: a card of a topic that touches a
// box locked to another member reads as absent to an admin of the channel
// (spec 025 row B5, canReadTopic), while the lock's owner reads and tags it.
// RED CONTROL: messageTagDoor without its canReadTopic -> the admin gets 200
// (messageDoor alone lets every channel member in).
func TestMessageTagsTopicDoor(t *testing.T) {
	r := newViewRig(t)
	if code, out := addMsgTag(t, r.e, r.tid, r.ownMsg, r.owner, "locked"); code != http.StatusOK {
		t.Fatalf("lock owner POST: %d %v", code, out)
	}
	if code, out := call(t, r.e, r.tid, http.MethodGet, msgTagsPath(r.ownMsg), r.admin, nil); code != http.StatusNotFound {
		t.Errorf("admin GET of the locked box's card: %d %v, want 404", code, out)
	}
	if code, out := addMsgTag(t, r.e, r.tid, r.ownMsg, r.admin, "leak"); code != http.StatusNotFound {
		t.Errorf("admin POST: %d %v, want 404", code, out)
	}
	if code, out := call(t, r.e, r.tid, http.MethodGet, msgTagsPath(r.shMsg), r.admin, nil); code != http.StatusOK {
		t.Errorf("admin GET of the open box's card: %d %v, want 200", code, out)
	}
}
