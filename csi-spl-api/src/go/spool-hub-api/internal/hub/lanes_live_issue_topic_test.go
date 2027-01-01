package hub_test

import (
	"net/http"
	"strconv"
	"testing"
	"time"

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
