package hub_test

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 153 section 3.14 (SPL-4727; owner HUM-10, t1 0d0bc34c, msgs 136f2e49
// and c78812f2): every lane row carries its prio, the highest among its
// issues, read in the one issue read the view already makes. Memory, and
// Postgres under SPOOL_TEST_PG_DSN (PRE_PUSH_TIER=full).

// laneIssueReads counts the store's FleetLaneIssues calls: the lanes views'
// one read of issue status and prio.
type laneIssueReads struct{ n atomic.Int64 }

type countingMemory struct {
	*store.Memory
	c *laneIssueReads
}

func (m countingMemory) FleetLaneIssues(ctx context.Context, tenant string, topics []string, numbers []int) (map[string][]int, map[int]store.FleetLaneIssue, error) {
	m.c.n.Add(1)
	return m.Memory.FleetLaneIssues(ctx, tenant, topics, numbers)
}

type countingPostgres struct {
	*store.Postgres
	c *laneIssueReads
}

func (p countingPostgres) FleetLaneIssues(ctx context.Context, tenant string, topics []string, numbers []int) (map[string][]int, map[int]store.FleetLaneIssue, error) {
	p.c.n.Add(1)
	return p.Postgres.FleetLaneIssues(ctx, tenant, topics, numbers)
}

// countLaneIssueReads wraps the hub's store (the rig seeds through the
// unwrapped one) so every FleetLaneIssues call is counted.
func countLaneIssueReads(c *laneIssueReads) func(*hub.Options) {
	return func(o *hub.Options) {
		switch st := o.Store.(type) {
		case *store.Memory:
			o.Store = countingMemory{st, c}
		case *store.Postgres:
			o.Store = countingPostgres{st, c}
		}
	}
}

type prioLane struct {
	AgentID   string `json:"agent_id"`
	Workspace string `json:"workspace"`
	Priority  int    `json:"priority"`
	Source    string `json:"priority_source"`
	Issues    []struct {
		Key      string `json:"key"`
		Priority int    `json:"priority"`
	} `json:"issues"`
}

// prioLanes is one GET of path in tid as hum: each lane of the rig's own
// workspaces (ws) by agent id (on a shared Postgres the operator view also
// lists other tests' workspaces, 3.17).
func prioLanes(t *testing.T, e *env, ws map[string]bool, tid, path, hum string) map[string]prioLane {
	t.Helper()
	code, body := call(t, e, tid, http.MethodGet, path, hum, nil)
	if code != http.StatusOK {
		t.Fatalf("GET %s: %d %v", path, code, body)
	}
	raw, _ := json.Marshal(body["lanes"])
	var rows []prioLane
	if err := json.Unmarshal(raw, &rows); err != nil {
		t.Fatal(err)
	}
	out := map[string]prioLane{}
	for _, l := range rows {
		if ws[l.Workspace] {
			out[l.AgentID] = l
		}
	}
	return out
}

// issueWithPrio files an issue in tid at prio, linking disc; its key.
func issueWithPrio(t *testing.T, e *env, tid, hum, title, disc string, prio int) string {
	t.Helper()
	code, out := call(t, e, tid, http.MethodPost, "/v1/issues", hum, map[string]any{"title": title, "priority": prio, "discussions": []string{disc}})
	if code != http.StatusCreated {
		t.Fatalf("issue %s: %d %v", title, code, out)
	}
	return fmt.Sprint(issueOf(t, out)["key"])
}

// prioOf is one lane's prio and its issues as "KEY prio" words.
func prioOf(t *testing.T, ls map[string]prioLane, agent string) (int, string) {
	t.Helper()
	l, ok := ls[agent]
	if !ok {
		t.Errorf("lane %s absent", agent)
		return 0, ""
	}
	words := []string{}
	for _, i := range l.Issues {
		words = append(words, fmt.Sprintf("%s %d", i.Key, i.Priority))
	}
	return l.Priority, strings.Join(words, ",")
}

// C61: the operator route sends each issue's prio and the lane's prio, its
// own issue's (3.39: the issues its topic links are not its work, so they
// neither show nor count); a lane with no issue, or only a key of another
// prefix, sends the owner's default 3 (3.14 addendum, owner t1 af921177 msg
// 62051f1a). RED CONTROL (master dd281db78): no lane and no issue carried a
// priority (every value 0); (3.3 rule, 0ed2312ec3) c-615 sent 3, its
// topic's k1 counting, and c-612 listed k1 and k3.
func TestFleetLanesPrio(t *testing.T) {
	r := newFleetTokensRig(t)
	now := time.Now()
	box := r.opBox.id
	talk := uid.New()
	lobbyTopic(t, r.e, r.op, talk, "## Prio column\n\nrow")
	k1 := issueWithPrio(t, r.e, r.op, r.admin, "three", talk, 3)
	k2 := issueWithPrio(t, r.e, r.op, r.admin, "one", store.IssueDiscussionDefault(r.op), 1)
	k3 := issueWithPrio(t, r.e, r.op, r.admin, "four", talk, 4)

	laneAt(t, r, "c-611", box, talk, k2, now.Add(-1*time.Minute)) // topic 3 and 4, own key 1
	laneAt(t, r, "c-612", box, talk, "", now.Add(-2*time.Minute)) // topic 3 and 4, a key no issue has
	laneAt(t, r, "c-615", box, talk, k3, now.Add(-5*time.Minute)) // topic 3 and 4, own key 4
	laneAt(t, r, "c-613", box, "", "", now.Add(-3*time.Minute))   // a key no issue has
	laneAt(t, r, "c-614", box, "", "OPS-7", now.Add(-4*time.Minute))

	ls := prioLanes(t, r.e, r.ws, r.op, fleetLanesPath, r.admin)
	if p, is := prioOf(t, ls, "c-611"); p != 1 || is != k2+" 1" {
		t.Errorf("C61 c-611: prio %d, issues %q; want 1 and %s 1", p, is, k2)
	}
	if p, is := prioOf(t, ls, "c-612"); p != 3 || is != noSuchIssue+" 0" || ls["c-612"].Source != "owner_default" {
		t.Errorf("C61 c-612: prio %d %q, issues %q; want 3 owner_default and the key alone", p, ls["c-612"].Source, is)
	}
	if p, is := prioOf(t, ls, "c-615"); p != 4 || is != k3+" 4" {
		t.Errorf("C61 c-615: prio %d, issues %q; want 4 and %s 4, its topic's %s 3 not its work", p, is, k3, k1)
	}
	if p, _ := prioOf(t, ls, "c-613"); p != 3 || ls["c-613"].Source != "owner_default" {
		t.Errorf("C61 no issue: prio %d %q, want 3 owner_default", p, ls["c-613"].Source)
	}
	if p, is := prioOf(t, ls, "c-614"); p != 3 || is != "OPS-7 0" {
		t.Errorf("C61 another prefix: prio %d, issues %q; want 3 and OPS-7 with none", p, is)
	}
}

// issueSetStatus moves issue key in tid to status, as hum.
func issueSetStatus(t *testing.T, e *env, tid, hum, key, status string) {
	t.Helper()
	if code, out := call(t, e, tid, http.MethodPatch, "/v1/issues/"+key, hum, map[string]any{"status": status}); code != http.StatusOK {
		t.Fatalf("issue %s -> %s: %d %v", key, status, code, out)
	}
}

// C61c: no row is without a prio (spec 153 3.14 addendum; owner HUM-10, t1
// af921177, msgs 0618e746, 62051f1a and 0b61a92a). A role seat sends 1
// (role) whatever its issues; a lane whose topic's issue is archived diss,
// a lane with no issue and a lane whose own issue is done send 3
// (owner_default); a lane owning a live prio-2 issue sends 2 (issue). RED
// CONTROL (master ce035a6cc): the role seat, the archived diss
// lane and the no-issue lane each sent no priority (0, ""), and the
// prio-2 lane sent 1, its done issue counting.
func TestFleetLanesPrioNeverAbsent(t *testing.T) {
	r := newFleetTokensRig(t)
	now := time.Now()
	box := r.opBox.id
	gone, live, seat := uid.New(), uid.New(), uid.New()
	for _, tp := range []string{gone, live, seat} {
		lobbyTopic(t, r.e, r.op, tp, "## Prio never absent\n\nrow")
	}
	kg := issueWithPrio(t, r.e, r.op, r.admin, "gone", gone, 4)
	issueSetStatus(t, r.e, r.op, r.admin, kg, "diss")
	if code, out := call(t, r.e, r.op, http.MethodPost, "/v1/issues/"+kg+"/archive", r.admin, nil); code != http.StatusOK {
		t.Fatalf("archive %s: %d %v", kg, code, out)
	}
	k2 := issueWithPrio(t, r.e, r.op, r.admin, "two", live, 2)
	kd := issueWithPrio(t, r.e, r.op, r.admin, "done one", live, 1)
	issueSetStatus(t, r.e, r.op, r.admin, kd, "done")
	issueWithPrio(t, r.e, r.op, r.admin, "seat five", seat, 5)

	laneAt(t, r, "c-002", box, seat, "", now.Add(-1*time.Minute))
	laneAt(t, r, "c-631", box, gone, "", now.Add(-2*time.Minute))
	laneAt(t, r, "c-632", box, "", "", now.Add(-3*time.Minute))
	laneAt(t, r, "c-633", box, live, k2, now.Add(-4*time.Minute))
	laneAt(t, r, "c-634", box, live, kd, now.Add(-5*time.Minute))

	ls := prioLanes(t, r.e, r.ws, r.op, fleetLanesPath, r.admin)
	for _, c := range []struct {
		agent, what string
		prio        int
		src         string
	}{
		{"c-002", "role seat", 1, "role"},
		{"c-631", "only an archived diss issue", 3, "owner_default"},
		{"c-632", "no issue", 3, "owner_default"},
		{"c-633", "a live prio-2 issue", 2, "issue"},
		{"c-634", "a done prio-1 issue", 3, "owner_default"},
	} {
		if p, _ := prioOf(t, ls, c.agent); p != c.prio || ls[c.agent].Source != c.src {
			t.Errorf("C61c %s (%s): prio %d %q, want %d %q", c.agent, c.what, p, ls[c.agent].Source, c.prio, c.src)
		}
	}
}

// C61b: the workspace route sends the lane's prio, and w1's issues on its
// topic are not the operator lane's work (3.39): c-621, no own key, lists
// none and sends 3 owner_default; c-622, its own operator key at prio 1,
// sends 1 there too (the prio is instance-wide, C61d) and lists none, its
// key numbering an operator issue. RED CONTROL (master dd281db78):
// priority 0; (3.3 rule, 0ed2312ec3) c-621 listed w1's two issues at 2.
func TestWorkspaceLanesPrio(t *testing.T) {
	r := newWSLanesRig(t)
	issueWithPrio(t, r.e, r.w1, r.w1Admin, "two", r.t1, 2)
	issueWithPrio(t, r.e, r.w1, r.w1Admin, "five", r.t1, 5)
	ko := issueWithPrio(t, r.e, r.op, r.admin, "op one", store.IssueDiscussionDefault(r.op), 1)
	laneAt(t, r.fleetTokensRig, "c-621", r.opBox.id, r.t1, "", time.Now().Add(-time.Minute))
	laneAt(t, r.fleetTokensRig, "c-622", r.opBox.id, r.t1, ko, time.Now().Add(-2*time.Minute))
	ls := prioLanes(t, r.e, r.ws, r.w1, workspaceLanesPath, r.w1Admin)
	if p, is := prioOf(t, ls, "c-621"); p != 3 || is != "" || ls["c-621"].Source != "owner_default" {
		t.Errorf("C61b w1 lane: prio %d %q, issues %q; want 3 owner_default and none", p, ls["c-621"].Source, is)
	}
	if p, is := prioOf(t, ls, "c-622"); p != 1 || is != "" {
		t.Errorf("C61b w1 lane with its own key: prio %d, issues %q; want 1 and none", p, is)
	}
}

// C61d: the prio is one per lane for the whole instance (owner HUM-10, t1
// af921177, msg 767fa777: "the priority should be global for the WHOLE
// cloud instance , not a particular workspace !!!"): an operator lane on
// w1's topic, w1's prio-2 issue linking it and its own operator key at
// prio 4, sends 4 on the operator route and on w1's (3.39: w1's issue is
// the discussion's, not its work); the same lane with no own key sends 3
// owner_default on both; a lane whose own operator key is prio 1 sends 1
// on both. RED CONTROL (7d83cf863, the prio read in the reader's workspace
// only): c-651 sent 4 on the operator route and 2 on w1's, c-652 3
// owner_default and 2.
func TestLanesPrioInstanceWide(t *testing.T) {
	r := newWSLanesRig(t)
	now := time.Now()
	issueWithPrio(t, r.e, r.w1, r.w1Admin, "w1 two", r.t1, 2)
	ko := issueWithPrio(t, r.e, r.op, r.admin, "op four", store.IssueDiscussionDefault(r.op), 4)
	laneAt(t, r.fleetTokensRig, "c-651", r.opBox.id, r.t1, ko, now.Add(-time.Minute))
	laneAt(t, r.fleetTokensRig, "c-652", r.opBox.id, r.t1, "", now.Add(-2*time.Minute))
	k1 := issueWithPrio(t, r.e, r.op, r.admin, "op one", store.IssueDiscussionDefault(r.op), 1)
	laneAt(t, r.fleetTokensRig, "c-653", r.opBox.id, r.t1, k1, now.Add(-3*time.Minute))
	want := map[string]int{"c-651": 4, "c-652": 3, "c-653": 1}
	src := map[string]string{"c-651": "issue", "c-652": "owner_default", "c-653": "issue"}
	for _, g := range []struct{ tid, path, hum string }{{r.op, fleetLanesPath, r.admin}, {r.w1, workspaceLanesPath, r.w1Admin}} {
		ls := prioLanes(t, r.e, r.ws, g.tid, g.path, g.hum)
		for _, a := range []string{"c-651", "c-652", "c-653"} {
			if p, _ := prioOf(t, ls, a); p != want[a] || ls[a].Source != src[a] {
				t.Errorf("C61d %s %s: prio %d %q, want %d %s on every route", g.path, a, p, ls[a].Source, want[a], src[a])
			}
		}
	}
}

// C62: the prio never reads per row: each GET of either route makes the
// same number of FleetLaneIssues calls for 2 lanes as for 12 (the view's
// one read, then one per workspace for the instance prio, C61d). RED
// CONTROL: a per-row read (the call moved into the row loop) counts 10
// more for 12 lanes.
func TestLanesPrioOneIssueRead(t *testing.T) {
	reads := &laneIssueReads{}
	r := newWSLanesRig(t, countLaneIssueReads(reads))
	issueWithPrio(t, r.e, r.op, r.admin, "op", store.IssueDiscussionDefault(r.op), 2)
	issueWithPrio(t, r.e, r.w1, r.w1Admin, "w1", r.t1, 2)
	now := time.Now()
	first := map[string]int64{}
	for _, n := range []int{2, 12} {
		for i := 0; i < n; i++ {
			laneAt(t, r.fleetTokensRig, fmt.Sprintf("c-%03d", 640+i), r.opBox.id, r.t1, "SPL-1", now.Add(-time.Duration(i+1)*time.Second))
		}
		for _, g := range []struct{ tid, path, hum string }{{r.op, fleetLanesPath, r.admin}, {r.w1, workspaceLanesPath, r.w1Admin}} {
			reads.n.Store(0)
			if ls := prioLanes(t, r.e, r.ws, g.tid, g.path, g.hum); len(ls) < n {
				t.Fatalf("%s: %d lanes, want %d", g.path, len(ls), n)
			}
			got := reads.n.Load()
			if _, seen := first[g.path]; !seen {
				first[g.path] = got
			}
			if got < 1 || got != first[g.path] {
				t.Errorf("C62 %s with %d lanes: %d issue reads, want %d as for 2 lanes", g.path, n, got, first[g.path])
			}
		}
	}
}
