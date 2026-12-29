package hub_test

import (
	"context"
	"crypto/ed25519"
	"net/http"
	"net/url"
	"reflect"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 196 v0.3 row T3 (SPL-6818): the topic tag endpoints, the tag filter
// of GET /v1/view/topics, the topic_tags frame. tagEnv is archiveEnv (HUM-8
// the tenant owner, HUM-9 an admin) plus HUM-5, a developer who is also an
// admin (a multi-role member, rdb 0201); everyone else is a developer.

// multiRole gives HUM-5 the roles developer AND admin, primary developer.
type multiRole struct{ roleOf }

func (m multiRole) Access(ctx context.Context, hum, tenant string) (rbac.Access, error) {
	a, err := m.roleOf.Access(ctx, hum, tenant)
	if hum == "HUM-5" && err == nil {
		a.Roles = append(a.Roles, rbac.Admin)
	}
	return a, err
}

func tagEnv(t *testing.T) *env {
	return archiveEnv(t, func(o *hub.Options) {
		o.Authorizer = multiRole{roleOf{"HUM-8": rbac.BizOwner, "HUM-9": rbac.Admin}}
	})
}

// tagCard stores a topic's opening line in channel ch ("" = a DM), sent by
// from (typed at that agent's terminal by typedBy when set).
func tagCard(t *testing.T, e *env, tid, task, ch, from, typedBy string) string {
	t.Helper()
	id, at := uuidV4(), time.Now().UTC()
	box := hub.WUIBox
	if typedBy != "" {
		box = "box-b"
	}
	m := store.Message{TenantID: tid, MsgID: id, TaskID: task, Channel: ch, IsParent: 1, TS: at, FromBox: box,
		FromID: from, TypedBy: typedBy, ToBox: "box-b", ToID: "CLE-07", Kind: "note", Body: "topic " + id,
		Files: []byte(`[]`), Msg: []byte(`{"v":1,"body":"topic ` + id + `"}`), Env: []byte(`{"id":"` + id + `"}`), ReceivedAt: at, ExpiresAt: at.Add(30 * 24 * time.Hour)}
	if _, err := e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	return id
}

func addTag(t *testing.T, e *env, tid, task, as, tag string) (int, map[string]any) {
	t.Helper()
	return call(t, e, tid, http.MethodPost, "/v1/topics/"+task+"/tags", as, map[string]any{"tag": tag})
}

func removeTag(t *testing.T, e *env, tid, task, as, slug string) (int, map[string]any) {
	t.Helper()
	return call(t, e, tid, http.MethodDelete, "/v1/topics/"+task+"/tags/"+url.PathEscape(slug), as, nil)
}

func storedTags(t *testing.T, e *env, tid, task string) []string {
	t.Helper()
	got, err := e.st.(store.TopicTagStore).TopicTagLinks(context.Background(), tid, []string{task})
	if err != nil {
		t.Fatal(err)
	}
	var out []string
	for _, l := range got[task] {
		out = append(out, l.Slug)
	}
	return out
}

func tagStrs(v any) []string {
	var out []string
	for _, x := range asSlice(v) {
		s, _ := x.(string)
		out = append(out, s)
	}
	return out
}

func asSlice(v any) []any { s, _ := v.([]any); return s }

// Every refusal of a tag write, in the spec's order (2.5): each code and
// token, and nothing stored. Who may tag: TestTopicTagsWho.
func TestTopicTagsRefusals(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	T, dm, priv, arch := uuidV4(), uuidV4(), uuidV4(), uuidV4()
	tagCard(t, e, tid, T, "lobby", "HUM-1", "")
	tagCard(t, e, tid, dm, "", "HUM-1", "")
	tagCard(t, e, tid, lobby, "lobby", "HUM-1", "")
	privateChannel(t, e, tid, "priv", "HUM-1", "HUM-3")
	tagCard(t, e, tid, priv, "priv", "HUM-1", "")
	card := tagCard(t, e, tid, arch, "lobby", "HUM-1", "")
	if code, out := call(t, e, tid, http.MethodPut, "/v1/messages/"+card+"/archive", "HUM-1", nil); code != http.StatusOK {
		t.Fatalf("archive: %d %v", code, out)
	}
	for _, c := range []struct {
		name, task, as, tag string
		code                int
		token               string
	}{
		{"no member session", T, "", "x", http.StatusForbidden, "forbidden"},
		{"unknown topic", uuidV4(), "HUM-1", "x", http.StatusNotFound, "not_found"},
		{"not a uuid", "not-a-uuid", "HUM-1", "x", http.StatusNotFound, "not_found"},
		{"private topic, non-member admin", priv, "HUM-9", "x", http.StatusNotFound, "not_found"},
		{"a DM", dm, "HUM-1", "x", http.StatusConflict, "not_a_topic"},
		{"the lobby", lobby, "HUM-8", "x", http.StatusConflict, "not_a_topic"},
		{"archived", arch, "HUM-1", "x", http.StatusConflict, "topic_archived"},
		{"bad tag", T, "HUM-1", "a,b", http.StatusBadRequest, "bad_tag"},
		{"empty tag", T, "HUM-1", " # ", http.StatusBadRequest, "bad_tag"},
	} {
		if code, out := addTag(t, e, tid, c.task, c.as, c.tag); code != c.code || out["error"] != c.token {
			t.Errorf("POST %s: %d %v, want %d %s", c.name, code, out, c.code, c.token)
		}
	}
	if code, out := call(t, e, tid, http.MethodPost, "/v1/topics/"+T+"/tags", "HUM-1", map[string]any{"slug": "x"}); code != http.StatusBadRequest || out["error"] != "bad_json" {
		t.Errorf("POST no tag: %d %v", code, out)
	}
	for _, task := range []string{T, dm, priv, arch} {
		if got := storedTags(t, e, tid, task); len(got) != 0 {
			t.Fatalf("a refused POST stored %v on %s", got, task)
		}
	}
	for i := 0; i < store.TopicTagsMax; i++ {
		if code, out := addTag(t, e, tid, T, "HUM-1", "t"+string(rune('a'+i))); code != http.StatusOK {
			t.Fatalf("tag %d: %d %v", i, code, out)
		}
	}
	if code, out := addTag(t, e, tid, T, "HUM-1", "eleventh"); code != http.StatusBadRequest || out["error"] != "too_many_tags" {
		t.Fatalf("11th tag: %d %v", code, out)
	}
	for _, c := range []struct {
		name, task, as string
		code           int
		token          string
	}{
		{"DELETE private", priv, "HUM-2", http.StatusNotFound, "not_found"},
		{"DELETE DM", dm, "HUM-1", http.StatusConflict, "not_a_topic"},
	} {
		if code, out := removeTag(t, e, tid, c.task, c.as, "ta"); code != c.code || out["error"] != c.token {
			t.Errorf("%s: %d %v, want %d %s", c.name, code, out, c.code, c.token)
		}
	}
	if err := e.st.SetBillingStatus(context.Background(), tid, billing.StatusUnpaid); err != nil {
		t.Fatal(err)
	}
	if code, out := removeTag(t, e, tid, T, "HUM-1", "ta"); code != billing.HTTPUnpaid || out["error"] != billing.TokenUnpaid {
		t.Errorf("unpaid DELETE: %d %v", code, out)
	}
	if code, out := addTag(t, e, tid, T, "HUM-1", "x"); code != billing.HTTPUnpaid || out["error"] != billing.TokenUnpaid {
		t.Errorf("unpaid POST: %d %v", code, out)
	}
	if got := storedTags(t, e, tid, T); len(got) != store.TopicTagsMax {
		t.Fatalf("refusals changed the tags: %v", got)
	}
}

// 401: a write with no workspace (no tenant host, no session) is refused
// before anything else.
func TestTopicTagsUnauthorized(t *testing.T) {
	e := tagEnv(t)
	req, _ := http.NewRequest(http.MethodPost, "http://"+strings.TrimPrefix(domain, ".")+"/v1/topics/"+uuidV4()+"/tags", strings.NewReader(`{"tag":"x"}`))
	req.Header.Set(memberHeader, "HUM-1")
	resp, err := e.client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("no workspace: %d", resp.StatusCode)
	}
}

