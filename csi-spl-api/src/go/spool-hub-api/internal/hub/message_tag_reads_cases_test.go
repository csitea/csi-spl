package hub_test

import (
	"context"
	"net/http"
	"reflect"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The tag reads (spec 212 row M3, SPL-9440) after a message changed, and for
// callers who are no channel member. message_tag_reads_test.go's helpers.
//
//	go test ./internal/hub -run MessageTagReads -v

// tagMsg tags msg with x in the store.
func tagMsg(t *testing.T, e *env, tid, msg string) {
	t.Helper()
	if _, err := e.st.(store.MessageTagStore).AddMessageTag(context.Background(), store.MessageTagWrite{Tenant: tid, MsgID: msg, Raw: "x", By: "HUM-1", At: time.Now()}); err != nil {
		t.Fatal(err)
	}
}

// wantTagged reads tag as a member by both routes: want across topics and,
// the same ids, in topic task; with none, the topic answers code.
func wantTagged(t *testing.T, e *env, tid, what, tag, task, as string, code int, want ...string) {
	t.Helper()
	if want == nil {
		want = []string{}
	}
	if got, out := call(t, e, tid, http.MethodGet, viewMessages+"?tag="+tag, as, nil); got != http.StatusOK || !reflect.DeepEqual(msgIDsOf(t, out), want) {
		t.Errorf("%s, across topics as %s: %d %v, want %v", what, as, got, msgIDsOf(t, out), want)
	}
	if got, out := call(t, e, tid, http.MethodGet, topicMessages(task)+"?tag="+tag, as, nil); got != code || !reflect.DeepEqual(msgIDsOf(t, out), want) {
		t.Errorf("%s, in the topic as %s: %d %v, want %d %v", what, as, got, msgIDsOf(t, out), code, want)
	}
}

// Messages of one instant page by both routes in msg_id order, each once.
// RED CONTROL: the store's cursor on received_at alone -> page 2 is empty.
func TestMessageTagReadsSameInstant(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	task, at, want := uuidV4(), time.Now().UTC().Truncate(time.Microsecond), []string{}
	for range 5 {
		id := putCard(t, e, tid, task, "", "HUM-1", hub.WUIBox, 1, at)
		tagMsg(t, e, tid, id)
		want = append(want, id)
	}
	slices.Sort(want)
	for _, path := range []string{viewMessages, topicMessages(task)} {
		for _, limit := range []string{"1", "2"} {
			got, base := []string{}, path+"?tag=x&limit="+limit
			for page := base; page != "" && len(got) <= len(want); {
				_, out := call(t, e, tid, http.MethodGet, page, "HUM-2", nil)
				got, page = append(got, msgIDsOf(t, out)...), ""
				if next, ok := out["next"].(string); ok {
					page = base + "&after=" + next
				}
			}
			if !reflect.DeepEqual(got, want) {
				t.Errorf("GET %s, pages of %s: %v, want %v", path, limit, got, want)
			}
		}
	}
}

// A message edited or deleted through its own route, and one past its
// retention, as the tag reads answer next.
// RED CONTROLS: ApplyEdit without the issue tag sync, DeleteMessage deleting
// nothing, the store's door without expires_at -> each its own line below.
func TestMessageTagReadsAfterWrites(t *testing.T) {
	m := newModRig(t)
	e, tid, ok := m.e, m.demo, http.StatusOK
	i, err := e.st.(store.Issues).CreateIssue(context.Background(), store.Issue{TenantID: tid, Title: "One", TaskID: uuidV4(),
		Discussions: []string{m.t1}, CreatedBy: m.dev}, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	key := store.IssueKey(i.Prefix, i.Number)
	slug, body := strings.ToLower(key), "now about "+key
	tagMsg(t, e, tid, m.reply)
	wantTagged(t, e, tid, "CONTROL: before the edit", slug, m.t1, m.dev, ok)
	if code, out := call(t, e, tid, http.MethodPatch, "/v1/messages/"+m.reply, m.dev, map[string]string{"body": body}); code != ok {
		t.Fatalf("edit: %d %v", code, out)
	}
	wantTagged(t, e, tid, "edited to name the issue", slug, m.t1, m.dev, ok, m.reply)
	_, out := call(t, e, tid, http.MethodGet, viewMessages+"?tag="+slug, m.dev, nil)
	if rows := asSlice(out["messages"]); len(rows) == 1 {
		row, _ := rows[0].(map[string]any)
		env, _ := row["env"].(map[string]any)
		inner, _ := env["msg"].(map[string]any)
		if row["revision"] != 2.0 || !reflect.DeepEqual(row["tags"], []any{slug, "x"}) || inner["body"] != body {
			t.Errorf("the edited message: %v", row)
		}
	}
	if code, out := call(t, e, tid, http.MethodDelete, "/v1/messages/"+m.reply, m.dev, nil); code/100 != 2 {
		t.Fatalf("delete: %d %v", code, out)
	}
	wantTagged(t, e, tid, "deleted", slug, m.t1, m.dev, ok)

	old, task, at := uuidV4(), uuidV4(), time.Now().UTC().Add(-time.Hour)
	if _, err := e.st.InsertMessage(context.Background(), store.Message{TenantID: tid, MsgID: old, TaskID: task, Channel: "lobby", IsParent: 1, TS: at,
		FromBox: hub.WUIBox, FromID: m.dev, ToBox: hub.WUIBox, ToID: "ALL-0", Kind: "note", Body: "old", Files: []byte(`[]`), Msg: []byte(`{"v":1,"body":"old"}`),
		Env: []byte(`{"id":"` + old + `"}`), ReceivedAt: at, ExpiresAt: at.Add(time.Minute)}); err != nil {
		t.Fatal(err)
	}
	tagMsg(t, e, tid, old)
	wantTagged(t, e, tid, "expired", "x", task, m.dev, http.StatusNotFound)
}

// A message moved to another topic through its route reads there by its tag
// and no longer in the topic it left; a topic moved to a members-only channel
// leaves the reads of who is not in it.
// RED CONTROL: the store's door dropped -> HUM-1 still reads U's card.
func TestMessageTagReadsMoved(t *testing.T) {
	g := moveEnv(t)
	ok := http.StatusOK
	tagMsg(t, g.e, g.tid, g.r3)
	wantTagged(t, g.e, g.tid, "CONTROL: before", "x", g.T, "HUM-1", ok, g.r3)
	if code, out := g.move(t, g.r3, "HUM-1", map[string]string{"to_task": g.U}); code != ok {
		t.Fatalf("move the message: %d %v", code, out)
	}
	wantTagged(t, g.e, g.tid, "in its new topic", "x", g.U, "HUM-1", ok, g.r3)
	if code, out := call(t, g.e, g.tid, http.MethodGet, topicMessages(g.T)+"?tag=x", "HUM-1", nil); code != ok || len(msgIDsOf(t, out)) != 0 {
		t.Errorf("the topic it left: %d %v, want 200 and none", code, out)
	}
	_, out := call(t, g.e, g.tid, http.MethodGet, viewMessages+"?tag=x", "HUM-1", nil)
	if rows := asSlice(out["messages"]); len(rows) == 1 {
		if m := rows[0].(map[string]any); m["task_id"] != g.U || m["channel"] != "ops" {
			t.Errorf("the moved message's place: %v %v, want %s ops", m["task_id"], m["channel"], g.U)
		}
	}
	if code, out := g.move(t, g.uCard, "HUM-2", map[string]string{"to_channel": "secret"}); code != ok {
		t.Fatalf("move the topic: %d %v", code, out)
	}
	wantTagged(t, g.e, g.tid, "a member of the new channel", "x", g.U, "HUM-2", ok, g.r3)
	wantTagged(t, g.e, g.tid, "not a member of it", "x", g.U, "HUM-1", http.StatusNotFound)
}

// A member taken out of a private channel loses its messages on both routes
// with the next read; the member who stays keeps them.
// RED CONTROL: taggedQuery without q.ReaderChannels' source of truth (a
// channel list kept from before) or the store's door dropped -> HUM-3 still
// reads priv.
func TestMessageTagReadsMemberRemoved(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	privateChannel(t, e, tid, "priv", "HUM-1", "HUM-3")
	task := uuidV4()
	msg := taggedCard(t, e, tid, task, "priv", "HUM-1", "x")
	wantTagged(t, e, tid, "CONTROL: a member", "x", task, "HUM-3", http.StatusOK, msg)
	if err := e.st.RemoveChannelHuman(context.Background(), tid, "priv", "HUM-3"); err != nil {
		t.Fatal(err)
	}
	wantTagged(t, e, tid, "removed", "x", task, "HUM-3", http.StatusNotFound)
	wantTagged(t, e, tid, "who stayed", "x", task, "HUM-1", http.StatusOK, msg)
}

// An agent added to the DM HUM-1 <-> HUM-2: HUM-2 reads its tagged reply to
// HUM-1 by both routes, HUM-3 neither.
// RED CONTROL: the store's door without dmAgentDoorSQL -> HUM-2 reads the
// opening only.
func TestMessageTagReadsDMAgent(t *testing.T) {
	e := tagEnv(t)
	tid, _ := e.tenant()
	ctx, now, task := context.Background(), time.Now().UTC().Truncate(time.Microsecond), uuidV4()
	h1, h2, agent := store.DMEnd{ID: "HUM-1", Box: hub.WUIBox}, store.DMEnd{ID: "HUM-2", Box: hub.WUIBox}, store.DMEnd{ID: "c-9", Box: "box-a"}
	pair, err := store.NewDMPair(h1, h2)
	if err != nil {
		t.Fatal(err)
	}
	if err := e.st.(store.DMAgentStore).AddDMAgent(ctx, tid, pair, agent, "HUM-1", now.Add(-time.Minute)); err != nil {
		t.Fatal(err)
	}
	put := func(from, to store.DMEnd, at time.Time) string {
		id := uuidV4()
		if _, err := e.st.InsertMessage(ctx, store.Message{TenantID: tid, MsgID: id, TaskID: task, TS: at, FromBox: from.Box, FromID: from.ID,
			ToBox: to.Box, ToID: to.ID, Kind: "note", Body: "dm", Files: []byte(`[]`), Msg: []byte(`{"v":1,"body":"dm"}`), Env: []byte(`{"id":"` + id + `"}`),
			ReceivedAt: at, ExpiresAt: at.Add(time.Hour)}); err != nil {
			t.Fatal(err)
		}
		tagMsg(t, e, tid, id)
		return id
	}
	opening, reply := put(h1, h2, now), put(agent, h1, now.Add(time.Second))
	wantTagged(t, e, tid, "an end", "x", task, "HUM-1", http.StatusOK, opening, reply)
	wantTagged(t, e, tid, "the other end", "x", task, "HUM-2", http.StatusOK, opening, reply)
	wantTagged(t, e, tid, "no end", "x", task, "HUM-3", http.StatusNotFound)
}

// Behind the session door both routes answer 401 view_door with no message
// to a caller without a member session: nobody, and a box with its own upload
// token. A pure_agent seat's session reads as any member: the public message,
// not the private channel's.
// RED CONTROL: the routes registered without viewHandler / stampedView -> the
// anonymous GET is no 401; the store's door dropped -> the seat reads priv.
func TestMessageTagReadsNoSession(t *testing.T) {
	r := newDoorRig(t)
	e := r.e
	tid, _ := e.tenant()
	b := e.box(tid, "box-a", "c-101")
	e.pin(tid, b)
	privateChannel(t, e, tid, "priv", "HUM-901")
	T, P := uuidV4(), uuidV4()
	open, closed := taggedCard(t, e, tid, T, "lobby", "HUM-901", "x"), taggedCard(t, e, tid, P, "priv", "HUM-901", "x")
	token := e.uploadToken(tid, b)
	for _, path := range []string{viewMessages + "?tag=x", topicMessages(T) + "?tag=x", topicMessages(T)} {
		for name, hdr := range map[string][2]string{"nobody": {"Origin", wuiOrigin}, "a box's token": {"Authorization", "Bearer " + token}} {
			if code, _, body := viewGet(t, e, tid, path, hdr[0], hdr[1]); code != http.StatusUnauthorized || errToken(body) != "view_door" {
				t.Errorf("%s, GET %s: %d %s, want 401 view_door", name, path, code, body)
			}
		}
	}
	seat, _ := (&notesRig{r: r}).browserAs(t, tid, rbac.PureAgent)
	as := &doorRig{e: e, browser: seat}
	for _, c := range []struct {
		path string
		code int
		has  bool
	}{{viewMessages + "?tag=x", http.StatusOK, true}, {topicMessages(T) + "?tag=x", http.StatusOK, true}, {topicMessages(P) + "?tag=x", http.StatusNotFound, false}} {
		code, _, body := as.get(t, tid, c.path)
		if code != c.code || strings.Contains(body, open) != c.has || strings.Contains(body, closed) {
			t.Errorf("a pure_agent seat, GET %s: %d %s, want %d without %s", c.path, code, body, c.code, closed)
		}
	}
}
