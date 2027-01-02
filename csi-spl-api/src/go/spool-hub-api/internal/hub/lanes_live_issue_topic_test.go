package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// SPL-10390 (spec 041 section 9): a live lane whose brief's topic is
// archived or gone shows its own issue's live discussion, the newest link
// when it has several; a live brief topic, an issue with no live link and a
// key of another prefix stay as today. Memory, and Postgres under
// SPOOL_TEST_PG_DSN. RED CONTROL (origin/master 96fc6cd438): c-461 and c-462
// named the archived topic, c-463 the gone one.
func TestFleetLanesArchivedTopicShowsLiveIssueLink(t *testing.T) {
	r := newFleetTokensRig(t)
	now := time.Now()
	box := r.opBox.id
	old, gone, live, newer, kept := uid.New(), uid.New(), uid.New(), uid.New(), uid.New()
	lobbyTopic(t, r.e, r.op, old, "## The brief's topic\n\narchived since")
	lobbyTopic(t, r.e, r.op, live, "## Where the issue went\n\nlive")
	lobbyTopic(t, r.e, r.op, newer, "## Where it went next\n\nlive too")
	lobbyTopic(t, r.e, r.op, kept, "## A live brief topic\n\nstays")
	archiveTopic(t, r, r.op, old)
	n := 0
	issue := func(discs ...string) { // SPL-<n>, linked to discs in that order
		t.Helper()
		n++
		if code, out := call(t, r.e, r.op, http.MethodPost, "/v1/issues", r.admin, map[string]any{"title": "lane work", "discussions": discs[:1]}); code != http.StatusCreated {
			t.Fatalf("issue on %v: %d %v", discs, code, out)
		}
		for _, d := range discs[1:] {
			if code, out := call(t, r.e, r.op, http.MethodPost, "/v1/issues/SPL-"+strconv.Itoa(n)+"/discussions", r.admin, map[string]any{"discussion": d}); code >= 300 {
				t.Fatalf("link %s: %d %v", d, code, out)
			}
		}
	}
	issue(old, live)        // SPL-1: one live link
	issue(old, live, newer) // SPL-2: two live links, newer is the newest
	issue(old)              // SPL-3: no live link
	laneAt(t, r, "c-461", box, old, "SPL-1", now.Add(-1*time.Minute))
	laneAt(t, r, "c-462", box, old, "SPL-2", now.Add(-2*time.Minute))
	laneAt(t, r, "c-463", box, gone, "SPL-1", now.Add(-3*time.Minute))
	laneAt(t, r, "c-464", box, old, "SPL-3", now.Add(-4*time.Minute))
	laneAt(t, r, "c-465", box, kept, "SPL-1", now.Add(-5*time.Minute))
	laneAt(t, r, "c-466", box, old, "OPS-1", now.Add(-6*time.Minute))

	rows := laneRegRows(t, r)
	for _, c := range []struct{ agent, topic, title string }{
		{"c-461", live, "Where the issue went"},
		{"c-462", newer, "Where it went next"},
		{"c-463", live, "Where the issue went"},
		{"c-464", old, "The brief's topic"},   // no live link: as today
		{"c-465", kept, "A live brief topic"}, // a live brief topic stays
		{"c-466", old, "The brief's topic"},   // another prefix's key: as today
	} {
		if l := rows[c.agent]; l.TopicID != c.topic || l.TopicTitle != c.title {
			t.Errorf("%s: topic %s %q, want %s %q", c.agent, l.TopicID, l.TopicTitle, c.topic, c.title)
		}
	}
}