// Who may tag (poll e659ae15 A, msg 508bf438, replacing form dece6b4a #1B):
// any member who can read the topic adds a tag, which is stored, and removes
// it, which is gone: the author, the typed_by author, the tenant owner, an
// admin, a multi-role admin and a non-author developer alike, in an open
// channel and, for its members, in a private one.
// RED CONTROL: the old author-or-admin gate restored in topicTagDoor -> the
// non-author developer rows get 403 not_allowed, not 200.
func TestTopicTagsWho(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	T, typed, priv := uuidV4(), uuidV4(), uuidV4()
	tagCard(t, e, tid, T, "lobby", "HUM-1", "")
	tagCard(t, e, tid, typed, "lobby", "CLE-07", "HUM-3")
	privateChannel(t, e, tid, "priv", "HUM-1", "HUM-3")
	tagCard(t, e, tid, priv, "priv", "HUM-1", "")
	for _, c := range []struct{ name, task, as string }{
		{"author (from)", T, "HUM-1"},
		{"terminal typed_by author", typed, "HUM-3"},
		{"biz_owner", T, "HUM-8"},
		{"admin", T, "HUM-9"},
		{"multi-role admin", T, "HUM-5"},
		{"non-author developer", T, "HUM-2"},
		{"non-author developer on the typed topic", typed, "HUM-1"},
		{"non-author member of the private channel", priv, "HUM-3"},
	} {
		tag := strings.ReplaceAll(c.name, " ", "-")
		tag = strings.NewReplacer("(", "", ")", "").Replace(tag)
		code, out := addTag(t, e, tid, c.task, c.as, tag)
		if code != http.StatusOK || out["added"] != tag || out["task_id"] != c.task || out["set_by"] != c.as || out["set_at"] == "" {
			t.Errorf("POST %s as %s: %d %v, want 200", c.name, c.as, code, out)
			continue
		}
		if got := storedTags(t, e, tid, c.task); !reflect.DeepEqual(got, []string{tag}) {
			t.Errorf("POST %s: stored %v, want [%s]", c.name, got, tag)
		}
		code, out = removeTag(t, e, tid, c.task, c.as, tag)
		if code != http.StatusOK || out["removed"] != tag || len(asSlice(out["tags"])) != 0 {
			t.Errorf("DELETE %s as %s: %d %v", c.name, c.as, code, out)
		}
		if got := storedTags(t, e, tid, c.task); len(got) != 0 {
			t.Errorf("DELETE %s: still stored %v", c.name, got)
		}
	}
}

