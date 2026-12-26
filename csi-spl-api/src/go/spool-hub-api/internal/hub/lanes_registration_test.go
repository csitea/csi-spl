package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 153 section 3.11 (SPL-4457; owner HUM-10, t1 0acd4eaa, msg
// 69522885): a Lanes row with no topic shows the discussion its own issue
// links (never the tenant's default one), and a role seat says so instead of
// two empty cells. Memory, and Postgres under SPOOL_TEST_PG_DSN.

// laneRegRow is the part of a view row these cases read.
type laneRegRow struct {
	AgentID    string `json:"agent_id"`
	Workspace  string `json:"workspace"`
	TopicID    string `json:"topic_id"`
	TopicTitle string `json:"topic_title"`
	RoleSeat   bool   `json:"role_seat"`
	Issues     []struct {
		Key string `json:"key"`
	} `json:"issues"`
}

func laneRegRows(t *testing.T, r *fleetTokensRig) map[string]laneRegRow {
	t.Helper()
	code, body := call(t, r.e, r.op, http.MethodGet, fleetLanesPath, r.admin, nil)
	if code != http.StatusOK {
		t.Fatalf("GET %s: %d %v", fleetLanesPath, code, body)
	}
	raw, _ := json.Marshal(body["lanes"])
	var rows []laneRegRow
	if err := json.Unmarshal(raw, &rows); err != nil {
		t.Fatal(err)
	}
	out := map[string]laneRegRow{}
	for _, l := range rows {
		if r.ws[l.Workspace] { // the rig's own workspaces: a shared Postgres holds other tests' tenants
			out[l.AgentID] = l
		}
	}
	return out
}

// C51b (spec 153 3.38, SPL-7129; owner HUM-10, t1 7eb7ac4f, msg 102460bf:
// "each time a new role seat is seated it will get it's own discussion"): a
// role seat whose row names its own discussion (do_spl_role_seat_discussion)
// shows it, titled, as the link of its Discussion cell, and stays a role seat;
// one seat id on two boxes keeps two discussions. Its issue stays "unknown".
// Not a red: the view has linked any stored topic since 3.11; this case keeps
// the seat's link from being blanked by the role-seat branch.
func TestFleetLanesRoleSeatOwnDiscussion(t *testing.T) {
	r := newFleetTokensRig(t)
	now := time.Now()
	box := r.opBox.id
	here, there := uid.New(), uid.New()
	lobbyTopic(t, r.e, r.op, here, "Role seat c-002@"+box+" - master dispatcher\n\nthe seat's discussion")
	lobbyTopic(t, r.e, r.op, there, "Role seat c-003@"+box+" - failover dispatcher\n\nthe seat's discussion")
	laneAt(t, r, "c-002", box, here, "", now.Add(-time.Minute))
	seat := store.FleetLane{Fleet: "main", AgentID: "c-603", AgentBox: box, Scope: "role c-603 (rotation 20261203T0715Z-failover)", Topic: there, State: "live", Files: []string{}}
	if _, err := r.e.st.PutFleetLane(context.Background(), r.op, seat, box, now.Add(-2*time.Minute)); err != nil {
		t.Fatal(err)
	}
	rows := laneRegRows(t, r)
	if l := rows["c-002"]; l.TopicID != here || l.TopicTitle != "Role seat c-002@"+box+" - master dispatcher" || !l.RoleSeat {
		t.Errorf("C51b c-002: %+v, want its discussion %s titled, role_seat", l, here)
	}
	if l := rows["c-603"]; l.TopicID != there || l.TopicTitle == "" || !l.RoleSeat || len(l.Issues) != 0 {
		t.Errorf("C51b a rotation seat: %+v, want its discussion %s titled, role_seat, no issue", l, there)
	}
}

// seatAt stores a live row with an issue and no topic: only a role seat's row
// may lack one (rdb 0429), here a rotation's.
func seatAt(t *testing.T, r *fleetTokensRig, agent, box, issue string, at time.Time) {
	t.Helper()
	l := store.FleetLane{Fleet: "main", AgentID: agent, AgentBox: box, Scope: "role " + agent + " (rotation test)",
		Topic: store.LaneUnknown, IssueKey: issue, State: "live", Files: []string{}}
	if _, err := r.e.st.PutFleetLane(context.Background(), r.op, l, box, at); err != nil {
		t.Fatalf("seat %s: %v", agent, err)
	}
}

// C50, C50b, C50c: the topic from the lane's own issue. RED CONTROL (master
// 4cd5b29d2): c-451's topic_id was "" (the row stored none), so the cell was
// a dash although SPL-1 links the lane's discussion.
func TestFleetLanesTopicFromOwnIssue(t *testing.T) {
	r := newFleetTokensRig(t)
	now := time.Now()
	box := r.opBox.id
	talk, other := uid.New(), uid.New()
	lobbyTopic(t, r.e, r.op, talk, "## Lane origin\n\nthe brief's topic")
	lobbyTopic(t, r.e, r.op, other, "## Another lane's topic\n\nkept")
	for _, disc := range []string{talk, store.IssueDiscussionDefault(r.op)} { // SPL-1 links talk, SPL-2 the default only
		if code, out := call(t, r.e, r.op, http.MethodPost, "/v1/issues", r.admin, map[string]any{"title": "lane work", "discussions": []string{disc}}); code != http.StatusCreated {
			t.Fatalf("issue on %s: %d %v", disc, code, out)
		}
	}
	seatAt(t, r, "c-451", box, "SPL-1", now.Add(-time.Minute))          // C50
	seatAt(t, r, "c-452", box, "SPL-2", now.Add(-2*time.Minute))        // C50b: the default discussion is no origin
	seatAt(t, r, "c-453", box, "OPS-1", now.Add(-3*time.Minute))        // C50b: another prefix's key
	laneAt(t, r, "c-454", box, other, "SPL-1", now.Add(-4*time.Minute)) // C50c: a stored topic stays

	rows := laneRegRows(t, r)
	if l := rows["c-451"]; l.TopicID != talk || l.TopicTitle != "Lane origin" || len(l.Issues) != 1 || l.Issues[0].Key != "SPL-1" {
		t.Errorf("C50 a lane with no topic shows its issue's discussion: %+v, want topic %s titled 'Lane origin', issue SPL-1", l, talk)
	}
	for _, id := range []string{"c-452", "c-453"} {
		if l := rows[id]; l.TopicID != store.LaneUnknown {
			t.Errorf("C50b %s: topic %q, want %q (default discussion / foreign key)", id, l.TopicID, store.LaneUnknown)
		}
	}
	if l := rows["c-454"]; l.TopicID != other {
		t.Errorf("C50c a stored topic is kept: %q, want %s", l.TopicID, other)
	}
}

// C51: a role seat's row carries role_seat; a lane's does not. RED CONTROL
// (master 4cd5b29d2): no row carried role_seat, so a seat's topic and issue
// cells were dashes like a lane that lost them.
func TestFleetLanesRoleSeat(t *testing.T) {
	r := newFleetTokensRig(t)
	now := time.Now()
	box := r.opBox.id
	laneAt(t, r, "c-001", box, "", "", now.Add(-time.Minute))
	laneAt(t, r, "g-002", box, "", "", now.Add(-2*time.Minute))
	laneAt(t, r, "c-461", box, "", "", now.Add(-3*time.Minute))
	seat := store.FleetLane{Fleet: "main", AgentID: "c-462", AgentBox: box, Scope: "role c-462 (rotation 20261031T0005Z-orch)", Topic: store.LaneUnknown, IssueKey: store.LaneUnknown, State: "live", Files: []string{}}
	if _, err := r.e.st.PutFleetLane(context.Background(), r.op, seat, box, now.Add(-4*time.Minute)); err != nil {
		t.Fatal(err)
	}
	// R7 c-287 W2: a lane whose brief heading starts with "role " is no seat.
	lane := store.FleetLane{Fleet: "main", AgentID: "c-463", AgentBox: box, Scope: "role seats: claude active, grok only when claude is silent", Topic: noTopicDisc, IssueKey: noSuchIssue, State: "live", Files: []string{}}
	if _, err := r.e.st.PutFleetLane(context.Background(), r.op, lane, box, now.Add(-5*time.Minute)); err != nil {
		t.Fatal(err)
	}
	rows := laneRegRows(t, r)
	for id, want := range map[string]bool{"c-001": true, "g-002": true, "c-462": true, "c-461": false, "c-463": false} {
		if got := rows[id].RoleSeat; got != want {
			t.Errorf("C51 %s role_seat %v, want %v", id, got, want)
		}
	}
}
