package hub_test

import (
	"context"
	"net/http"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// send is agent's line on b, tagged channel ("" = a direct line), in task.
func (r *viewRig) send(t *testing.T, b *box, agent, toBox, to, channel, task, body string) {
	t.Helper()
	ctx := context.Background()
	cli, err := b.c.Dial(ctx, wire.RoleCLI)
	if err != nil {
		t.Fatal(err)
	}
	defer closeWait(cli)
	m := chanMsg(task, to, "note", body)
	m.From = agent
	if _, err := cli.Send(ctx, signedIn(t, b, toBox, channel, "", m)); err != nil {
		t.Fatalf("%s in %q: %v", agent, channel, err)
	}
}

// agentSubjects is CLE-02's topic list of channel on box-sh: task -> subject.
func (r *viewRig) agentSubjects(t *testing.T, channel string) map[string]string {
	t.Helper()
	p, err := agentTopicRig{a: r.sh}.read(t, action.TopicsArgs{As: "CLE-02", Channel: channel, Limit: 100})
	if err != nil {
		t.Fatal(err)
	}
	out := map[string]string{}
	for _, x := range p.Topics {
		out[x["task_id"].(string)], _ = x["subject"].(string)
	}
	return out
}

// selectTitles is hum's `*` and pattern selection: task -> title.
func (r *viewRig) selectTitles(t *testing.T, hum string, patterns ...string) map[string]string {
	t.Helper()
	a := bulkCall(t, dialMember(t, r.e, r.tid, "x", hum), "topic_selected", selectFrame(patterns))
	if !a.OK {
		t.Fatalf("select %q as %s: %s", patterns, hum, a.raw)
	}
	out := map[string]string{}
	for _, x := range a.Topics {
		out[x.TaskID] = x.Title
	}
	return out
}

// Both lists follow the topic page when a topic's lines sit in another
// channel or a direct line than the list reads. Memory, and Postgres under
// SPOOL_TEST_PG_DSN. RED CONTROL: read no boxes in readListLock.
func TestTopicListsFollowTopicPage(t *testing.T) {
	r := newViewRig(t)
	ctx, now := context.Background(), time.Now()
	if err := r.e.st.CreateChannel(ctx, store.Channel{TenantID: r.tid, ChannelID: "side", Name: "side", CreatedBy: "hub", CreatedAt: now}); err != nil {
		t.Fatal(err)
	}
	if err := r.e.st.InviteChannelAgent(ctx, r.tid, "side", "box-own", "CLE-01", now); err != nil {
		t.Fatal(err)
	}
	a, b := uuidV4(), uuidV4()
	r.send(t, r.sh, "CLE-02", hub.WUIBox, "ALL-0", "ops", a, "numbat opens")
	r.send(t, r.own, "CLE-01", hub.WUIBox, "ALL-0", "side", a, "numbat side line")
	r.send(t, r.own, "CLE-01", "box-sh", "CLE-02", "", b, "numbat direct")
	r.send(t, r.sh, "CLE-02", hub.WUIBox, "ALL-0", "ops", b, "numbat in ops")
	for _, task := range []string{a, b} {
		if code, body := r.get(t, "/v1/view/topics/"+task, r.admin); code != http.StatusNotFound {
			t.Fatalf("the topic page for the admin: %d %s, want 404", code, body)
		}
	}
	ag, adm, own := r.agentSubjects(t, "ops"), r.selectTitles(t, r.admin, "*"), r.selectTitles(t, r.owner, "numbat")
	for name, got := range map[string]map[string]string{"agent list": ag, "admin selection": adm} {
		if _, ok := got[r.shTask]; !ok {
			t.Errorf("CONTROL %s: %v, want CLE-02's own topic", name, got)
		}
		for _, task := range []string{a, b} {
			if _, ok := got[task]; ok {
				t.Errorf("%s has %s, which the topic page hides", name, task)
			}
		}
	}
	if _, okA := own[a]; !okA {
		t.Errorf("CONTROL the lock owner's selection: %v, want topic A", own)
	}
}

// The lobby stays in both lists; its subject is the first line the page
// shows the reader, and a pattern matches only that. RED CONTROL: drop the
// lobby line in listLock.keep or listLock.firstLine.
func TestTopicListsLobbyFollowsTopicPage(t *testing.T) {
	r := newViewRig(t)
	ctx, now := context.Background(), time.Now()
	for _, s := range [][2]string{{"box-own", "CLE-01"}, {"box-sh", "CLE-02"}} {
		if err := r.e.st.InviteChannelAgent(ctx, r.tid, store.ChannelLobby, s[0], s[1], now); err != nil {
			t.Fatal(err)
		}
	}
	r.send(t, r.own, "CLE-01", hub.WUIBox, "ALL-0", store.ChannelLobby, lobby, "bilby plans of the owner")
	r.send(t, r.sh, "CLE-02", hub.WUIBox, "ALL-0", store.ChannelLobby, lobby, "hello lobby")
	if got := r.agentSubjects(t, store.ChannelLobby)[lobby]; got != "hello lobby" {
		t.Errorf("CLE-02's lobby subject = %q, want %q", got, "hello lobby")
	}
	if got, ok := r.selectTitles(t, r.admin, "*")[lobby]; !ok || got != "hello lobby" {
		t.Errorf("the admin's lobby title = %q (%v), want %q", got, ok, "hello lobby")
	}
	if got := r.selectTitles(t, r.admin, "bilby"); len(got) != 0 {
		t.Errorf("the admin's bilby pattern matched %v, want nothing", got)
	}
	if got := r.selectTitles(t, r.owner, "bilby")[lobby]; !strings.HasPrefix(got, "bilby") {
		t.Errorf("CONTROL the lock owner's lobby title = %q, want the first line", got)
	}
	if !slices.Contains([]string{"hello lobby"}, r.selectTitles(t, r.admin, "hello")[lobby]) {
		t.Errorf("the admin's hello pattern misses the lobby")
	}
}
