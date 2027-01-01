package hub_test

import (
	"context"
	"fmt"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// line stores one line of task from "<id>@<box>" to "<id>@<box>", tagged
// channel ("" = a direct line), i seconds after now.
func (r *viewRig) line(t *testing.T, task, channel, from, to, body string, i int) {
	t.Helper()
	fid, fbox, _ := strings.Cut(from, "@")
	tid, tbox, _ := strings.Cut(to, "@")
	at := time.Now().UTC().Truncate(time.Microsecond).Add(time.Duration(i) * time.Second)
	inner := fmt.Sprintf(`{"v":1,"msg_id":%q,"task_id":%q,"from":%q,"to":%q,"kind":"note","body":%q,"files":[]}`, uuidV4(), task, fid, tid, body)
	m := store.Message{TenantID: r.tid, MsgID: uuidV4(), TaskID: task, Channel: channel, TS: at, FromBox: fbox, FromID: fid,
		ToBox: tbox, ToID: tid, Kind: "note", Body: body, Files: []byte("[]"), Msg: []byte(inner), ReceivedAt: at, ExpiresAt: at.Add(time.Hour),
		Env: []byte(fmt.Sprintf(`{"from_box":%q,"to_box":%q,"channel":%q,"msg":%s,"sig":""}`, fbox, tbox, channel, inner))}
	if _, err := r.e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
}

// lists is agent@b's topic list of channel and member hum's selection by
// frame f: task -> subject, task -> title.
func (r *viewRig) lists(t *testing.T, b *box, agent, channel, hum string, f map[string]any) (map[string]string, map[string]string) {
	t.Helper()
	p, err := agentTopicRig{a: b}.read(t, action.TopicsArgs{As: agent, Channel: channel, Limit: 100})
	if err != nil {
		t.Fatal(err)
	}
	ag, sel := map[string]string{}, map[string]string{}
	for _, x := range p.Topics {
		ag[x["task_id"].(string)], _ = x["subject"].(string)
	}
	a := bulkCall(t, dialMember(t, r.e, r.tid, "x", hum), "topic_selected", f)
	if !a.OK {
		t.Fatalf("select %v as %s: %s", f, hum, a.raw)
	}
	for _, x := range a.Topics {
		sel[x.TaskID] = x.Title
	}
	return ag, sel
}

// Cases A and B of the SPL-10291 brief: both lists follow the topic page,
// read by `*`, by a pattern and by a tick. RED CONTROL: take out the boxes
// lookup (readListRules).
func TestTopicListsFollowTopicPage(t *testing.T) {
	r := newViewRig(t)
	if err := r.e.st.CreateChannel(context.Background(), store.Channel{TenantID: r.tid, ChannelID: "side", Name: "side", CreatedBy: "hub", CreatedAt: time.Now()}); err != nil {
		t.Fatal(err)
	}
	a, b := uuidV4(), uuidV4()
	r.line(t, a, "ops", "CLE-02@box-sh", "ALL-0@box-wui", "numbat opens", 1)
	r.line(t, a, "side", "CLE-01@box-own", "ALL-0@box-wui", "numbat side line", 2)
	r.line(t, b, "", "CLE-01@box-own", "CLE-02@box-sh", "numbat direct", 3)
	r.line(t, b, "ops", "CLE-02@box-sh", "ALL-0@box-wui", "numbat in ops", 4)
	for _, task := range []string{a, b} {
		if code, body := r.get(t, "/v1/view/topics/"+task, r.admin); code != http.StatusNotFound {
			t.Fatalf("the topic page for the admin: %d %s, want 404", code, body)
		}
		for _, f := range []map[string]any{selectFrame([]string{"*"}), selectFrame([]string{"numbat"}), selectFrame(nil, task)} {
			ag, sel := r.lists(t, r.sh, "CLE-02", "ops", r.admin, f)
			if _, ok := ag[r.shTask]; !ok {
				t.Errorf("CONTROL the agent list: %v, want CLE-02's own topic", ag)
			}
			if _, ok := ag[task]; ok {
				t.Errorf("the agent list has %s, whose page is 404", task)
			}
			if _, ok := sel[task]; ok {
				t.Errorf("the selection %v has %s, whose page is 404", f, task)
			}
		}
	}
	if _, own := r.lists(t, r.sh, "CLE-02", "ops", r.owner, selectFrame(nil, a)); own[a] != "numbat opens" {
		t.Errorf("CONTROL the lock owner's selection: %v, want topic A", own)
	}
}

// Cases C and D of the brief: the lobby row of both lists follows the
// topic page. RED CONTROL: take out the lobby rule in listRules.row.
func TestTopicListsLobbyFollowsTopicPage(t *testing.T) {
	for _, d := range []bool{false, true} {
		r := newViewRig(t)
		ctx, now := context.Background(), time.Now()
		for _, s := range [][2]string{{"box-own", "CLE-01"}, {"box-sh", "CLE-02"}} {
			if err := r.e.st.InviteChannelAgent(ctx, r.tid, store.ChannelLobby, s[0], s[1], now); err != nil {
				t.Fatal(err)
			}
		}
		r.line(t, lobby, store.ChannelLobby, "CLE-01@box-own", "ALL-0@box-wui", "bilby plans of the owner", 1)
		if d {
			if err := r.e.st.CreateChannel(ctx, store.Channel{TenantID: r.tid, ChannelID: "priv", Name: "priv", CreatedBy: "hub", CreatedAt: now}); err != nil {
				t.Fatal(err)
			}
			if err := r.e.st.InviteChannelAgent(ctx, r.tid, "priv", "box-sh", "CLE-02", now); err != nil {
				t.Fatal(err)
			}
			r.line(t, lobby, "priv", "CLE-02@box-sh", "ALL-0@box-wui", "bilby private line", 2)
		}
		r.line(t, lobby, store.ChannelLobby, "CLE-02@box-sh", "ALL-0@box-wui", "hello lobby", 3)
		if code, body := r.get(t, "/v1/view/topics/"+lobby, r.admin); code != http.StatusOK {
			t.Fatalf("D=%v: the lobby page for the admin: %d %s", d, code, body)
		}
		ag, sel := r.lists(t, r.sh, "CLE-02", store.ChannelLobby, r.admin, selectFrame([]string{"*"}))
		if s, ok := ag[lobby]; !ok || s != "" {
			t.Errorf("D=%v: CLE-02's lobby row %q (%v), want an empty subject", d, s, ok)
		}
		if s, ok := sel[lobby]; !ok || s != "" {
			t.Errorf("D=%v: the admin's lobby title %q (%v), want an empty title", d, s, ok)
		}
		for _, p := range []string{"bilby", "hello", ".*"} {
			_, sel := r.lists(t, r.sh, "CLE-02", store.ChannelLobby, r.admin, selectFrame([]string{p}))
			if _, ok := sel[lobby]; ok {
				t.Errorf("D=%v: the admin's pattern %q matched %v, want not the lobby", d, p, sel)
			}
		}
		own, osel := r.lists(t, r.own, "CLE-01", store.ChannelLobby, r.owner, selectFrame([]string{"bilby"}))
		if own[lobby] != "bilby plans of the owner" || osel[lobby] != "bilby plans of the owner" {
			t.Errorf("D=%v: CONTROL the locked box %q and the lock owner %q, want the first line", d, own[lobby], osel[lobby])
		}
	}
}
