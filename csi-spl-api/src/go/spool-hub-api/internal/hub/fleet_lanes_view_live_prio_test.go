package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 153 3.34 (SPL-6994; owner HUM-10, t1 202514b9, msgs c25f5951 "also
// the live rows in the lanes must have setable priority" and 9053d274 "and
// the chaning of a topic's priority should be reflected to it's lanes as
// well"): a live row of GET /v1/operator/fleet-lanes carries its topic as
// its discussion and prio_set by the 3.31 rule; a role seat and a topic
// the reader does not open stay read only with their reason (a lane with no
// topic: TestLiveRowPrioLock). Memory, and Postgres under SPOOL_TEST_PG_DSN.
// RED CONTROL (base 7e8877c50): no live row carried prio_set, discussion or
// prio_lock, so C189 read set false and lock "" on every live row.

type livePrioRow struct {
	AgentID        string `json:"agent_id"`
	State          string `json:"state"`
	Discussion     string `json:"discussion"`
	Priority       int    `json:"priority"`
	PrioritySource string `json:"priority_source"`
	PrioSet        bool   `json:"prio_set"`
	PrioLock       string `json:"prio_lock"`
}

// liveRows is one GET of the operator lanes route as hum: the live rows of
// the rig's workspaces by agent id.
func liveRows(t *testing.T, r *fleetTokensRig, hum string) map[string]livePrioRow {
	t.Helper()
	code, body := call(t, r.e, r.op, http.MethodGet, fleetLanesPath, hum, nil)
	if code != http.StatusOK {
		t.Fatalf("GET %s as %s: %d %v", fleetLanesPath, hum, code, body)
	}
	raw, _ := json.Marshal(body["lanes"])
	var rows []struct {
		livePrioRow
		Workspace string `json:"workspace"`
	}
	if err := json.Unmarshal(raw, &rows); err != nil {
		t.Fatal(err)
	}
	out := map[string]livePrioRow{}
	for _, l := range rows {
		if l.State == "live" && r.ws[l.Workspace] {
			out[l.AgentID] = l.livePrioRow
		}
	}
	return out
}

// liveSeed is four live lanes of the operator workspace: c-661 on an
// operator topic, owning the prio-3 issue that links it (spec 153 3.39: a
// lane's prio is its own issue's), the role seat c-002 on
// another operator topic, c-663 on a topic no workspace holds, c-664 on a
// uuid that is no operator topic.
type liveSeed struct {
	r          *fleetTokensRig
	talk, seat string
	far        string
}

func newLiveSeed(t *testing.T) liveSeed {
	r := newFleetTokensRig(t)
	q := liveSeed{r: r, talk: uid.New(), seat: uid.New(), far: uid.New()}
	lobbyTopic(t, r.e, r.op, q.talk, "## Live prio\n\nrow")
	lobbyTopic(t, r.e, r.op, q.seat, "## Role seat\n\nrow")
	key := issueWithPrio(t, r.e, r.op, r.admin, "three", q.talk, 3)
	now, box := time.Now(), r.opBox.id
	laneAt(t, r, "c-661", box, q.talk, key, now.Add(-1*time.Minute))
	laneAt(t, r, "c-002", box, q.seat, "", now.Add(-2*time.Minute))
	laneAt(t, r, "c-663", box, "", "", now.Add(-3*time.Minute))
	laneAt(t, r, "c-664", box, q.far, "", now.Add(-4*time.Minute))
	return q
}

// C189: who sees the control on a live row. The operator admin: on c-661,
// its discussion its topic; the role seat and the two topics elsewhere read
// only with their reason. A product owner under the "admins" archive policy:
// not_allowed, as the PUT itself answers 403.
func TestLanesLivePrioSettable(t *testing.T) {
	q := newLiveSeed(t)
	ls := liveRows(t, q.r, q.r.admin)
	want := map[string]string{"c-661": "", "c-002": "role_seat", "c-663": "other_workspace", "c-664": "other_workspace"}
	for agent, lock := range want {
		l, ok := ls[agent]
		if !ok || l.PrioLock != lock || l.PrioSet != (lock == "") {
			t.Errorf("C189 admin %s: %+v (found %v), want set %v lock %q", agent, l, ok, lock == "", lock)
		}
	}
	if l := ls["c-661"]; l.Discussion != q.talk || l.Priority != 3 {
		t.Errorf("C189 c-661: discussion %q prio %d, want its topic %s at 3", l.Discussion, l.Priority, q.talk)
	}
	if l := ls["c-002"]; l.Priority != 1 || l.PrioritySource != "role" {
		t.Errorf("C189 role seat: prio %d %q, want 1 role", l.Priority, l.PrioritySource)
	}
	po := seat(t, q.r.e, q.r.op, rbac.ProductOwner)
	p := store.ArchivePolicyAdmins
	if err := q.r.e.st.(store.TenantSettings).SetTenantConfig(context.Background(), q.r.op, store.TenantConfigPatch{TopicArchivePolicy: &p}); err != nil {
		t.Fatal(err)
	}
	if l, ok := liveRows(t, q.r, po)["c-661"]; !ok || l.PrioSet || l.PrioLock != "not_allowed" {
		t.Errorf("C189 product owner: %+v (found %v), want not_allowed", l, ok)
	}
	if code, _ := putPriority(t, q.r.e, q.r.op, q.talk, po, map[string]any{"priority": 1}); code == http.StatusOK {
		t.Errorf("C189 the PUT let the product owner set it: the flag would lie")
	}
}

// C190, the owner's second sentence: PUT the topic's priority, and the
// lanes route shows the live lane on that topic at the new value (the PUT
// follows to the issue linking the topic, spec 150 3.4 item 4, and the
// lane reads its own issue, lanePrio). RED CONTROL: the follow call removed
// from handlePutTopicPriority leaves c-661 at 3.
func TestLanesLivePrioFollowsTopic(t *testing.T) {
	q := newLiveSeed(t)
	if l := liveRows(t, q.r, q.r.admin)["c-661"]; l.Priority != 3 {
		t.Fatalf("C190 before: prio %d, want 3", l.Priority)
	}
	if code, out := putPriority(t, q.r.e, q.r.op, q.talk, q.r.admin, map[string]any{"priority": 2}); code != http.StatusOK {
		t.Fatalf("PUT priority: %d %v", code, out)
	}
	if l := liveRows(t, q.r, q.r.admin)["c-661"]; l.Priority != 2 || l.PrioritySource != "issue" {
		t.Errorf("C190 after: prio %d %q, want 2 issue", l.Priority, l.PrioritySource)
	}
}