// A member who cannot see the topic (a private channel they are not in)
// neither adds nor removes its tags: 404 not_found, the read path's answer,
// for a developer and an admin alike, and the tags stay as they were.
// RED CONTROL: priorityDoor ignoring canReadTopic's may -> HUM-2 gets 200
// and the tag is stored.
func TestTopicTagsCannotSee(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	priv := uuidV4()
	privateChannel(t, e, tid, "priv", "HUM-1", "HUM-3")
	tagCard(t, e, tid, priv, "priv", "HUM-1", "")
	if code, out := addTag(t, e, tid, priv, "HUM-1", "kept"); code != http.StatusOK {
		t.Fatalf("member POST: %d %v", code, out)
	}
	if code, out := call(t, e, tid, http.MethodGet, "/v1/view/topics/"+priv, "HUM-2", nil); code != http.StatusNotFound {
		t.Fatalf("the read path answers HUM-2 %d %v, want the 404 the writes give", code, out)
	}
	for _, as := range []string{"HUM-2", "HUM-9"} {
		if code, out := addTag(t, e, tid, priv, as, "leak"); code != http.StatusNotFound || out["error"] != "not_found" {
			t.Errorf("POST as %s: %d %v, want 404 not_found", as, code, out)
		}
		if code, out := removeTag(t, e, tid, priv, as, "kept"); code != http.StatusNotFound || out["error"] != "not_found" {
			t.Errorf("DELETE as %s: %d %v, want 404 not_found", as, code, out)
		}
	}
	if got := storedTags(t, e, tid, priv); !reflect.DeepEqual(got, []string{"kept"}) {
		t.Fatalf("a refused write changed the tags: %v", got)
	}
}