// SPL-10390 W1 (spec 041 section 9): the swap asks the reader's door. An
// operator admin who is no member of a private channel never gets its live
// discussion (no id, title or channel anywhere in the answer): an older open
// link instead, or with only the private link the row as it was. The member
// gets the private one. Another workspace's admin: 403. Memory, and Postgres
// under SPOOL_TEST_PG_DSN. RED CONTROL: a door that always answers yes
// (may[x.TaskID] = true in laneLiveIssueTopics) fails the barred reader only.
func TestFleetLanesLiveIssueLinkPrivateDoor(t *testing.T) {
	r := newFleetTokensRig(t)
	ctx, now := context.Background(), time.Now().UTC().Truncate(time.Microsecond)
	box, ch, mem := r.opBox.id, "priv-"+newTenantID(""), seat(t, r.e, r.op, rbac.Admin)
	if err := r.e.st.CreateChannel(ctx, store.Channel{TenantID: r.op, ChannelID: ch, Name: ch, CreatedBy: mem, CreatedAt: now}); err != nil {
		t.Fatal(err)
	}
	if err := r.e.st.AddChannelHumans(ctx, r.op, ch, []string{mem}, mem, now); err != nil {
		t.Fatal(err)
	}
	old, gone, open, priv1, priv2 := uid.New(), uid.New(), uid.New(), uid.New(), uid.New()
	lobbyTopic(t, r.e, r.op, old, "## The brief's topic\n\narchived since")
	lobbyTopic(t, r.e, r.op, open, "## The open link\n\nlive")
	for _, p := range [][2]string{{priv1, "Hidden newest"}, {priv2, "Hidden only"}} { // opening cards in ch
		m := store.Message{TenantID: r.op, MsgID: p[0], TaskID: p[0], Channel: ch, TS: now, FromBox: "box-wui", FromID: mem,
			ToBox: "box-wui", ToID: "ALL-0", Kind: "note", Body: "## " + p[1] + "\n\nmembers only", Files: []byte(`[]`),
			Msg: []byte(`{"v":1}`), EnvSig: "sig", Env: []byte(`{"env":1}`), ReceivedAt: now, ExpiresAt: now.Add(24 * time.Hour), IsParent: 1}
		if _, err := r.e.st.InsertMessage(ctx, m); err != nil {
			t.Fatal(err)
		}
	}
	archiveTopic(t, r, r.op, old)
	for n, discs := range [][]string{{old, open, priv1}, {old, priv2}} { // SPL-1: private newest, open older; SPL-2: private only
		if code, out := call(t, r.e, r.op, http.MethodPost, "/v1/issues", mem, map[string]any{"title": "lane work", "discussions": discs[:1]}); code != http.StatusCreated {
			t.Fatalf("issue %d: %d %v", n+1, code, out)
		}
		for _, d := range discs[1:] {
			if code, out := call(t, r.e, r.op, http.MethodPost, "/v1/issues/SPL-"+strconv.Itoa(n+1)+"/discussions", mem, map[string]any{"discussion": d}); code >= 300 {
				t.Fatalf("link %s: %d %v", d, code, out)
			}
		}
	}
	laneAt(t, r, "c-471", box, old, "SPL-1", now.Add(-1*time.Minute))
	laneAt(t, r, "c-472", box, gone, "SPL-1", now.Add(-2*time.Minute))
	laneAt(t, r, "c-473", box, old, "SPL-2", now.Add(-3*time.Minute))
	laneAt(t, r, "c-474", box, gone, "SPL-2", now.Add(-4*time.Minute))

	for _, c := range []struct {
		who, hum string
		want     map[string]string // agent -> topic id
	}{
		{"barred", r.admin, map[string]string{"c-471": open, "c-472": open, "c-473": old, "c-474": gone}},
		{"member", mem, map[string]string{"c-471": priv1, "c-472": priv1, "c-473": priv2, "c-474": priv2}},
	} {
		code, body := call(t, r.e, r.op, http.MethodGet, fleetLanesPath, c.hum, nil)
		raw, _ := json.Marshal(body)
		var v struct{ Lanes []laneRegRow }
		if code != http.StatusOK || json.Unmarshal(raw, &v) != nil {
			t.Fatalf("%s: GET %s: %d %s", c.who, fleetLanesPath, code, raw)
		}
		rows := map[string]laneRegRow{}
		for _, l := range v.Lanes {
			if r.ws[l.Workspace] {
				rows[l.AgentID] = l
			}
		}
		for agent, topic := range c.want {
			if rows[agent].TopicID != topic {
				t.Errorf("%s %s: topic %s %q, want %s", c.who, agent, rows[agent].TopicID, rows[agent].TopicTitle, topic)
			}
		}
		for _, secret := range []string{priv1, priv2, "Hidden newest", "Hidden only", ch} {
			if in := strings.Contains(string(raw), secret); in != (c.who == "member") {
				t.Errorf("%s: %q in the answer: %t", c.who, secret, in)
			}
		}
	}
	if code, body := call(t, r.e, r.other, http.MethodGet, fleetLanesPath, r.otherA, nil); code != http.StatusForbidden {
		t.Errorf("another workspace's admin: %d %v, want 403", code, body)
	}
}
