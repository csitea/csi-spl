package hub_test

// SPL-10291: mail between two agents (a direct message whose two ends are
// agents, search.Relay) is read by no person in the workspace: not by a
// visitor, a developer, an admin or the owner. Every way in answers as for a
// message that does not exist. Measured on dev on 2026-12-31; this keeps it so.
//
// A mail sent on the topic of a channel is a post of that channel
// (TestAgentMailOnChannelTopicIsAChannelPost): its readers read it.

import (
	"context"
	"net/http"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// agentMailRig: pure is a topic of agent mail only, one line of it naming HUM-1
// and one carrying file; lobby is a #lobby topic; mixed holds a question to HUM-1 (asked) and a mail
// between the two agents (hidden).
type agentMailRig struct {
	e                             *env
	tid, pure, mixed, lobby, file string
	mail, naming, hidden, askedID string
}

func newAgentMailRig(t *testing.T, role string) agentMailRig {
	t.Helper()
	e := followEnv(t, func(o *hub.Options) {
		o.Authorizer = rbac.Fixed(role)
		o.SearchRatePerMin = 1000
	})
	r := agentMailRig{e: e, pure: uuidV4(), mixed: uuidV4(), lobby: uuidV4(), file: strings.Repeat("d", 64)}
	r.tid, _ = e.tenant()
	now := time.Now().UTC().Truncate(time.Microsecond).Add(-time.Minute)
	r.mail = putRow(t, e, r.tid, r.pure, "", "c-901", "c-902", "zebrafence made-up mail", now).MsgID
	r.naming = putRow(t, e, r.tid, r.pure, "", "c-902", "c-901", "@HUM-1 zebrafence made-up answer", now.Add(time.Second)).MsgID
	putFileRow(t, e, r.tid, r.pure, "", "c-901", "c-902", r.file, now.Add(2*time.Second))
	r.askedID = putRow(t, e, r.tid, r.mixed, "", "c-901", "HUM-1", "zebrafence made-up question", now.Add(3*time.Second)).MsgID
	r.hidden = putRow(t, e, r.tid, r.mixed, "", "c-901", "c-902", "zebrafence made-up aside", now.Add(4*time.Second)).MsgID
	putRow(t, e, r.tid, r.lobby, "lobby", "c-901", "ALL-0", "made-up lobby post", now.Add(5*time.Second))
	return r
}

// eachRole runs f as HUM-1 holding each role in turn, guest to owner.
func eachRole(t *testing.T, f func(t *testing.T, r agentMailRig)) {
	for _, role := range []string{rbac.Visitor, rbac.Developer, rbac.Admin, rbac.BizOwner} {
		t.Run(role, func(t *testing.T) { f(t, newAgentMailRig(t, role)) })
	}
}

func TestAgentMailIsReadByNoPersonByLink(t *testing.T) {
	eachRole(t, func(t *testing.T, r agentMailRig) {
		for _, path := range []string{
			"/v1/view/topics/" + r.pure, "/v1/view/topics/" + r.pure + "/children",
			"/v1/topics/" + r.pure + "/messages", "/v1/topics/" + r.pure + "/labels",
			"/v1/view/messages/" + r.mail + "/topic", "/v1/view/messages/" + r.naming + "/topic",
			"/v1/messages/" + r.mail + "/labels", "/v1/messages/" + r.naming + "/tags",
			"/v1/messages/" + r.hidden + "/labels",
		} {
			if code, out := call(t, r.e, r.tid, http.MethodGet, path, "HUM-1", nil); code != http.StatusNotFound {
				t.Errorf("GET %s: %d %v, want 404", path, code, out)
			}
		}
		if code := getFile(t, r.e, r.tid, r.file, "HUM-1"); code != http.StatusNotFound {
			t.Errorf("the mail's file: %d, want 404", code)
		}
		// CONTROL: the question to HUM-1 is read, the aside next to it is not.
		if code, n := readTopic(t, r.e, r.tid, r.mixed, "HUM-1"); code != http.StatusOK || n != 1 {
			t.Errorf("the mixed topic: %d with %d messages, want 200 with the question alone", code, n)
		}
		if code, out := call(t, r.e, r.tid, http.MethodGet, "/v1/messages/"+r.askedID+"/labels", "HUM-1", nil); code != http.StatusOK {
			t.Errorf("CONTROL: the question to HUM-1: %d %v", code, out)
		}
	})
}

func TestAgentMailIsFoundByNoPerson(t *testing.T) {
	eachRole(t, func(t *testing.T, r agentMailRig) {
		for q, want := range map[string]int{
			"type:msg zebrafence":              1, // CONTROL: the question to HUM-1
			"type:msg from:c-901 zebrafence":   1,
			"type:msg is:relay zebrafence":     0,
			"type:msg to:c-902 zebrafence":     0,
			"type:msg from:c-902 zebrafence":   0,
			"type:msg topic:" + r.pure + " ze": 0,
		} {
			code, _, res, _ := searchGet(t, r.e, r.tid, q, "", memberHeader, "HUM-1")
			got := res.Groups["messages"].Results
			if code != http.StatusOK || len(got) != want || (want == 1 && got[0]["msg_id"] != r.askedID) {
				t.Errorf("%q: %d %v, want %d hit(s)", q, code, got, want)
			}
		}
		for _, list := range []string{"?roots=false", "?dm=true", "?dm=true&peer=c-901"} {
			ids := idSet(t, r.e, r.tid, "/v1/view/topics"+list, "HUM-1", "topics", "task_id")
			if ids[r.pure] || !ids[r.mixed] {
				t.Errorf("topics%s: %v, want the mixed topic and not the mail's", list, ids)
			}
		}
	})
}

func TestAgentMailReachesNoBrowserSocket(t *testing.T) {
	eachRole(t, func(t *testing.T, r agentMailRig) {
		ctx := context.Background()
		c := dialMember(t, r.e, r.tid, "HUM-1", "HUM-1")
		wsjson.Write(ctx, c, map[string]string{"type": "subscribe", "task_id": r.pure}) //nolint:errcheck
		if f := readType(t, c, "error"); f["error"] != "not_found" {
			t.Errorf("subscribe to the mail's topic: %v, want not_found", f)
		}
		for _, sub := range []map[string]any{{"type": "subscribe", "all": true}, {"type": "subscribe", "peer": "c-901"},
			{"type": "subscribe", "task_id": r.mixed}} { // CONTROL: the mixed topic is HUM-1's too
			wsjson.Write(ctx, c, sub) //nolint:errcheck
			readType(t, c, "subscribed")
		}
		a := agentBox(t, r)
		boxMail(t, a, r.mixed, "c-902", "box-b", "zebrafence live aside")
		boxMail(t, a, r.lobby, hub.BroadcastID, hub.WUIBox, "zebrafence live lobby post") // CONTROL: sent last
		if got := bodyOf(t, readType(t, c, "message")); got != "zebrafence live lobby post" {
			t.Errorf("a person's socket received %q before the lobby post", got)
		}
	})
}

// agentBox is box-a, seating c-901, with c-902 on box-b.
func agentBox(t *testing.T, r agentMailRig) *box {
	t.Helper()
	a, b := r.e.box(r.tid, "box-a", "c-901"), r.e.box(r.tid, "box-b", "c-902")
	for _, x := range []*box{a, b} {
		r.e.pin(r.tid, x)
		if _, err := x.c.Sync(context.Background()); err != nil {
			t.Fatal(err)
		}
	}
	return a
}

// boxMail sends body from c-901 on task, with no channel tag.
func boxMail(t *testing.T, a *box, task, to, toBox, body string) {
	t.Helper()
	if _, err := action.SendCtx(context.Background(), a.cfg, action.SendArgs{From: "c-901", To: to, ToBox: toBox,
		TaskID: task, Kind: "note", Body: body, Hub: a.c}); err != nil {
		t.Fatalf("send %q: %v", body, err)
	}
}

// A mail sent on a channel's topic is a post of that channel: a visitor who
// reads the channel reads it. The help page says so.
func TestAgentMailOnChannelTopicIsAChannelPost(t *testing.T) {
	r := newAgentMailRig(t, rbac.Visitor)
	boxMail(t, agentBox(t, r), r.lobby, "c-902", "box-b", "zebrafence mail on a lobby topic")
	if code, n := readTopic(t, r.e, r.tid, r.lobby, "HUM-1"); code != http.StatusOK || n != 2 {
		t.Errorf("the lobby topic: %d with %d messages, want 200 with both", code, n)
	}
}

// The PDF export holds what the box's operator reads: no mail between agents.
func TestAgentMailIsNotExported(t *testing.T) {
	g := topicExportEnv(t, true)
	now := time.Now().UTC().Truncate(time.Second)
	pure, mixed := uuidV4(), uuidV4()
	g.put(t, pure, "", "c-901", "c-902", now)
	g.put(t, mixed, "", "c-901", "c-902", now)
	asked := g.put(t, mixed, "", "c-901", g.op, now.Add(time.Second)) // CONTROL
	if a := g.export(t, g.tokens["box-b"], pure, ""); a.status != http.StatusNotFound || a.token != "not_found" {
		t.Errorf("export of agent mail: %d %s, want 404 not_found", a.status, a.token)
	}
	if a := g.export(t, g.tokens["box-b"], mixed, ""); a.status != http.StatusOK || !slices.Equal(a.ids, []string{asked}) {
		t.Errorf("export of the mixed topic: %d %v, want the question %s alone", a.status, a.ids, asked)
	}
}