// The writes' answers: a normalised slug, idempotent add and remove, the
// topic's sorted tags.
func TestTopicTagsWrites(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	T := uuidV4()
	tagCard(t, e, tid, T, "lobby", "HUM-1", "")
	for _, c := range []struct{ tag, added string }{{"#Billing", "billing"}, {"q4 plan", "q4-plan"}, {"billing", "billing"}} {
		code, out := addTag(t, e, tid, T, "HUM-1", c.tag)
		if code != http.StatusOK || out["added"] != c.added {
			t.Fatalf("POST %q: %d %v", c.tag, code, out)
		}
	}
	if got := storedTags(t, e, tid, T); !reflect.DeepEqual(got, []string{"billing", "q4-plan"}) {
		t.Fatalf("stored %v", got)
	}
	code, out := removeTag(t, e, tid, T, "HUM-1", "Q4 Plan")
	if code != http.StatusOK || out["removed"] != "q4-plan" || !reflect.DeepEqual(tagStrs(out["tags"]), []string{"billing"}) {
		t.Fatalf("DELETE: %d %v", code, out)
	}
	if code, out := removeTag(t, e, tid, T, "HUM-1", "q4-plan"); code != http.StatusOK || !reflect.DeepEqual(tagStrs(out["tags"]), []string{"billing"}) {
		t.Fatalf("DELETE again: %d %v", code, out)
	}
}

// tagTopics is GET /v1/view/topics with query as HUM-x: the listed task ids
// and each one's tags.
func tagTopics(t *testing.T, e *env, tid, as, query string) (int, map[string][]string, map[string]any) {
	t.Helper()
	code, out := call(t, e, tid, http.MethodGet, "/v1/view/topics?roots=false&"+query, as, nil)
	got := map[string][]string{}
	for _, raw := range asSlice(out["topics"]) {
		row, _ := raw.(map[string]any)
		id, _ := row["task_id"].(string)
		got[id] = tagStrs(row["tags"])
	}
	return code, got, out
}

func tagSet(m map[string][]string) map[string]bool {
	out := map[string]bool{}
	for k := range m {
		out[k] = true
	}
	return out
}

