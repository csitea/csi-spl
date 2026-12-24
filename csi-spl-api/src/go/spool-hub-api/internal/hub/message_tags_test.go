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

	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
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

// The caller rules and the message's own door (spec 212 scope 8): with no
// member session a GET reads as absent (404, agents have no read in M1) and
// a write is 403; a DM inside a channel topic is absent to a member who
// reads the topic but is not one of the DM's ends; an unpaid workspace
// refuses a write with 402. Nothing a refusal answers is stored.
// RED CONTROL: labelReader without its hum == "" check -> the session-less
// GET reads 200; messageTagDoor without messageDoor -> HUM-2 reads the DM's
// tags 200 and stores "leak"; topicCaller without its billing check -> the
// unpaid POST is 200.
func TestMessageTagsCallerDoors(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	T := uuidV4()
	card := tagCard(t, e, tid, T, "lobby", "HUM-1", "")
	dm := dmInTopic(t, e, tid, T, "HUM-1")
	for _, msg := range []string{card, dm} {
		if code, out := addMsgTag(t, e, tid, msg, "HUM-1", "kept"); code != http.StatusOK {
			t.Fatalf("author POST %s: %d %v", msg, code, out)
		}
	}
	for _, c := range []struct {
		name, method, msg, as string
		body                  any
		code                  int
		token                 string
	}{
		{"GET, no member session", http.MethodGet, card, "", nil, http.StatusNotFound, "not_found"},
		{"POST, no member session", http.MethodPost, card, "", map[string]any{"tag": "leak"}, http.StatusForbidden, "forbidden"},
		{"DELETE, no member session", http.MethodDelete, card, "", nil, http.StatusForbidden, "forbidden"},
		{"GET, a DM in the topic, not its end", http.MethodGet, dm, "HUM-2", nil, http.StatusNotFound, "not_found"},
		{"POST, a DM in the topic, not its end", http.MethodPost, dm, "HUM-2", map[string]any{"tag": "leak"}, http.StatusNotFound, "not_found"},
		{"DELETE, a DM in the topic, not its end", http.MethodDelete, dm, "HUM-2", nil, http.StatusNotFound, "not_found"},
	} {
		path := msgTagsPath(c.msg)
		if c.method == http.MethodDelete {
			path += "/kept"
		}
		if code, out := call(t, e, tid, c.method, path, c.as, c.body); code != c.code || out["error"] != c.token {
			t.Errorf("%s: %d %v, want %d %s", c.name, code, out, c.code, c.token)
		}
	}
	// CONTROL: the topic is open to HUM-2, and the DM to its end.
	for _, c := range []struct{ msg, as string }{{card, "HUM-2"}, {dm, "HUM-1"}} {
		if code, out := call(t, e, tid, http.MethodGet, msgTagsPath(c.msg), c.as, nil); code != http.StatusOK ||
			!reflect.DeepEqual(msgTagSlugs(out["tags"]), []string{"kept"}) {
			t.Fatalf("CONTROL GET %s as %s: %d %v", c.msg, c.as, code, out)
		}
	}
	if err := e.st.SetBillingStatus(context.Background(), tid, billing.StatusUnpaid); err != nil {
		t.Fatal(err)
	}
	if code, out := addMsgTag(t, e, tid, card, "HUM-1", "leak"); code != billing.HTTPUnpaid || out["error"] != billing.TokenUnpaid {
		t.Errorf("unpaid POST: %d %v", code, out)
	}
	if code, out := removeMsgTag(t, e, tid, card, "HUM-1", "kept"); code != billing.HTTPUnpaid || out["error"] != billing.TokenUnpaid {
		t.Errorf("unpaid DELETE: %d %v", code, out)
	}
	got, err := e.st.(store.MessageTagStore).MessageTags(context.Background(), tid, []string{card, dm})
	if err != nil {
		t.Fatal(err)
	}
	for _, msg := range []string{card, dm} {
		if len(got[msg]) != 1 || got[msg][0].Slug != "kept" {
			t.Errorf("a refused write changed %s's tags: %v", msg, got[msg])
		}
	}
}

// dmInTopic stores a reply of topic task that is a DM from -> CLE-07 (no
// channel): its topic reads to every member, the message to its ends only.
func dmInTopic(t *testing.T, e *env, tid, task, from string) string {
	t.Helper()
	id, at := uuidV4(), time.Now().UTC().Add(time.Second)
	m := store.Message{TenantID: tid, MsgID: id, TaskID: task, IsParent: 0, TS: at, FromBox: hub.WUIBox,
		FromID: from, ToBox: "box-b", ToID: "CLE-07", Kind: "note", Body: "a DM " + id,
		Files: []byte(`[]`), Msg: []byte(`{"v":1,"body":"a DM ` + id + `"}`), Env: []byte(`{"id":"` + id + `"}`), ReceivedAt: at, ExpiresAt: at.Add(30 * 24 * time.Hour)}
	if _, err := e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	return id
}

