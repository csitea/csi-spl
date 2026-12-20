package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"slices"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 153 3.31 (SPL-6817; owner HUM-10, t1 e3ea5f2a, msgs 8d7bc6e7,
// be086799, 0e6807c8, 3d965dcf): the Lanes tab is the one view of the
// queue. Each queued row of GET /v1/operator/fleet-lanes carries its ask,
// the position the queue's own route gives it (one ordering: the store's
// askPositions), the ask's prio and source, its own issue key, and whether
// the reader may set its discussion's priority, else why not. Memory, and
// Postgres under SPOOL_TEST_PG_DSN.
// RED CONTROL (base bcce387c8): no row carries ask_id or position, so C156
// finds no queued row by ask and fails; C157 reads the issue prio; C158
// finds no prio_set.

type queuedLanesView struct {
	Lanes []queuedLaneRow `json:"lanes"`
}

type queuedLaneRow = struct {
	State          string `json:"state"`
	AskID          string `json:"ask_id"`
	Position       int    `json:"position"`
	QueueLen       int    `json:"queue_len"`
	Class          string `json:"class"`
	Discussion     string `json:"discussion"`
	Priority       int    `json:"priority"`
	PrioritySource string `json:"priority_source"`
	PrioSet        bool   `json:"prio_set"`
	PrioLock       string `json:"prio_lock"`
	PrioVia        string `json:"prio_via"`
}

// queuedRowOf is the row of ask id; ok false = not sent.
func queuedRowOf(v queuedLanesView, id string) (queuedLaneRow, bool) {
	for _, l := range v.Lanes {
		if l.AskID == id {
			return l, true
		}
	}
	return queuedLaneRow{}, false
}

func getQueuedLanes(t *testing.T, r *orderRig, as string) queuedLanesView {
	t.Helper()
	code, body := call(t, r.e, r.op, http.MethodGet, fleetLanesPath, as, nil)
	if code != http.StatusOK {
		t.Fatalf("GET %s as %s: %d %v", fleetLanesPath, as, code, body)
	}
	raw, _ := json.Marshal(body)
	var v queuedLanesView
	if err := json.Unmarshal(raw, &v); err != nil {
		t.Fatal(err)
	}
	return v
}

// positions is each queued row's "<ask> <n>/<len>" in the order sent.
func (v queuedLanesView) positions() []string {
	out := []string{}
	for _, l := range v.Lanes {
		if l.State == "queued" {
			out = append(out, short8(l.AskID)+" "+itoa(l.Position)+"/"+itoa(l.QueueLen))
		}
	}
	return out
}

func queuePositions(v queueView) []string {
	out := []string{}
	for _, row := range v.Rows {
		if row.State == "queued" {
			out = append(out, short8(row.AskID)+" "+itoa(row.Position)+"/"+itoa(v.Total))
		}
	}
	return out
}

// short8 is an ask id's first 8 characters, the id as sent when shorter.
func short8(id string) string { return id[:min(8, len(id))] }

func itoa(n int) string { b, _ := json.Marshal(n); return string(b) }

// queuedSeed is four queued orch asks: a bug on no discussion, two features
// on two operator topics, a feature on a uuid that is no operator topic.
type queuedSeed struct {
	r                    *orderRig
	bug, featA, featB, x string
	discA, discB, far    string
}

func newQueuedSeed(t *testing.T) queuedSeed {
	r := newOrderRig(t)
	q := queuedSeed{r: r, discA: uid.New(), discB: uid.New(), far: uid.New()}
	lobbyTopic(t, r.e, r.op, q.discA, "## Topic A\n\nfirst")
	lobbyTopic(t, r.e, r.op, q.discB, "## Topic B\n\nsecond")
	q.bug = r.queue(t, "bug", "")
	q.featA = r.queue(t, "feature", q.discA)
	q.featB = r.queue(t, "feature", q.discB)
	q.x = r.queue(t, "feature", q.far)
	return q
}

// C156: the lanes route lists the queued asks in the queue route's order,
// each at the queue route's n/total. C159: its discussion and class.
func TestLanesQueuedPositionsEqualQueue(t *testing.T) {
	q := newQueuedSeed(t)
	lanes, queue := getQueuedLanes(t, q.r, q.r.admin).positions(), queuePositions(getQueue(t, q.r, ""))
	if len(lanes) != 4 || !slices.Equal(lanes, queue) {
		t.Fatalf("C156 lanes route %v, queue route %v: want the same four", lanes, queue)
	}
	for _, l := range getQueuedLanes(t, q.r, q.r.admin).Lanes {
		if l.AskID == q.featA && (l.Discussion != q.discA || l.Class != "feature") {
			t.Errorf("C159 the ask's discussion and class: %+v", l)
		}
	}
}

// C157: a discussion's priority set through PUT /v1/topics/{id}/priority
// moves its row: the lanes route shows the new prio, source discussion, the
// new position, still equal to the queue route's.
func TestLanesQueuedPrioMovesPosition(t *testing.T) {
	q := newQueuedSeed(t)
	if l, ok := queuedRowOf(getQueuedLanes(t, q.r, q.r.admin), q.featB); !ok || l.Position != 3 || l.Priority != 3 || l.PrioritySource != store.AskPrioDefault {
		t.Fatalf("C157 before: %+v (found %v), want 3/4 at the default 3", l, ok)
	}
	if code, out := putPriority(t, q.r.e, q.r.op, q.discB, q.r.admin, map[string]any{"priority": 1}); code != http.StatusOK {
		t.Fatalf("PUT priority: %d %v", code, out)
	}
	after := getQueuedLanes(t, q.r, q.r.admin)
	if l, ok := queuedRowOf(after, q.featB); !ok || l.Position != 1 || l.Priority != 1 || l.PrioritySource != store.AskPrioDiscussion {
		t.Errorf("C157 after: %+v (found %v), want 1/4 at 1 from its discussion", l, ok)
	}
	if lanes, queue := after.positions(), queuePositions(getQueue(t, q.r, "")); !slices.Equal(lanes, queue) {
		t.Errorf("C157 lanes route %v, queue route %v", lanes, queue)
	}
}

// C158: who sees the control. The operator admin: on the two rows whose
// discussion is an operator topic, and (SPL-8677) on the topic elsewhere,
// whose control writes the ask's own priority (prio_via ask); no
// discussion stays read only with its reason. A product owner under the
// "admins" archive policy: not_allowed, as the PUT itself answers 403, and
// the topic elsewhere keeps its lock.
func TestLanesQueuedPrioSettable(t *testing.T) {
	q := newQueuedSeed(t)
	want := map[string]string{q.bug: "no_discussion", q.featA: "", q.featB: "", q.x: ""}
	seen := 0
	for _, l := range getQueuedLanes(t, q.r, q.r.admin).Lanes {
		w, ok := want[l.AskID]
		if ok {
			seen++
		}
		if ok && (l.PrioLock != w || l.PrioSet != (w == "")) {
			t.Errorf("C158 admin %s: set %v lock %q, want lock %q", short8(l.AskID), l.PrioSet, l.PrioLock, w)
		}
	}
	if seen != len(want) {
		t.Errorf("C158 admin: %d of the %d queued asks by ask_id", seen, len(want))
	}
	po := seat(t, q.r.e, q.r.op, rbac.ProductOwner)
	p := store.ArchivePolicyAdmins
	if err := q.r.e.st.(store.TenantSettings).SetTenantConfig(context.Background(), q.r.op, store.TenantConfigPatch{TopicArchivePolicy: &p}); err != nil {
		t.Fatal(err)
	}
	if l, ok := queuedRowOf(getQueuedLanes(t, q.r, po), q.featA); !ok || l.PrioSet || l.PrioLock != "not_allowed" {
		t.Errorf("C158 product owner: %+v (found %v), want not_allowed", l, ok)
	}
	if l, ok := queuedRowOf(getQueuedLanes(t, q.r, po), q.x); !ok || l.PrioSet || l.PrioLock != "other_workspace" {
		t.Errorf("C158 product owner, topic elsewhere: %+v (found %v), want other_workspace", l, ok)
	}
	if code, _ := putPriority(t, q.r.e, q.r.op, q.discA, po, map[string]any{"priority": 1}); code == http.StatusOK {
		t.Errorf("C158 the PUT let the product owner set it: the flag would lie")
	}
}