// The reads: GET /v1/view/topic-tags counts only what the reader sees (a
// private channel's tag is a member's only), tag= is an AND over a comma
// list and repeated tag=, a bad or empty token is 400 bad_tag, 11 tags 400
// too_many_tags, the rows and the topic read carry tags, and a since= read
// with tag= answers the full page (delta false, spec 196 2.6).
// RED CONTROL: drop the len(sq.Tags) > 0 rule in readDelta -> delta true.
func TestTopicTagsViews(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	a, b, c, p := uuidV4(), uuidV4(), uuidV4(), uuidV4()
	privateChannel(t, e, tid, "priv", "HUM-1", "HUM-3")
	for _, task := range []string{a, b, c} {
		tagCard(t, e, tid, task, "lobby", "HUM-1", "")
	}
	tagCard(t, e, tid, p, "priv", "HUM-1", "")
	for _, l := range []struct{ task, tag string }{{a, "billing"}, {a, "q4"}, {b, "billing"}, {b, "q4"}, {b, "urgent"}, {c, "billing"}, {p, "billing"}, {p, "secret"}} {
		if code, out := addTag(t, e, tid, l.task, "HUM-1", l.tag); code != http.StatusOK {
			t.Fatalf("tag %s %s: %d %v", l.task, l.tag, code, out)
		}
	}
	want := []any{map[string]any{"slug": "billing", "count": float64(3)}, map[string]any{"slug": "q4", "count": float64(2)},
		map[string]any{"slug": "urgent", "count": float64(1)}}
	code, out := call(t, e, tid, http.MethodGet, "/v1/view/topic-tags", "HUM-2", nil)
	if code != http.StatusOK || !reflect.DeepEqual(tagSlugCounts(out["tags"]), want) {
		t.Fatalf("HUM-2 topic-tags: %d %v", code, out)
	}
	// SPL-8193: each row names its topics with their line counts; b (two
	// tags) is under both, the private channel's p under none for HUM-2
	if got, want := tagRowTopics(out["tags"], "billing"), sortedTopics(map[string]float64{a: 1, b: 1, c: 1}); !reflect.DeepEqual(got, want) {
		t.Fatalf("billing topics %v, want %v", got, want)
	}
	if got, want := tagRowTopics(out["tags"], "urgent"), sortedTopics(map[string]float64{b: 1}); !reflect.DeepEqual(got, want) {
		t.Fatalf("urgent topics %v, want %v", got, want)
	}
	if _, out := call(t, e, tid, http.MethodGet, "/v1/view/topic-tags", "HUM-3", nil); len(asSlice(out["tags"])) != 4 {
		t.Fatalf("CONTROL: the private channel's member sees its tags: %v", out)
	}
	for _, q := range []struct {
		query string
		want  []string
	}{
		{"tag=billing", []string{a, b, c}},
		{"tag=billing,q4", []string{a, b}},
		{"tag=q4&tag=billing", []string{a, b}},
		{"tag=%23Q4,billing,urgent", []string{b}},
		{"tag=secret", nil},
		{"tag=nobody-uses-it", nil},
	} {
		code, got, out := tagTopics(t, e, tid, "HUM-2", q.query)
		wantSet := map[string]bool{}
		for _, id := range q.want {
			wantSet[id] = true
		}
		if code != http.StatusOK || !reflect.DeepEqual(tagSet(got), wantSet) {
			t.Errorf("%s: %d %v, want %v (%v)", q.query, code, tagSet(got), q.want, out)
		}
	}
	if _, got, _ := tagTopics(t, e, tid, "HUM-2", "tag=urgent"); !reflect.DeepEqual(got[b], []string{"billing", "q4", "urgent"}) {
		t.Errorf("row tags: %v", got[b])
	}
	eleven := make([]string, 11)
	for i := range eleven {
		eleven[i] = "t" + string(rune('a'+i))
	}
	for _, q := range []struct{ query, token string }{
		{"tag=", "bad_tag"}, {"tag=,", "bad_tag"}, {"tag=a,,b", "bad_tag"}, {"tag=a&tag=", "bad_tag"}, {"tag=a%2Fb", "bad_tag"},
		{"tag=" + strings.Join(eleven, ","), "too_many_tags"},
	} {
		if code, _, out := tagTopics(t, e, tid, "HUM-2", q.query); code != http.StatusBadRequest || out["error"] != q.token {
			t.Errorf("%s: %d %v, want 400 %s", q.query, code, out, q.token)
		}
	}
	if code, _, out := tagTopics(t, e, tid, "HUM-2", "tag="+strings.Join(eleven[:10], ",")+",ta"); code != http.StatusOK {
		t.Errorf("10 distinct tags (one repeated): %d %v", code, out)
	}
	if code, out := call(t, e, tid, http.MethodGet, "/v1/view/topics/"+b, "HUM-2", nil); code != http.StatusOK || !reflect.DeepEqual(tagStrs(out["tags"]), []string{"billing", "q4", "urgent"}) {
		t.Errorf("topic read: %d %v", code, out["tags"])
	}
	since := url.QueryEscape(viewCursor(time.Now().UTC().Add(-time.Minute), "sync"))
	_, _, plain := tagTopics(t, e, tid, "HUM-2", "since="+since)
	_, got, tagged := tagTopics(t, e, tid, "HUM-2", "tag=billing&since="+since)
	if plain["delta"] != true || tagged["delta"] != false || len(got) != 3 {
		t.Errorf("since=: plain delta %v, tag= delta %v with %d rows, want true, false, 3", plain["delta"], tagged["delta"], len(got))
	}
}

