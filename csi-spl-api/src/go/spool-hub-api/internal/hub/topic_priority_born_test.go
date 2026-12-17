package hub_test

import (
	"context"
	"fmt"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// SPL-8291 (rdb 0397, spec 153 3.34; c-001 ruling f6c3db50): the sweep
// (prio-sync) weighs an unstamped issue's creation at a chosen priority as
// its own change, the rule of the trigger and the Memory twin. Its topic
// was set before the issues were created: the issue created at 1 keeps 1
// (prd SPL-8258 shape), the one created at the default 5 follows to 2 (prd
// SPL-8280 shape). The creation never sets the topic: no spread.
// RED CONTROL (master 70a95b442e, ownNewerThan reads the stamp only): the
// dry run lists the chosen issue 1 -> 2.
func TestTopicPrioritySyncKeepsChosenCreation(t *testing.T) {
	r := newFleetTokensRig(t)
	talk := uid.New()
	lobbyTopic(t, r.e, r.op, talk, "## Born\n\nrow")
	ps := r.e.st.(store.TopicPriorityStore)
	if _, err := ps.SetTopicPriority(context.Background(), r.op, talk, 2, "HUM-1", time.Now().Add(-time.Hour)); err != nil {
		t.Fatal(err)
	}
	chosen := issueWithPrio(t, r.e, r.op, r.admin, "created at a chosen 1", talk, 1)
	dflt := issueWithPrio(t, r.e, r.op, r.admin, "created at the default", talk, store.IssuePriorityDefault)
	dry := ownChanges(r, prioSync(t, r, ""))
	if want := fmt.Sprintf("[map[from:5 key:%s to:2 topic:%s workspace:%s]]", dflt, talk, r.op); fmt.Sprint(dry["changes"]) != want {
		t.Errorf("dry run changes %v, want %s", dry["changes"], want)
	}
	wet := prioSync(t, r, "dry_run=0")
	sp, _ := wet["spread"].([]any) // the sweep covers every workspace: other tests' rows are there on Postgres
	for _, x := range sp {
		if m, _ := x.(map[string]any); m["topic"] == talk {
			t.Errorf("a creation spread to its topic: %v", m)
		}
	}
	if got := issuePrio(t, r.e, r.op, r.admin, chosen); got != 1 {
		t.Errorf("chosen creation after the set: prio %d, want 1", got)
	}
	if got := issuePrio(t, r.e, r.op, r.admin, dflt); got != 2 {
		t.Errorf("default creation after the set: prio %d, want 2", got)
	}
}
