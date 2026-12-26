package hub_test

import (
	"context"
	"fmt"
	"net/http"
	"slices"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 153 section 3.39 (SPL-7210; owner HUM-10, csitea topic 283e1d2c,
// 2026-12-03: "now everyone is woriog on almost everything and I cannot
// track who does what"): a lane row's issues are what that lane works on,
// its own key, never every issue its topic links; an R7 reviewer's row
// names the issue it reviews, marked review. Both routes. Memory, and
// Postgres under SPOOL_TEST_PG_DSN.

// laneWith stores l as a live row of the operator workspace written at.
func laneWith(t *testing.T, r *fleetTokensRig, l store.FleetLane, at time.Time) {
	t.Helper()
	l.Fleet, l.State, l.Files = "main", "live", []string{}
	if _, err := r.e.st.PutFleetLane(context.Background(), r.op, l, l.AgentBox, at); err != nil {
		t.Fatalf("lane %s: %v", l.AgentID, err)
	}
}

// rowIssues is one row's issues of a GET answer as "KEY prio [review]"
// words; absent: nil and an error.
func rowIssues(t *testing.T, body map[string]any, agent string) []string {
	t.Helper()
	ls, _ := body["lanes"].([]any)
	for _, x := range ls {
		l, _ := x.(map[string]any)
		if l["agent_id"] != agent {
			continue
		}
		out := []string{}
		is, _ := l["issues"].([]any)
		for _, y := range is {
			i, _ := y.(map[string]any)
			w := fmt.Sprintf("%v %v", i["key"], i["priority"])
			if i["review"] == true {
				w += " review"
			}
			out = append(out, w)
		}
		return out
	}
	t.Errorf("lane %s absent", agent)
	return nil
}

// C14c, C14d: a topic links 4 issues (prio 2..5); c-541 owns the prio-4 one
// and lists it alone, at prio 4; c-542 (R7 reviewer, placed on that issue)
// lists it once, marked review; c-543 (R7 REVIEW (agy seat) of it, its own
// key the prio-5 one) lists the reviewed issue first, then its own; c-544
// fixes R7 notes and is no reviewer; c-545 names a key no issue has, at the owner's
// default 3. RED CONTROL (0ed2312ec3, the 3.3 rule): c-541 listed all 4 at
// prio 2, c-545 listed 4 at prio 2, and no row carried review.
func TestFleetLanesOwnIssueOnly(t *testing.T) {
	r := newFleetTokensRig(t)
	now, box, talk := time.Now(), r.opBox.id, uid.New()
	lobbyTopic(t, r.e, r.op, talk, "## Four issues\n\nrow")
	k := []string{}
	for p := 2; p <= 5; p++ {
		k = append(k, issueWithPrio(t, r.e, r.op, r.admin, fmt.Sprint("prio ", p), talk, p))
	}
	laneAt(t, r, "c-541", box, talk, k[2], now.Add(-1*time.Minute))
	laneWith(t, r, store.FleetLane{AgentID: "c-542", AgentBox: box, Topic: talk, IssueKey: k[2], OriginIssue: k[2],
		Scope: k[2] + " (the fix), R7 reviewer: grok (cross-vendor), code review only"}, now.Add(-2*time.Minute))
	laneWith(t, r, store.FleetLane{AgentID: "c-543", AgentBox: box, Topic: talk, IssueKey: k[3], OriginIssue: k[2],
		Scope: "R7 REVIEW (agy seat) of " + k[2] + " row 1"}, now.Add(-3*time.Minute))
	laneWith(t, r, store.FleetLane{AgentID: "c-544", AgentBox: box, Topic: talk, IssueKey: k[1],
		Scope: k[1] + " follow-ups - the R7 notes N1, N2; the R7 review queue"}, now.Add(-4*time.Minute))
	laneAt(t, r, "c-545", box, talk, "", now.Add(-5*time.Minute))

	code, body := call(t, r.e, r.op, http.MethodGet, fleetLanesPath, r.admin, nil)
	if code != http.StatusOK {
		t.Fatalf("GET: %d %v", code, body)
	}
	for agent, want := range map[string][]string{
		"c-541": {k[2] + " 4"},
		"c-542": {k[2] + " 4 review"},
		"c-543": {k[2] + " 4 review", k[3] + " 5"},
		"c-544": {k[1] + " 3"},
		"c-545": {noSuchIssue + " <nil>"}, // no row of the workspace: no status, no prio
	} {
		if got := rowIssues(t, body, agent); !slices.Equal(got, want) {
			t.Errorf("C14c %s issues %v, want %v", agent, got, want)
		}
	}
	ls := prioLanes(t, r.e, r.ws, r.op, fleetLanesPath, r.admin)
	for agent, want := range map[string]int{"c-541": 4, "c-542": 4, "c-544": 3, "c-545": 3} {
		if p, _ := prioOf(t, ls, agent); p != want {
			t.Errorf("C14d %s prio %d, want %d (its own issue's, not its topic's highest 2)", agent, p, want)
		}
	}
	if ls["c-545"].Source != "owner_default" {
		t.Errorf("C14d c-545 source %q, want owner_default", ls["c-545"].Source)
	}
}

// C14e: the workspace route. w1's topic links 4 w1 issues; w1's own lane
// c-741 (its box, its key one of them) lists that key alone; the operator
// lane c-546 on the same topic lists none (its key numbers an operator
// issue; w1's issues are the discussion's). RED CONTROL (0ed2312ec3): both
// listed the 4.
func TestWorkspaceLanesOwnIssueOnly(t *testing.T) {
	r := newWSLanesRig(t)
	k := []string{}
	for p := 2; p <= 5; p++ {
		k = append(k, issueWithPrio(t, r.e, r.w1, r.w1Admin, fmt.Sprint("w1 prio ", p), r.t1, p))
	}
	mac := r.e.box(r.w1, "mbp-"+newTenantID(""))
	r.e.pin(r.w1, mac)
	if _, err := lanePut(t, mac, `{"agent_id":"c-741","agent_box":"`+mac.id+`","topic":"`+r.t1+`","issue_key":"`+k[1]+`","scope":"scope of c-741","state":"live"}`); err != nil {
		t.Fatalf("put c-741: %v", err)
	}
	laneAt(t, r.fleetTokensRig, "c-546", r.opBox.id, r.t1, "", time.Now().Add(-time.Minute))
	code, body := call(t, r.e, r.w1, http.MethodGet, workspaceLanesPath, r.w1Admin, nil)
	if code != http.StatusOK {
		t.Fatalf("GET: %d %v", code, body)
	}
	if got := rowIssues(t, body, "c-741"); !slices.Equal(got, []string{k[1] + " 3"}) {
		t.Errorf("C14e own lane issues %v, want [%s 3]", got, k[1])
	}
	if got := rowIssues(t, body, "c-546"); len(got) != 0 {
		t.Errorf("C14e operator lane issues %v, want none", got)
	}
}