// The live frame: a member watching the topic gets topic_tags with the
// topic's tags; a member outside the private channel, following everything,
// gets nothing.
// RED CONTROL: fanoutTopic sending to every socket of the workspace (no
// wuiConn.wants) -> the outsider receives the private topic's frame.
func TestTopicTagsFrame(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	ctx := context.Background()
	T := uuidV4()
	privateChannel(t, e, tid, "priv", "HUM-1", "HUM-3")
	tagCard(t, e, tid, T, "priv", "HUM-1", "")
	member := dialMember(t, e, tid, "HUM-3", "HUM-3")
	wsjson.Write(ctx, member, map[string]string{"type": "subscribe", "task_id": T}) //nolint:errcheck
	readType(t, member, "subscribed")
	outsider := dialMember(t, e, tid, "HUM-2", "HUM-2")
	wsjson.Write(ctx, outsider, map[string]any{"type": "subscribe", "all": true}) //nolint:errcheck
	readType(t, outsider, "subscribed")
	if code, out := addTag(t, e, tid, T, "HUM-1", "Billing"); code != http.StatusOK {
		t.Fatalf("add: %d %v", code, out)
	}
	f := readType(t, member, "topic_tags")
	if f["task_id"] != T || f["added"] != "billing" || f["set_by"] != "HUM-1" || f["channel"] != "priv" || !reflect.DeepEqual(tagStrs(f["tags"]), []string{"billing"}) {
		t.Fatalf("frame: %v", f)
	}
	if code, out := removeTag(t, e, tid, T, "HUM-1", "billing"); code != http.StatusOK {
		t.Fatalf("remove: %d %v", code, out)
	}
	if f := readType(t, member, "topic_tags"); f["removed"] != "billing" || len(asSlice(f["tags"])) != 0 {
		t.Fatalf("remove frame: %v", f)
	}
	expectNoFrame(t, outsider, "topic_tags")
	member.Close(websocket.StatusNormalClosure, "")   //nolint:errcheck
	outsider.Close(websocket.StatusNormalClosure, "") //nolint:errcheck
}

// topicTagsPreflight answers POST, DELETE on both tag paths; topicPreflight
// still answers PUT, DELETE on the priority path.
func TestTopicTagsPreflight(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	T := uuidV4()
	for _, c := range []struct{ path, want string }{
		{"/v1/topics/" + T + "/tags", "POST, DELETE"},
		{"/v1/topics/" + T + "/tags/billing", "POST, DELETE"},
		{"/v1/topics/" + T + "/priority", "PUT, DELETE"},
	} {
		req, _ := http.NewRequest(http.MethodOptions, e.url(tid)+c.path, nil)
		req.Header.Set("Origin", wuiOrigin)
		req.Header.Set("Access-Control-Request-Method", "POST")
		resp, err := e.client.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if resp.StatusCode != http.StatusNoContent || resp.Header.Get("Access-Control-Allow-Methods") != c.want {
			t.Errorf("preflight %s: %d %q, want %q", c.path, resp.StatusCode, resp.Header.Get("Access-Control-Allow-Methods"), c.want)
		}
	}
}

