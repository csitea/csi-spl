package hub_test

// SPL-10291: mail between two agents (a direct message whose two ends are
// agents, search.Relay) follows the per-message read rule (rdb 0028): a
// person, whatever the role, gets none of it by the ways in tested here: a
// link, a list, a search, a file, a live socket, a PDF, an issue's history.
//
// Other views show the text of such a mail by design. Tested here:
//   - sent on the topic of a channel, it is a post of that channel;
//   - a mail that accepts a result is a line of the Flow (spec 130 3.1);
//   - a blocker nobody answers becomes an issue, which quotes it.

import (
	"context"
	"fmt"
	"net/http"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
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

// rowText is every row of a view's list key as one string.
func rowText(t *testing.T, e *env, tid, path, as, key string) string {
	t.Helper()
	code, out := call(t, e, tid, http.MethodGet, path, as, nil)
	rows, ok := out[key].([]any)
	if code != http.StatusOK || !ok {
		t.Fatalf("GET %s: %d %v", path, code, out)
	}
	return fmt.Sprint(rows...)
}

// An issue's history follows the same read rule as the messages: a mail
// between two agents on the issue's own topic is absent, before and after the
// issue's first comment. CONTROL: the comments of people, a post in the
// issue's channel and an agent's message to the reader stay.
func TestAgentMailIsNotInAnIssuesHistory(t *testing.T) {
	eachRole(t, func(t *testing.T, r agentMailRig) {
		now, task := time.Now().UTC().Truncate(time.Second), uuidV4()
		is, err := r.e.st.(store.Issues).CreateIssue(context.Background(), store.Issue{TenantID: r.tid, Title: "made-up issue",
			TaskID: task, CreatedBy: "HUM-1", Discussions: []string{uuidV4()}}, now.Add(-time.Minute))
		if err != nil {
			t.Fatal(err)
		}
		path := "/v1/view/issues/" + is.Key() + "/history"
		boxMail(t, agentBox(t, r), task, "c-902", "box-b", "zebrafence mail on an issue")
		if got := rowText(t, r.e, r.tid, path, "HUM-1", "events"); strings.Contains(got, "zebrafence") || !strings.Contains(got, "created") {
			t.Errorf("history before the first comment: %s", got)
		}
		putRow(t, r.e, r.tid, task, store.ChannelIssues, "HUM-2", "ALL-0", "comment of a person", now)
		putRow(t, r.e, r.tid, task, store.ChannelIssues, "c-901", "ALL-0", "comment of an agent", now)
		putRow(t, r.e, r.tid, task, "", "c-901", "HUM-1", "question to the reader", now)
		putRow(t, r.e, r.tid, task, "", "c-901", "HUM-2", "zebrafence question to another", now)
		got := rowText(t, r.e, r.tid, path, "HUM-1", "events")
		for _, want := range []string{"created", "comment of a person", "comment of an agent", "question to the reader"} {
			if !strings.Contains(got, want) {
				t.Errorf("history lacks %q: %s", want, got)
			}
		}
		if strings.Contains(got, "zebrafence") {
			t.Errorf("history holds a message HUM-1 may not read: %s", got)
		}
	})
}

// DECIDED (spec 130 section 3.1): an agent's Flow shows a mail that accepts a
// result. CONTROL: a plain mail between the same agents is not in it.
func TestAgentMailThatAcceptsAResultIsInTheFlow(t *testing.T) {
	r := newAgentMailRig(t, rbac.Developer)
	a := agentBox(t, r)
	if _, err := action.SendCtx(context.Background(), a.cfg, action.SendArgs{From: "c-901", To: "c-902", ToBox: "box-b",
		TaskID: r.pure, Kind: "result", Body: "accepting mail", Accepts: r.naming, Hub: a.c}); err != nil {
		t.Fatal(err)
	}
	boxMail(t, a, r.pure, "c-902", "box-b", "plain mail")
	for _, role := range []string{rbac.Developer, rbac.Admin, rbac.BizOwner} {
		got := rowText(t, r.e, r.tid, "/v1/view/flow?member=c-902@box-b", seat(t, r.e, r.tid, role), "events")
		if !strings.Contains(got, "accepting mail") || strings.Contains(got, "plain mail") {
			t.Errorf("%s reads the Flow of c-902: %s, want the accepting mail alone", role, got)
		}
	}
}

// DECIDED: a blocker mail between two agents that nobody answers becomes an
// issue, which quotes it to every member. CONTROL: its topic stays closed.
func TestAgentBlockerMailBecomesAnIssueThatQuotesIt(t *testing.T) {
	r := newBlockerRig(t)
	ctx, task := context.Background(), uuidV4()
	if err := r.e.st.SetRoster(ctx, r.tid, "box-a", []string{"c-123", "c-124"}, time.Now()); err != nil {
		t.Fatal(err)
	}
	if _, err := r.e.st.InsertMessage(ctx, store.Message{TenantID: r.tid, MsgID: uuidV4(), TaskID: task, TS: r.base,
		FromBox: "box-a", FromID: "c-124", ToBox: "box-a", ToID: "c-123", Kind: "blocker", Body: "zebrafence made-up blocker",
		Files: []byte(`[]`), Msg: []byte(`{"v":1}`), EnvSig: "s", Env: []byte(`{"env":1}`),
		ReceivedAt: r.base, ExpiresAt: r.base.Add(720 * time.Hour)}); err != nil {
		t.Fatal(err)
	}
	r.sweep(5 * time.Minute)
	quoted := false
	for _, i := range r.blockerIssues(t, r.tid) {
		_, out := call(t, r.e, r.tid, http.MethodGet, "/v1/view/issues/"+i.Key(), r.bystand, nil)
		quoted = quoted || strings.Contains(fmt.Sprint(out), "zebrafence made-up blocker")
	}
	if !quoted {
		t.Error("no issue quotes the unanswered blocker")
	}
	if code, _ := readTopic(t, r.e, r.tid, task, r.bystand); code != http.StatusNotFound {
		t.Errorf("CONTROL: the blocker's own topic: %d, want 404", code)
	}
}
