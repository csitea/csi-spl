package hub_test

import (
	"context"
	"crypto/ed25519"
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

// laneReads counts the issue and prefix reads of the memory store st (nil on
// Postgres); fail fails the issue reads.
type laneReads struct {
	st   *store.Memory
	n    int
	fail error
}

func (c *laneReads) fake() *fakeMemory {
	return &fakeMemory{Memory: c.st, getIssueAnyState: func(ctx context.Context, w string, n int) (store.Issue, error) {
		c.n++
		i, err := c.st.GetIssueAnyState(ctx, w, n)
		return i, errors.Join(c.fail, err)
	}, issuePrefix: func(ctx context.Context, w string) (string, error) {
		c.n++
		return c.st.IssuePrefix(ctx, w)
	}}
}

// SPL-9613: one box's open lanes whose own issue is archived; a doubt answers
// no row, a failed read refuses the frame. RED CONTROL (master): the hub
// refuses the op. Memory (reads counted), and Postgres under SPOOL_TEST_PG_DSN.
func TestFleetLaneArchivedIssues(t *testing.T) {
	c := &laneReads{}
	r := newWSLanesRig(t, func(o *hub.Options) {
		if m, ok := o.Store.(*store.Memory); ok {
			c.st = m
			o.Store = c.fake()
		}
	})
	ctx, now, is := context.Background(), time.Now().UTC().Truncate(time.Second), r.e.st.(store.Issues)
	pre := strings.ToUpper(uid.New()[:7]) // no other test's prefix: the Postgres run shares one instance
	issue := func(w, prefix, status string, archive bool) string {
		p, err := is.IssuePrefix(ctx, w)
		if prefix != "" { // "" keeps the default prefix
			p, err = is.SetIssuePrefix(ctx, w, prefix+pre)
		}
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
		laneAt(t, r.fleetTokensRig, fmt.Sprintf("c-93%d", i), "box-a", r.opTopic, key, now)
	}
	laneAt(t, r.fleetTokensRig, "c-940", "box-b", r.opTopic, gone, now)
	row := `"agent_box":"box-a","files":[],"topic":"t-1","issue_key":"` + gone + `"}`
	_, err := lanePut(t, r.opBox, `{"agent_id":"c-943","state":"done",`+row)
	_, err2 := lanePut(t, r.otherBox, `{"agent_id":"c-942","state":"live",`+row)
	if err = errors.Join(delErr, err, err2); err != nil {
		t.Fatal(err)
	}
	check("box-a", r.opBox, "box-a", "c-930 wip@,c-931 done@,c-939 onhold@,")
	check("a customer's box, the operator's key", r.otherBox, "box-a", "")
	c.n = 0
	check("box-b", r.opBox, "box-b", "c-940 wip@,")
	laneAt(t, r.fleetTokensRig, "c-941", "box-b", r.opTopic, gone, now)
	check("two lanes, one key", r.opBox, "box-b", "c-940 wip@,c-941 wip@,")
	if c.st != nil && c.n != 2*4 { // a frame: 1 key, the prefixes of 3 workspaces with issues
		t.Errorf("two frames: %d reads, want 8", c.n)
	}
	newWS := func() string {
		w := newTenantID("ar")
		pub, _, _ := ed25519.GenerateKey(nil)
		if err := r.e.st.CreateTenant(ctx, store.Tenant{ID: w, RootPubKey: pub}); err != nil {
			t.Fatal(err)
		}
		return w
	}
	// An archived workspace keeps its keys: R-1 is r.other's and an archived one's, S-1 an archived one's only.
	issue(r.other, "R", "wip", true)
	for i, p := range []string{"R", "S"} {
		w := newWS()
		key := issue(w, p, "wip", p == "S")
		err := r.e.st.(store.OperatorWorkspaces).SetWorkspaceState(ctx, w, true, true, now)
		laneAt(t, r.fleetTokensRig, fmt.Sprintf("c-94%d", 4+i), "box-"+strings.ToLower(p), r.opTopic, key, now)
		_, err2 := lanePut(t, r.otherBox, fmt.Sprintf(`{"agent_id":"c-94%d","state":"live","agent_box":"box-e","files":[],"topic":"t-1","issue_key":%q}`, 6+i, key))
		if err = errors.Join(err, err2); err != nil {
			t.Fatal(err)
		}
	}
	check("an archived workspace shares the key", r.opBox, "box-r", "")
	check("an archived workspace's own key", r.opBox, "box-s", "c-945 wip@,")
	check("a customer's box reads its own workspace only", r.otherBox, "box-e", "c-946 wip@,")
	// Two workspaces on the default prefix: SPL-1 is both's, SPL-2 the first's only.
	d1, d2 := newWS(), newWS()
	laneAt(t, r.fleetTokensRig, "c-948", "box-f", r.opTopic, issue(d1, "", "wip", true), now)
	laneAt(t, r.fleetTokensRig, "c-949", "box-g", r.opTopic, issue(d1, "", "wip", true), now)
	issue(d2, "", "wip", false)
	check("a default key two workspaces handed out", r.opBox, "box-f", "")
	if c.st != nil { // on Postgres other tests' workspaces hand out SPL-2 too
		check("a default key one workspace handed out", r.opBox, "box-g", "c-949 wip@,")
	}
	c.fail = errors.New("planted read failure")
	if _, err := r.opBox.c.Lane(ctx, "archived_issues", "main", []byte(`{"agent_box":"box-a"}`)); c.st != nil && err == nil {
		t.Error("a failed issue read answered a list")
	}
}
