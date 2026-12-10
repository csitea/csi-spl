package hub_test

import (
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 182 section 5.2 (SPL-7669): a topic loop's stored row (loop_id set)
// is left out of every read that shows or counts topic messages, for every
// viewer. POST /v1/view/previews and POST /v1/view/ids are such reads: they
// returned a loop row's prompt as an excerpt or a card title, and resolved a
// loop msg_id to its topic. Runs on Memory, and on Postgres under
// SPOOL_TEST_PG_DSN (PRE_PUSH_TIER=full).

const loopSecret = "LOOPSECRET"

// loopRows plants, in rig r's #lobby: a loop row set by setter after
// lobbyTask's starter, and a second topic whose earliest live row is a loop
// row followed by an agent answer.
func loopRows(t *testing.T, r privacyRig, lobbyTask, setter string) (loopMsg store.Message, loopFirst string, answer store.Message) {
	t.Helper()
	now := time.Now().UTC().Truncate(time.Microsecond)
	loopMsg = putRowWith(t, r, lobbyTask, "lobby", setter, "a-001", now.Add(5*time.Second), func(m *store.Message) {
		m.Body = "Loop prompt (background)\n\n" + loopSecret + " internal instruction A"
		m.Kind, m.LoopID, m.IsParent = "task", uuidV4(), 0
	})
	loopFirst = uuidV4()
	putRowWith(t, r, loopFirst, "lobby", setter, "a-001", now.Add(6*time.Second), func(m *store.Message) {
		m.Body = loopSecret + " title B\n" + loopSecret + " internal instruction B"
		m.Kind, m.LoopID = "task", uuidV4()
	})
	answer = putRowWith(t, r, loopFirst, "lobby", "a-001", setter, now.Add(7*time.Second), func(m *store.Message) {
		m.Body = "agent answer"
		m.IsParent = 0
	})
	return loopMsg, loopFirst, answer
}

// assertLoopRowsHidden: as reads neither the loop text nor the loop msg id,
// and the loop-first topic previews from its first non-loop row.
func assertLoopRowsHidden(t *testing.T, r privacyRig, as string, loopMsg store.Message, loopFirst string, answer store.Message) {
	t.Helper()
	code, got, raw := viewPreviews(t, r, as, loopMsg.MsgID, loopFirst, answer.MsgID)
	if code != http.StatusOK {
		t.Fatalf("%s previews: %d %s", as, code, raw)
	}
	if strings.Contains(raw, loopSecret) {
		t.Errorf("LEAK previews: %s reads loop prompt text: %s", as, raw)
	}
	if got[loopMsg.MsgID] != nil {
		t.Errorf("LEAK previews: %s gets a card for the loop row: %v", as, got[loopMsg.MsgID])
	}
	// CONTROL: the topic and its non-loop answer still preview.
	if c := got[loopFirst]; c == nil || c["title"] != "agent answer" {
		t.Errorf("CONTROL: %s: the loop-first topic must preview from its first non-loop row, got %v", as, c)
	}
	if got[answer.MsgID] == nil {
		t.Errorf("CONTROL: %s: the agent answer must preview: %s", as, raw)
	}

	_, ids := viewIDs(t, r, as, loopMsg.MsgID, loopMsg.MsgID[:8], loopFirst, answer.MsgID)
	if ids[loopMsg.MsgID] != nil || ids[loopMsg.MsgID[:8]] != nil {
		t.Errorf("LEAK ids: %s resolves the loop msg id (full or 8-hex) to %v / %v", as, ids[loopMsg.MsgID], ids[loopMsg.MsgID[:8]])
	}
	if ids[loopFirst] == nil || ids[answer.MsgID] == nil {
		t.Errorf("CONTROL: %s: the topic and its answer must resolve: %v", as, ids)
	}
}

// A plain member who did not set the loop (HUM-2), and HUM-1: a loop's
// prompt is read through GET /v1/topics/{task}/loops, never through these.
func TestViewPreviewsAndIDsHideLoopRowsFromMembers(t *testing.T) {
	r := newPrivacyRig(t)
	loopMsg, loopFirst, answer := loopRows(t, r, r.public, "HUM-1")
	for _, as := range []string{"HUM-2", "HUM-1"} {
		assertLoopRowsHidden(t, r, as, loopMsg, loopFirst, answer)
	}
}

// The two reads are in demoAllowed: a demo_user of the demo workspace is
// held to the same rule.
func TestViewPreviewsAndIDsHideLoopRowsFromDemoUser(t *testing.T) {
	e, demo := demoEnv(t)
	// Seat ids come from a sequence shared by every test of the database:
	// the developer writes the rows, the demo_user reads them.
	dev, visitor := seat(t, e, demo, rbac.Developer), seat(t, e, demo, rbac.DemoUser)
	if visitor == dev {
		t.Fatalf("seats: developer %s and demo_user %s must differ", dev, visitor)
	}
	r := privacyRig{e: e, tid: demo, public: uuidV4()}
	putRow(t, e, demo, r.public, "lobby", dev, "a-001", "the public lobby post", time.Now().UTC().Truncate(time.Microsecond))
	loopMsg, loopFirst, answer := loopRows(t, r, r.public, dev)
	assertLoopRowsHidden(t, r, visitor, loopMsg, loopFirst, answer)
}