// A hidden message (specs/077 T016, the demo workspace) is gone from the
// tag routes for a demo visitor, as from every read; the moderator who hid
// it still reads its tags. A demo visitor's write is refused first
// (topicCaller: demo_read_only).
// RED CONTROL: messageTagDoor without messageDoor -> the visitor's GET of
// the hidden message reads 200.
func TestMessageTagsHidden(t *testing.T) {
	m := newModRig(t)
	if code, out := addMsgTag(t, m.e, m.demo, m.head, m.dev, "kept"); code != http.StatusOK {
		t.Fatalf("developer POST: %d %v", code, out)
	}
	if code, out := call(t, m.e, m.demo, http.MethodGet, msgTagsPath(m.head), m.v[3], nil); code != http.StatusOK {
		t.Fatalf("CONTROL: the visitor reads the shown message's tags: %d %v", code, out)
	}
	if code, _ := call(t, m.e, m.demo, http.MethodPut, "/v1/messages/"+m.head+"/hidden", m.admin, nil); code != http.StatusOK {
		t.Fatalf("hide head: %d", code)
	}
	if code, out := call(t, m.e, m.demo, http.MethodGet, msgTagsPath(m.head), m.v[3], nil); code != http.StatusNotFound || out["error"] != "not_found" {
		t.Errorf("visitor GET of the hidden message: %d %v, want 404 not_found", code, out)
	}
	if code, out := call(t, m.e, m.demo, http.MethodGet, msgTagsPath(m.head), m.admin, nil); code != http.StatusOK ||
		!reflect.DeepEqual(msgTagSlugs(out["tags"]), []string{"kept"}) {
		t.Errorf("moderator GET of the hidden message: %d %v, want 200 [kept]", code, out)
	}
	if code, out := addMsgTag(t, m.e, m.demo, m.head, m.v[3], "leak"); code != http.StatusForbidden || out["error"] != "demo_read_only" {
		t.Errorf("visitor POST: %d %v, want 403 demo_read_only", code, out)
	}
}

// TestMessageTagsAutoIssue (spec 212 M2, SPL-8921): a message sent through
// the hub, by a person (its DM and the DM's channel copy, spec 067) and by an
// agent, carries the live issue it names as an auto_issue tag on GET
// /v1/messages/{msg_id}/tags; an edit reconciles it; a member who cannot read
// the private channel gets 404, no tag.
// RED CONTROL: Postgres.InsertMirrored without syncIssueTagsTx: the person's
// DM and its copy read [].
func TestMessageTagsAutoIssue(t *testing.T) {
	r := newDMRefRig(t)
	task, now := uuidV4(), time.Now().UTC()
	is, err := r.e.st.(store.Issues).CreateIssue(context.Background(), store.Issue{TenantID: r.tid, Title: "i",
		TaskID: task, Discussions: []string{task}, CreatedBy: "HUM-1"}, now)
	if err != nil || is.Number != 1 {
		t.Fatalf("issue %d: %v", is.Number, err)
	}
	read := func(what, id, as string, code int, want ...any) {
		t.Helper()
		got, out := call(t, r.e, r.tid, http.MethodGet, msgTagsPath(id), as, nil)
		if want == nil {
			want = []any{}
		}
		if got != code || (code == http.StatusOK && !reflect.DeepEqual(out["tags"], want)) {
			t.Errorf("%s as %s: %d %v, want %d %v", what, as, got, out, code, want)
		}
	}
	auto := map[string]any{"slug": "spl-1", "source": "auto_issue"}
	dm := r.dm(r.w1, uuidV4(), uuidV4(), r.topic, "see SPL-1, not SPL-99")
	cp, ok := r.copies()[dm]
	if !ok {
		t.Fatal("the DM has no channel copy")
	}
	read("dm", dm, "HUM-1", http.StatusOK, auto)
	read("copy", cp.MsgID, "HUM-1", http.StatusOK, auto)
	read("copy", cp.MsgID, "HUM-2", http.StatusNotFound)
	read("agent", r.agentDM(uuidV4(), "", "done with SPL-1"), "HUM-1", http.StatusOK, auto)
	if code, out := patchEdit(t, r.e, r.tid, dm, "HUM-1", map[string]string{"body": "none now"}); code != http.StatusOK {
		t.Fatalf("edit: %d %v", code, out)
	}
	read("dm edited", dm, "HUM-1", http.StatusOK)
	read("copy edited", cp.MsgID, "HUM-1", http.StatusOK)
}