// GET /v1/view/topic-tags applies the topic list's hub filters too: in the
// demo workspace a topic whose opening message the moderation hid does not
// count for a reader who is no moderator, and a tag only it carries is not
// listed (spec 196 2.4); a moderator (HUM-8) still counts it.
// RED CONTROL: hiddenTagCounts returning counts as they are -> HUM-2 reads
// billing 2 and hidden-only 1.
func TestTopicTagsModeratedCounts(t *testing.T) {
	demo := newTenantID("t")
	e := archiveEnv(t, func(o *hub.Options) {
		o.Authorizer = multiRole{roleOf{"HUM-8": rbac.BizOwner, "HUM-9": rbac.Admin}}
		o.DemoWorkspace = demo
	})
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := e.st.CreateTenant(context.Background(), store.Tenant{ID: demo, RootPubKey: pub}); err != nil {
		t.Fatal(err)
	}
	a, b := uuidV4(), uuidV4()
	hidden := tagCard(t, e, demo, a, "lobby", "HUM-1", "")
	tagCard(t, e, demo, b, "lobby", "HUM-1", "")
	for _, l := range []struct{ task, tag string }{{a, "billing"}, {a, "hidden-only"}, {b, "billing"}} {
		if code, out := addTag(t, e, demo, l.task, "HUM-1", l.tag); code != http.StatusOK {
			t.Fatalf("tag: %d %v", code, out)
		}
	}
	if err := e.st.(store.MessageModeration).SetHidden(context.Background(), demo, hidden, true, "HUM-8", time.Now().UTC()); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		as   string
		want []any
	}{
		{"HUM-2", []any{map[string]any{"slug": "billing", "count": float64(1)}}},
		{"HUM-8", []any{map[string]any{"slug": "billing", "count": float64(2)}, map[string]any{"slug": "hidden-only", "count": float64(1)}}},
	} {
		if code, out := call(t, e, demo, http.MethodGet, "/v1/view/topic-tags", c.as, nil); code != http.StatusOK || !reflect.DeepEqual(tagSlugCounts(out["tags"]), c.want) {
			t.Errorf("%s: %d %v, want %v", c.as, code, out["tags"], c.want)
		}
	}
	// SPL-8193: the recount keeps only the kept topics on the row
	_, out := call(t, e, demo, http.MethodGet, "/v1/view/topic-tags", "HUM-2", nil)
	if got, want := tagRowTopics(out["tags"], "billing"), sortedTopics(map[string]float64{b: 1}); !reflect.DeepEqual(got, want) {
		t.Errorf("HUM-2 billing topics %v, want %v", got, want)
	}
}

// tagSlugCounts is a topic-tags answer's rows without their topics.
func tagSlugCounts(tags any) []any {
	out := []any{}
	for _, r := range asSlice(tags) {
		m, _ := r.(map[string]any)
		out = append(out, map[string]any{"slug": m["slug"], "count": m["count"]})
	}
	return out
}

// tagRowTopics is the topics of the row slug, as decoded JSON.
func tagRowTopics(tags any, slug string) []any {
	for _, r := range asSlice(tags) {
		if m, _ := r.(map[string]any); m["slug"] == slug {
			return asSlice(m["topics"])
		}
	}
	return nil
}

