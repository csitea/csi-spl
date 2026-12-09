package hub_test

import (
	"context"
	"fmt"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-7627 (owner HUM-10, msg 2b82d02a): "add the following search `/s
// is:paused` to find the on-hold issues or paused topics". One query answers
// the paused topic and the on-hold issue, each row marked paused, and neither
// the live topic nor the wip issue. CONTROL: is:paused type:message is a 400;
// the word alone finds both topics, only the paused one marked.
func TestSearchIsPausedAPI(t *testing.T) {
	e := newEnv(t, func(o *hub.Options) {
		o.ViewDoor = hub.ViewDoorOff
		o.SearchRatePerMin = 1000
		o.Authorizer = rbac.Fixed(rbac.Developer)
	})
	ctx, now := context.Background(), time.Now().UTC().Truncate(time.Microsecond)
	ta, _ := e.tenant()
	held := putMsg(t, e.st, ta, uuidV4(), "tasks", "HUM-1", "box-a", "CLE-07", "dingoword waits", now.Add(-3*time.Minute), "")
	putMsg(t, e.st, ta, uuidV4(), "tasks", "HUM-1", "box-a", "CLE-07", "dingoword runs", now.Add(-2*time.Minute), "")
	if _, err := e.st.(store.TopicPauseStore).SetTopicPaused(ctx, ta, held.TaskID, "HUM-1", "waits", now.Add(-time.Minute), true); err != nil {
		t.Fatal(err)
	}
	is := e.st.(store.Issues)
	if _, err := is.CreateIssueLabel(ctx, store.IssueLabel{TenantID: ta, LabelID: store.IssueEpicLabel, Name: store.IssueEpicLabel, CreatedBy: "HUM-1"}, now); err != nil {
		t.Fatal(err)
	}
	ep, err := is.CreateIssue(ctx, store.Issue{Discussions: []string{testDiscussion}, TenantID: ta, Title: "Epic", Status: store.IssueWIP,
		Labels: []string{store.IssueEpicLabel}, TaskID: uuidV4(), CreatedBy: "HUM-1"}, now)
	if err != nil {
		t.Fatal(err)
	}
	mk := func(title, status string) store.Issue {
		t.Helper()
		it, err := is.CreateIssue(ctx, store.Issue{Discussions: []string{testDiscussion}, TenantID: ta, Title: title, Status: status,
			TaskID: uuidV4(), CreatedBy: "HUM-1", Parent: ep.Number}, now)
		if err != nil {
			t.Fatal(err)
		}
		return it
	}
	onhold := mk("dingoword on hold", store.IssuePaused) // paused is onhold's input alias
	mk("dingoword in flight", store.IssueWIP)

	marked := func(rows []map[string]any, id string) []string {
		var out []string
		for _, r := range rows {
			out = append(out, fmt.Sprintf("%v:%v", r[id], r["paused"]))
		}
		return out
	}
	for _, q := range []string{"is:paused", "is:paused dingoword", "IS:PAUSED"} {
		code, _, r, raw := searchGet(t, e, ta, q, "")
		if code != http.StatusOK {
			t.Fatalf("%q: %d %v", q, code, raw)
		}
		topics, issues := marked(r.Groups["topics"].Results, "task_id"), marked(r.Groups["issues"].Results, "key")
		if fmt.Sprint(topics) != fmt.Sprint([]string{held.TaskID + ":true"}) || fmt.Sprint(issues) != fmt.Sprint([]string{onhold.Key() + ":true"}) {
			t.Fatalf("%q: topics %v issues %v, want only %s and %s, marked paused", q, topics, issues, held.TaskID, onhold.Key())
		}
		if len(r.Groups["messages"].Results) != 0 {
			t.Fatalf("%q: messages %v, want none (is:paused is no message kind)", q, r.Groups["messages"].Results)
		}
	}
	code, _, r, _ := searchGet(t, e, ta, "dingoword type:topic", "")
	if got := marked(r.Groups["topics"].Results, "task_id"); code != http.StatusOK || len(got) != 2 || !strings.Contains(fmt.Sprint(got), held.TaskID+":true") {
		t.Fatalf("CONTROL dingoword type:topic: %d %v, want both topics, the held one marked", code, got)
	}
	if code, _, _, raw := searchGet(t, e, ta, "is:paused type:message", ""); code != http.StatusBadRequest || !strings.Contains(fmt.Sprint(raw), "does not apply") {
		t.Fatalf("CONTROL is:paused type:message: %d %v, want 400", code, raw)
	}
}
