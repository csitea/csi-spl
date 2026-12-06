package hub_test

import (
	"context"
	"net/http"
	"reflect"
	"sort"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Grammar 1.11 (spec 196 section 8, SPL-7387): tags are global. The owner
// (HUM-10, t1 da6aac64): "the search should be able to find any of the
// documents by using the tag:tag-name function in the search omnibox". One
// tag:billing finds the topic tagged billing AND the issue labelled billing,
// both read from the one tag table; another tenant's never.
// CONTROLS: tag: is a bad query on grammar 1.8 (400 bad_query); an
// untagged topic and an issue without the label are not hits; -tag: leaves
// the tagged ones out.
func TestSearchTagFindsEveryKind(t *testing.T) {
	e := newEnv(t, func(o *hub.Options) {
		o.ViewDoor = hub.ViewDoorOff
		o.SearchRatePerMin = 1000
		o.Authorizer = rbac.Fixed(rbac.Developer)
		o.SessionID = func(r *http.Request, _ string) (string, error) { return r.Header.Get("X-Test-Human"), nil }
	})
	ctx, now := context.Background(), time.Now().UTC()
	ta, _ := e.tenant()
	tb, _ := e.tenant()
	is, ts := e.st.(store.Issues), e.st.(store.TopicTagStore)
	issues := map[string]store.Issue{}
	topics := map[string]string{}
	for _, tn := range []string{ta, tb} {
		for _, l := range []string{store.IssueEpicLabel, "billing"} {
			if _, err := is.CreateIssueLabel(ctx, store.IssueLabel{TenantID: tn, LabelID: l, Name: l, CreatedBy: "HUM-1"}, now); err != nil {
				t.Fatal(err)
			}
		}
		ep, err := is.CreateIssue(ctx, store.Issue{Discussions: []string{testDiscussion}, TenantID: tn, Title: "Epic",
			Labels: []string{store.IssueEpicLabel}, TaskID: uuidV4(), CreatedBy: "HUM-1"}, now)
		if err != nil {
			t.Fatal(err)
		}
		it, err := is.CreateIssue(ctx, store.Issue{Discussions: []string{testDiscussion}, TenantID: tn, Title: "Invoice run",
			Labels: []string{"billing"}, TaskID: uuidV4(), CreatedBy: "HUM-1", Parent: ep.Number}, now)
		if err != nil {
			t.Fatal(err)
		}
		issues[tn] = it
		tagged, plain := uuidV4(), uuidV4()
		putMsg(t, e.st, tn, tagged, "tasks", "HUM-1", "box-a", "CLE-07", "the december invoices", now, "")
		putMsg(t, e.st, tn, plain, "tasks", "HUM-1", "box-a", "CLE-07", "lunch plans", now.Add(time.Second), "")
		if _, err := ts.AddTopicTag(ctx, tn, tagged, "#Billing", "HUM-1", now); err != nil {
			t.Fatal(err)
		}
		topics[tn] = tagged
	}
	hits := func(q string) (got map[string][]string) {
		t.Helper()
		code, _, r, raw := searchGet(t, e, ta, q, "", "X-Test-Human", "HUM-3")
		if code != http.StatusOK {
			t.Fatalf("%q: %d %v", q, code, raw)
		}
		got = map[string][]string{}
		for _, row := range r.Groups["topics"].Results {
			got["topics"] = append(got["topics"], row["task_id"].(string))
		}
		for _, row := range r.Groups["issues"].Results {
			got["issues"] = append(got["issues"], row["key"].(string))
		}
		for _, v := range got {
			sort.Strings(v)
		}
		return got
	}
	want := map[string][]string{"topics": {topics[ta]}, "issues": {issues[ta].Key()}}
	for _, q := range []string{"tag:billing", "tag:#Billing", "tag:billing OR tag:none"} {
		if got := hits(q); !reflect.DeepEqual(got, want) {
			t.Errorf("%q: %v, want %v", q, got, want)
		}
	}
	// text and tag: combine: the topic's title has the word, the issue's not
	if got := hits("invoices tag:billing"); !reflect.DeepEqual(got, map[string][]string{"topics": want["topics"]}) {
		t.Errorf("invoices tag:billing: %v, want the topic only", got)
	}
	if got := hits("-tag:billing type:issue,topic"); contains(got["topics"], topics[ta]) || contains(got["issues"], issues[ta].Key()) {
		t.Errorf("-tag:billing still finds the tagged ones: %v", got)
	}
	// the label the issue drops leaves its tag: the update reaches the one table
	none := []string{}
	if _, err := is.UpdateIssue(ctx, ta, issues[ta].Number, store.IssuePatch{Labels: &none}, "HUM-1", now.Add(time.Minute)); err != nil {
		t.Fatal(err)
	}
	if got := hits("tag:billing"); len(got["issues"]) != 0 || !reflect.DeepEqual(got["topics"], want["topics"]) {
		t.Errorf("after the label is dropped: %v, want the topic only", got)
	}
	if code, _, _, raw := searchGet(t, e, ta, "tag:a,b", "", "X-Test-Human", "HUM-3"); code != http.StatusBadRequest || raw["error"] != "bad_query" {
		t.Fatalf("tag:a,b: %d %v, want 400 bad_query", code, raw)
	}
}

func contains(xs []string, x string) bool {
	for _, v := range xs {
		if v == x {
			return true
		}
	}
	return false
}
