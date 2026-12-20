package hub_test

import (
	"context"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Spec 150 section 3.4 item 4, v2.2 (SPL-8702; owner HUM-10, csitea
// 79158414, msg f5d2dc24: "the changing of the prio of the issue MUST not
// reflect to a change of the prio of the discussoin"): an issue's own
// priority change sets the issue only. Its discussions, their other issues
// and their lanes keep theirs, and the 5-min sweep neither spreads it nor
// undoes it. A discussion's change still moves its issues. Memory, and
// Postgres under SPOOL_TEST_PG_DSN (PRE_PUSH_TIER=full).

// patchPrio sets an issue's priority as hum, the way the WUI does.
func patchPrio(t *testing.T, e *env, tid, hum, key string, prio int) {
	t.Helper()
	if code, out := call(t, e, tid, http.MethodPatch, "/v1/issues/"+key, hum, map[string]any{"priority": prio}); code != http.StatusOK {
		t.Fatalf("PATCH %s priority %d: %d %v", key, prio, code, out)
	}
}

// topicPrio is the priority stored for task in tid, 0 when none is set.
func topicPrio(t *testing.T, e *env, tid, task string) int {
	t.Helper()
	got, err := e.st.(store.TopicPriorityStore).SetTopicPriorities(context.Background(), tid, []string{task})
	if err != nil {
		t.Fatal(err)
	}
	return got[task]
}

// linkTopic links one more discussion to an issue.
func linkTopic(t *testing.T, e *env, tid, hum, key, task string) {
	t.Helper()
	if code, out := call(t, e, tid, http.MethodPost, "/v1/issues/"+key+"/discussions", hum, map[string]any{"discussion": task}); code != http.StatusOK {
		t.Fatalf("link %s to %s: %d %v", task, key, code, out)
	}
}

// setTopicPrio sets task's priority in tid as hum.
func setTopicPrio(t *testing.T, e *env, tid, task, hum string, prio int) {
	t.Helper()
	if code, out := putPriority(t, e, tid, task, hum, map[string]any{"priority": prio}); code != http.StatusOK {
		t.Fatalf("PUT %s priority %d: %d %v", task, prio, code, out)
	}
}

// C150-F12: an issue linked to two discussions, a sibling issue on one of
// them with a lane, all at 3 from the discussions. The issue is set to 1 by
// hand: it alone moves; both discussions, the sibling and the sibling's
// lane keep 3, after the change and after the sweep, which keeps the issue
// at 1. RED CONTROL (origin/master 50a4744868, the v1.3 spread): both
// discussions, the sibling and its lane go to 1.
func TestIssuePriorityChangeSetsIssueOnly(t *testing.T) {
	r := newFleetTokensRig(t)
	talkA, talkB := uid.New(), uid.New()
	lobbyTopic(t, r.e, r.op, talkA, "## Issue only A\n\nrow")
	lobbyTopic(t, r.e, r.op, talkB, "## Issue only B\n\nrow")
	k := issueWithPrio(t, r.e, r.op, r.admin, "born of A", talkA, 5)
	linkTopic(t, r.e, r.op, r.admin, k, talkB)
	sib := issueWithPrio(t, r.e, r.op, r.admin, "sibling on B", talkB, 5)
	laneAt(t, r, "c-661", r.opBox.id, talkB, sib, time.Now().Add(-time.Minute))
	setTopicPrio(t, r.e, r.op, talkA, r.admin, 3)
	setTopicPrio(t, r.e, r.op, talkB, r.admin, 3)
	if i, s := issuePrio(t, r.e, r.op, r.admin, k), issuePrio(t, r.e, r.op, r.admin, sib); i != 3 || s != 3 {
		t.Fatalf("before: issue %d, sibling %d; want 3 and 3 from the discussions", i, s)
	}

	patchPrio(t, r.e, r.op, r.admin, k, 1)
	for _, run := range []string{"after the change", "after the sweep"} {
		if a, b := topicPrio(t, r.e, r.op, talkA), topicPrio(t, r.e, r.op, talkB); a != 3 || b != 3 {
			t.Errorf("C150-F12 %s: discussions A %d, B %d; want 3 and 3", run, a, b)
		}
		if i, s := issuePrio(t, r.e, r.op, r.admin, k), issuePrio(t, r.e, r.op, r.admin, sib); i != 1 || s != 3 {
			t.Errorf("C150-F12 %s: issue %d, sibling %d; want 1 and 3", run, i, s)
		}
		if p, _ := prioOf(t, prioLanes(t, r.e, r.ws, r.op, fleetLanesPath, r.admin), "c-661"); p != 3 {
			t.Errorf("C150-F12 %s: the sibling's lane prio %d, want 3", run, p)
		}
		prioSync(t, r, "dry_run=0")
	}
}

// C150-F13: two issues on one discussion; one is changed, then the
// discussion is set: the discussion's change moves both issues, as before
// v2.2 (green on both sides of SPL-8702), and the sweep keeps them.
func TestTopicPriorityStillMovesItsIssues(t *testing.T) {
	r := newFleetTokensRig(t)
	talk := uid.New()
	lobbyTopic(t, r.e, r.op, talk, "## Discussion moves issues\n\nrow")
	a := issueWithPrio(t, r.e, r.op, r.admin, "changed by hand", talk, 5)
	b := issueWithPrio(t, r.e, r.op, r.admin, "follows", talk, 5)
	patchPrio(t, r.e, r.op, r.admin, a, 2)
	r.offset.Store(int64(time.Second)) // the discussion's set is the newer
	setTopicPrio(t, r.e, r.op, talk, r.admin, 4)
	for _, run := range []string{"after the PUT", "after the sweep"} {
		if d, pa, pb := topicPrio(t, r.e, r.op, talk), issuePrio(t, r.e, r.op, r.admin, a), issuePrio(t, r.e, r.op, r.admin, b); d != 4 || pa != 4 || pb != 4 {
			t.Errorf("C150-F13 %s: discussion %d, issues %d and %d; want 4, 4, 4", run, d, pa, pb)
		}
		prioSync(t, r, "dry_run=0")
	}
}

// C150-F9: an issue change, then a discussion PUT in the same second: the
// PUT is the newer and wins, before and after the sweep. RED CONTROL (the
// PUT stamped to the second, R7 c-529 on 26f2d8a93): the PUT reads as
// older, and the sweep puts both issues back to 1.
func TestTopicPrioritySameSecondPutWins(t *testing.T) {
	r := newFleetTokensRig(t)
	talk := uid.New()
	lobbyTopic(t, r.e, r.op, talk, "## Same second\n\nrow")
	k := issueWithPrio(t, r.e, r.op, r.admin, "changed first", talk, 5)
	sib := issueWithPrio(t, r.e, r.op, r.admin, "sibling", talk, 5)

	now := time.Now()
	r.offset.Store(int64(now.Truncate(time.Second).Add(time.Second + time.Millisecond).Sub(now))) // the hub's clock just past a whole second
	patchPrio(t, r.e, r.op, r.admin, k, 1)
	setTopicPrio(t, r.e, r.op, talk, r.admin, 4)
	for _, run := range []string{"after the PUT", "after the sweep"} {
		if d, i, s := topicPrio(t, r.e, r.op, talk), issuePrio(t, r.e, r.op, r.admin, k), issuePrio(t, r.e, r.op, r.admin, sib); d != 4 || i != 4 || s != 4 {
			t.Errorf("C150-F9 %s: discussion %d, issue %d, sibling %d; want 4, 4, 4", run, d, i, s)
		}
		prioSync(t, r, "dry_run=0")
	}
}

// C150-F14: an issue change written past the hub, newer than its
// discussion's row (as a change the update path never saw): the sweep's
// dry run and its apply write no discussion and move no issue, and the
// answer carries no spread list. RED CONTROL (origin/master 50a4744868,
// the v1.3 sweep spread): the answer lists the spread and the apply sets
// the discussion to 1.
func TestIssuePrioritySweepSpreadsNothing(t *testing.T) {
	r := newFleetTokensRig(t)
	talk := uid.New()
	lobbyTopic(t, r.e, r.op, talk, "## Sweep spreads nothing\n\nrow")
	k := issueWithPrio(t, r.e, r.op, r.admin, "changed past the hub", talk, 5)
	sib := issueWithPrio(t, r.e, r.op, r.admin, "sibling", talk, 5)
	setTopicPrio(t, r.e, r.op, talk, r.admin, 3)
	n, _ := store.ParseIssueRef(k)
	one := 1
	if _, err := r.e.st.(store.Issues).UpdateIssue(context.Background(), r.op, n, store.IssuePatch{Priority: &one, PriorityOwn: true}, "HUM-1", time.Now().Add(time.Second)); err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{"", "dry_run=0"} {
		out := prioSync(t, r, q)
		if sp, has := out["spread"]; has {
			t.Errorf("C150-F14 sweep %q answers a spread: %v", q, sp)
		}
		if ch, _ := ownChanges(r, out)["changes"].([]any); len(ch) != 0 {
			t.Errorf("C150-F14 sweep %q moves issues: %v", q, ch)
		}
		if d, i, s := topicPrio(t, r.e, r.op, talk), issuePrio(t, r.e, r.op, r.admin, k), issuePrio(t, r.e, r.op, r.admin, sib); d != 3 || i != 1 || s != 3 {
			t.Errorf("C150-F14 after sweep %q: discussion %d, issue %d, sibling %d; want 3, 1, 3", q, d, i, s)
		}
	}
}

// C150-F15: the fleet's lane issue in the operator workspace links the
// owner's topic in another workspace: its change writes no row there, and
// that workspace's own issue on the topic keeps its priority. RED CONTROL
// (origin/master 50a4744868, the v1.3 spread across workspaces): the far
// topic and the far issue go to 2.
func TestIssuePriorityNoSpreadAcrossWorkspaces(t *testing.T) {
	r := newFleetTokensRig(t)
	far := uid.New()
	lobbyTopic(t, r.e, r.other, far, "## Far\n\nrow")
	relayCopy(t, r.e, r.op, far)
	kOp := issueWithPrio(t, r.e, r.op, r.admin, "lane issue on a far topic", far, 5)
	kOther := issueWithPrio(t, r.e, r.other, r.otherA, "owner issue on it", far, 5)

	patchPrio(t, r.e, r.op, r.admin, kOp, 2)
	if a, b := topicPrio(t, r.e, r.other, far), topicPrio(t, r.e, r.op, far); a != 0 || b != 0 {
		t.Errorf("C150-F15 the far topic: its own workspace %d, the operator's %d; want none and none", a, b)
	}
	if got := issuePrio(t, r.e, r.other, r.otherA, kOther); got != 5 {
		t.Errorf("C150-F15 the far workspace's issue: prio %d, want its own 5", got)
	}
	if got := issuePrio(t, r.e, r.op, r.admin, kOp); got != 2 {
		t.Errorf("C150-F15 the changed issue: prio %d, want 2", got)
	}
}

// C150-F11: an operator topic with a set row in two workspaces: the
// operator issue on it takes the newer row at the sweep, when an owner of
// the operator workspace set it (SPL-5933). RED CONTROL
// (linkedSetPriorities keeps the older row, R7 c-529 a3): the issue stays
// at the operator row's 3.
func TestIssuePriorityNewerWorkspaceRowCounts(t *testing.T) {
	r := newFleetTokensRig(t)
	opTalk := uid.New()
	lobbyTopic(t, r.e, r.op, opTalk, "## Two rows\n\nrow")
	relayCopy(t, r.e, r.other, opTalk)
	kOp := issueWithPrio(t, r.e, r.op, r.admin, "operator issue", opTalk, 5)
	setTopicPrio(t, r.e, r.op, opTalk, r.admin, 3)
	if got := issuePrio(t, r.e, r.op, r.admin, kOp); got != 3 {
		t.Fatalf("before: operator issue prio %d, want 3", got)
	}
	r.offset.Store(int64(time.Second)) // the other workspace's row is the newer
	setTopicPrio(t, r.e, r.other, opTalk, opOwnerSeat(t, r), 1)
	if got := topicPrio(t, r.e, r.other, opTalk); got != 1 {
		t.Fatalf("before: the other workspace's row %d, want 1", got)
	}
	prioSync(t, r, "dry_run=0")
	if got := issuePrio(t, r.e, r.op, r.admin, kOp); got != 1 {
		t.Errorf("C150-F11 after the sweep: operator issue prio %d, want the newer row's 1", got)
	}
}
