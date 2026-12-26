package hub_test

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// laneReads counts the issue and prefix reads; fail fails the issue reads.
type laneReads struct {
	*store.Memory
	n    int
	fail error
}

func (c *laneReads) GetIssueAnyState(ctx context.Context, w string, n int) (store.Issue, error) {
	c.n++
	i, err := c.Memory.GetIssueAnyState(ctx, w, n)
	return i, errors.Join(c.fail, err)
}

func (c *laneReads) IssuePrefix(ctx context.Context, w string) (string, error) {
	c.n++
	return c.Memory.IssuePrefix(ctx, w)
}

// SPL-9613: one box's open lanes whose own issue is archived; a doubt answers
// no row, a failed read refuses the frame. RED CONTROL (master): the hub
// refuses the op. Memory (reads counted), and Postgres under SPOOL_TEST_PG_DSN.
func TestFleetLaneArchivedIssues(t *testing.T) {
	c := &laneReads{}
	r := newWSLanesRig(t, func(o *hub.Options) {
		if m, ok := o.Store.(*store.Memory); ok {
			c.Memory, o.Store = m, c
		}
	})
	ctx, now, is := context.Background(), time.Now().UTC().Truncate(time.Second), r.e.st.(store.Issues)
	pre := strings.ToUpper(uid.New()[:7]) // no other test's prefix: the Postgres run shares one instance
	issue := func(w, prefix, status string, archive bool) string {
		p, err := is.SetIssuePrefix(ctx, w, prefix+pre)
		i, err2 := is.CreateIssue(ctx, store.Issue{TenantID: w, Title: "work", Status: status, TaskID: uid.New(), Discussions: []string{testDiscussion}, CreatedBy: "HUM-1"}, now)
		if err = errors.Join(err, err2); err == nil && archive {
			_, _, err = is.ArchiveIssue(ctx, w, i.Number, "HUM-1", now, false)
		}
		if err != nil {
			t.Fatal(err)
		}
		return store.IssueKey(p, i.Number)
	}
	check := func(what string, b *box, agentBox, want string) {
		raw, err := b.c.Lane(ctx, "archived_issues", "main", json.RawMessage(`{"agent_box":"`+agentBox+`"}`))
		a, got := laneOut{}, ""
		if err = errors.Join(err, json.Unmarshal(raw, &a)); err != nil {
			t.Fatal(what, err)
		}
		for _, l := range a.Lanes {
			got += l.AgentID + " " + l.IssueStatus + strings.Replace(l.IssueArchivedAt, now.Format(time.RFC3339), "@", 1) + ","
		}
		if got != want {
			t.Errorf("%s: %q, want %q", what, got, want)
		}
	}
	gone, deleted := issue(r.op, "P", "wip", true), issue(r.op, "P", "wip", false)
	_, delErr := is.DeleteIssue(ctx, r.op, 2, "HUM-1", now)
	for i, key := range []string{gone, issue(r.op, "P", "done", true), issue(r.op, "P", "wip", false), deleted, "P" + pre + "-99", "NOWHERE-1", "",
		issue(r.w1, "Q", "wip", true), issue(r.w2, "Q", "wip", false), // Q-1 is two workspaces': no row
		issue(r.w1, "Q", "onhold", true)} { // Q-2 is w1's only
		laneAt(t, r.fleetTokensRig, fmt.Sprintf("c-70%d", i), "box-a", r.opTopic, key, now)
	}
	laneAt(t, r.fleetTokensRig, "c-710", "box-b", r.opTopic, gone, now)
	row := `"agent_box":"box-a","files":[],"topic":"t-1","issue_key":"` + gone + `"}`
	_, err := lanePut(t, r.opBox, `{"agent_id":"c-713","state":"done",`+row)
	_, err2 := lanePut(t, r.otherBox, `{"agent_id":"c-712","state":"live",`+row)
	if err = errors.Join(delErr, err, err2); err != nil {
		t.Fatal(err)
	}
	check("box-a", r.opBox, "box-a", "c-700 wip@,c-701 done@,c-709 onhold@,")
	check("a customer's box, the operator's key", r.otherBox, "box-a", "")
	c.n = 0
	check("box-b", r.opBox, "box-b", "c-710 wip@,")
	laneAt(t, r.fleetTokensRig, "c-711", "box-b", r.opTopic, gone, now)
	check("two lanes, one key", r.opBox, "box-b", "c-710 wip@,c-711 wip@,")
	if c.Memory != nil && c.n != 2*4 { // a frame: 1 key, the prefixes of 3 workspaces with issues
		t.Errorf("two frames: %d reads, want 8", c.n)
	}
	c.fail = errors.New("planted read failure")
	if _, err := r.opBox.c.Lane(ctx, "archived_issues", "main", []byte(`{"agent_box":"box-a"}`)); c.Memory != nil && err == nil {
		t.Error("a failed issue read answered a list")
	}
}