// sortedTopics is the JSON topics a row should carry: by task id.
func sortedTopics(counts map[string]float64) []any {
	ids := make([]string, 0, len(counts))
	for id := range counts {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	out := []any{}
	for _, id := range ids {
		out = append(out, map[string]any{"task_id": id, "count": counts[id]})
	}
	return out
}

// tagCounts is GET /v1/view/topic-tags (query appended) as as, slug ->
// count.
func tagCounts(t *testing.T, e *env, tid, query, as string) map[string]int {
	t.Helper()
	code, out := call(t, e, tid, http.MethodGet, "/v1/view/topic-tags"+query, as, nil)
	if code != http.StatusOK {
		t.Fatalf("topic-tags%s as %s: %d %v", query, as, code, out)
	}
	got := map[string]int{}
	for _, row := range asSlice(out["tags"]) {
		m, _ := row.(map[string]any)
		n, _ := m["count"].(float64)
		got[m["slug"].(string)] = int(n)
	}
	return got
}

// Spec 209 row A3 (SPL-8627): ?kinds=all also counts the issues every
// member reads (their labels, links on the issue's task_id, rdb 0371); the
// default answer stays the channel topics' only. A tag only an issue carries
// is listed with kinds=all and not without; a tag a topic and an issue both
// carry counts both; an archived issue's tag does not count; any other
// kinds= is 400 bad_kinds.
// RED CONTROL: otherKindTagCounts not called -> the issue-only tag is
// missing from kinds=all (commit body).
func TestTopicTagsAllKindsIssues(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	ctx, now := context.Background(), time.Now().UTC()
	is := e.st.(store.Issues)
	for _, l := range []string{"billing", "invoice-only", "archived-only"} {
		if _, err := is.CreateIssueLabel(ctx, store.IssueLabel{TenantID: tid, LabelID: l, Name: l, CreatedBy: "HUM-1"}, now); err != nil {
			t.Fatal(err)
		}
	}
	for _, labels := range [][]string{{"billing", "invoice-only"}, {"archived-only"}} {
		if _, err := is.CreateIssue(ctx, store.Issue{Discussions: []string{testDiscussion}, TenantID: tid, Title: "Invoice run",
			Labels: labels, TaskID: uuidV4(), CreatedBy: "HUM-1"}, now); err != nil {
			t.Fatal(err)
		}
	}
	all, err := is.ListIssues(ctx, tid)
	if err != nil || len(all) != 2 {
		t.Fatalf("issues: %v %v", all, err)
	}
	for _, it := range all {
		if len(it.Labels) == 1 {
			if _, _, err := is.ArchiveIssue(ctx, tid, it.Number, "HUM-1", now, false); err != nil {
				t.Fatal(err)
			}
		}
	}
	task := uuidV4()
	tagCard(t, e, tid, task, "lobby", "HUM-1", "")
	if code, out := addTag(t, e, tid, task, "HUM-1", "billing"); code != http.StatusOK {
		t.Fatalf("tag: %d %v", code, out)
	}
	if got := tagCounts(t, e, tid, "", "HUM-2"); !reflect.DeepEqual(got, map[string]int{"billing": 1}) {
		t.Errorf("default: %v, want the topic's billing only", got)
	}
	if got := tagCounts(t, e, tid, "?kinds=all", "HUM-2"); !reflect.DeepEqual(got, map[string]int{"billing": 2, "invoice-only": 1}) {
		t.Errorf("kinds=all: %v, want billing 2 (topic + issue) and invoice-only 1", got)
	}
	code, out := call(t, e, tid, http.MethodGet, "/v1/view/topic-tags?kinds=all", "HUM-2", nil)
	if code != http.StatusOK || !reflect.DeepEqual(out["tags"], []any{map[string]any{"slug": "billing", "count": float64(2)},
		map[string]any{"slug": "invoice-only", "count": float64(1)}}) {
		t.Errorf("kinds=all order: %d %v, want most used first", code, out["tags"])
	}
	for _, q := range []string{"?kinds=topic", "?kinds=ALL", "?kinds=all,doc"} {
		if code, out := call(t, e, tid, http.MethodGet, "/v1/view/topic-tags"+q, "HUM-2", nil); code != http.StatusBadRequest || out["error"] != "bad_kinds" {
			t.Errorf("%s: %d %v, want 400 bad_kinds", q, code, out)
		}
	}
}

// Spec 209 row A3 on testkit Postgres (the Qto documents and their lock are
// Postgres only): ?kinds=all counts a document's tags for a reader who may
// open it, and a document locked to another person (rdb 0256) is not
// counted; the default answer counts no document.
// RED CONTROL: objectTagCountsSQL without its workspace_doc EXISTS (the
// door skipped) -> the locked doc's tag is counted for another admin
// (commit body).
//
//	go test ./internal/hub -run TopicTagsAllKindsDocLock -v   (SPOOL_TEST_PG_DSN)
func TestTopicTagsAllKindsDocLock(t *testing.T) {
	r := newDocLockRig(t)
	owner, admin := r.viewers[0].hum, r.viewers[1].hum
	for _, l := range []struct{ doc, tag string }{{r.locked, "locked-only"}, {r.locked, "both"}, {r.open, "open-doc"}, {r.open, "both"}} {
		mustCall(t, r.e, r.tid, http.MethodPost, docTreeAPI+"/"+l.doc+"/tags", owner, map[string]any{"tag": l.tag}, 200)
	}
	for _, c := range []struct {
		as, query string
		want      map[string]int
	}{
		{owner, "?kinds=all", map[string]int{"both": 2, "locked-only": 1, "open-doc": 1}},
		{admin, "?kinds=all", map[string]int{"both": 1, "open-doc": 1}},
		{owner, "", map[string]int{}},
	} {
		if got := tagCounts(t, r.e, r.tid, c.query, c.as); !reflect.DeepEqual(got, c.want) {
			t.Errorf("%s topic-tags%s: %v, want %v", c.as, c.query, got, c.want)
		}
	}
}
