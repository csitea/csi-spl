package hub_test

import (
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// SPL-7216 (owner HUM-10, t1 566c4ff6, msg 0ce4a696: "once again updating
// the prio value in the ui of a topic does not set the same value in the
// lanes listing"). Measured on prd 2026-12-03: topic 304a24f5 set to 1 on
// 12-02 17:16Z; lane c-541's issue SPL-7212 was filed at priority 2 on 12-03
// and linked to that topic at 17:33Z; the Lanes route showed the lane at 2,
// the topic at 1. The topic's PUT moves only the issues linked at the time,
// so an issue linked afterwards waited for the 5-min sweep. Now the link
// itself applies the follow. Memory, and Postgres under SPOOL_TEST_PG_DSN.
// RED CONTROL (the followIssue call removed from changeDiscussion): the
// issue reads 5 and the lane 5.
func TestTopicPriorityFollowsOnLaterLink(t *testing.T) {
	r := newFleetTokensRig(t)
	talk, unset := uid.New(), uid.New()
	lobbyTopic(t, r.e, r.op, talk, "## Set before the issue\n\nrow")
	lobbyTopic(t, r.e, r.op, unset, "## Never set\n\nrow")
	if code, out := putPriority(t, r.e, r.op, talk, r.admin, map[string]any{"priority": 1}); code != http.StatusOK {
		t.Fatalf("PUT priority: %d %v", code, out)
	}
	k := issueWithPrio(t, r.e, r.op, r.admin, "lane issue, filed later", store.IssueDiscussionDefault(r.op), 5)
	kUnset := issueWithPrio(t, r.e, r.op, r.admin, "linked to an unset topic", store.IssueDiscussionDefault(r.op), 4)
	laneAt(t, r, "c-716", r.opBox.id, talk, k, time.Now().Add(-time.Minute))
	if p, _ := prioOf(t, prioLanes(t, r.e, r.ws, r.op, fleetLanesPath, r.admin), "c-716"); p != 5 {
		t.Fatalf("before the link: lane prio %d, want its own issue's 5", p)
	}

	linkTopic(t, r.e, r.op, r.admin, k, talk)
	linkTopic(t, r.e, r.op, r.admin, kUnset, unset)
	if got := issuePrio(t, r.e, r.op, r.admin, k); got != 1 {
		t.Errorf("SPL-7216 issue linked to a priority 1 topic: prio %d, want 1", got)
	}
	if p, is := prioOf(t, prioLanes(t, r.e, r.ws, r.op, fleetLanesPath, r.admin), "c-716"); p != 1 || is != k+" 1" {
		t.Errorf("SPL-7216 lane on the priority 1 topic: prio %d, issues %q; want 1 and %s 1", p, is, k)
	}
	if got := issuePrio(t, r.e, r.op, r.admin, kUnset); got != 4 {
		t.Errorf("SPL-7216 issue linked to an unset topic: prio %d, want its own 4", got)
	}
	if ch, _ := ownChanges(r, prioSync(t, r, "dry_run=0"))["changes"].([]any); len(ch) != 0 {
		t.Errorf("SPL-7216 the sweep after the link moves it again: %v", ch)
	}
}
