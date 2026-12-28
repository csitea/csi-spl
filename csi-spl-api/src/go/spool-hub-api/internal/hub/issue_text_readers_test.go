package hub_test

import (
	"context"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// SPL-9355 row P2-03b (spec 135 sections 14.5 and 14.6): what reads an issue's
// description reads its set fields too. RED CONTROL: issueText and
// issueTextShown answering the description alone fail each test here and
// TestScheduledTaskReadsIssueFields.

func TestSearchReadsIssueFields(t *testing.T) {
	e := newEnv(t, func(o *hub.Options) {
		o.ViewDoor, o.SearchRatePerMin, o.Authorizer = hub.ViewDoorOff, 1000, rbac.Fixed(rbac.Developer)
	})
	tid, _ := e.tenant()
	talk := uid.New()
	if _, err := e.st.(store.Issues).CreateIssue(context.Background(), store.Issue{TenantID: tid, Title: "Plain", Kind: store.IssueKindEpic,
		Discussions: []string{testDiscussion}, TaskID: uid.New(), CreatedBy: "HUM-1",
		IssueFields: store.IssueFields{AttrContext: "the walrus of SPL-777, see /t/" + talk, DodDeploy: "narwhal"}}, time.Now().UTC()); err != nil {
		t.Fatal(err)
	}
	// An unset field is never a hit; a plain query stays on key and title (SPL-7188).
	for q, want := range map[string]int{"type:issue walrus": 1, "type:issue SPL-777": 1, "type:issue " + talk: 1, "type:issue narwhal": 1,
		"type:issue defined": 0, "walrus": 0} {
		if code, _, r, _ := searchGet(t, e, tid, q, ""); code != http.StatusOK || len(r.Groups["issues"].Results) != want {
			t.Errorf("%q: %d %v, want %d hit(s)", q, code, r.Groups["issues"].Results, want)
		}
	}
}

func TestIssueCreateLinksFromFields(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	dev := seat(t, e, tid, rbac.Developer)
	inDesc, inField := uid.New(), uid.New()
	lobbyTopic(t, e, tid, inDesc, "named in the description")
	lobbyTopic(t, e, tid, inField, "named in a field")
	for _, c := range []struct {
		body obj
		want []string
	}{
		{obj{"title": "field only", "attr_context": "from /t/" + inField}, []string{inField}},
		{obj{"title": "both", "attr_anchor": "/t/" + inField, "description": "Source: /t/" + inDesc}, []string{inDesc, inField}},
		{obj{"title": "the same twice", "attr_anchor": "/t/" + inDesc, "description": "Source: /t/" + inDesc}, []string{inDesc}},
	} {
		c.body["discussions"] = nil
		_, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, c.body)
		got := map[any]bool{}
		if out["error"] == nil {
			for _, d := range discussionsOf(t, issueOf(t, out)) {
				got[d["task_id"]] = true
			}
		}
		if len(got) != len(c.want) || !got[c.want[0]] || !got[c.want[len(c.want)-1]] {
			t.Errorf("%s: links %v (%v), want %v", c.body["title"], got, out["error"], c.want)
		}
	}
}

func TestCalendarDeadlineReadsIssueFields(t *testing.T) {
	e := rbacEnv(t)
	tid, _ := e.tenant()
	dev := seat(t, e, tid, rbac.Developer)
	lines := "Intro\nContext / Why: walrus\nType & Priority: Bug, prio 2\nDefinition of Done:\n- AC verified: seen"
	want := map[any]string{}
	for text, body := range map[string]obj{
		"Context / Why: walrus of SPL-777\nAC verified: seen": {"attr_context": "walrus of SPL-777", "dod_ac": "seen"},
		// a line of the description that says it already is not shown twice
		lines + "\n\nScope & Non-Goals: only this": {"description": lines, "attr_context": "walrus", "attr_type": "Bug", "dod_ac": "seen", "attr_scope": "only this"},
		"words alone\n": {"description": "words alone\n"},
	} {
		body["title"], body["kind"], body["deadline"] = "Due", "epic", "2026-10-07T15:00:00Z"
		_, out := call(t, e, tid, http.MethodPost, "/v1/issues", dev, body)
		want[issueOf(t, out)["key"]] = text
	}
	_, out := call(t, e, tid, http.MethodGet, calWeekQuery, dev, nil)
	list := out["events"].([]any)
	if len(list) != len(want) {
		t.Fatalf("range: %v", out)
	}
	for _, x := range list {
		if d := x.(obj); d["description"] != want[d["id"]] {
			t.Errorf("deadline text %q, want %q", d["description"], want[d["id"]])
		}
	}
}
