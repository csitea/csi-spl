package hub_test

import (
	"context"
	"net/http"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// SPL-8677 (owner HUM-10, t1 5f8f3c32, msgs 801c58c3 and 7aa035fc): a
// queued row whose discussion is a topic of another workspace, which keeps
// it at 1, while the operator workspace keeps a stale 5 for the same uuid.
// Memory, and Postgres under SPOOL_TEST_PG_DSN.
//
//   - C1: the row reads 5 from its discussion: the operator workspace's
//     own row, never the home workspace's 1 (SPL-5905 / C417: a workspace
//     owner never reorders the operator queue).
//   - C2: the operator admin gets the control, prio_via "ask"; the PUT of
//     the ask's own priority answers 200 and the row then reads that
//     priority from the ask itself, over the stale 5.
//   - C3: a product owner keeps the lock other_workspace and its title, no
//     prio_via, and the PUT answers 403.
//
// RED CONTROL (origin/master 75c9c4de87): C2 finds prio_set false, lock
// other_workspace.
func TestLanesQueuedPrioViaAsk(t *testing.T) {
	r := newOrderRig(t)
	ctx := context.Background()
	home, _ := r.e.tenant()
	disc := uid.New()
	lobbyTopic(t, r.e, home, disc, "## Home topic\n\nof another workspace")
	ps := r.e.st.(store.TopicPriorityStore)
	for tn, p := range map[string]int{home: 1, r.op: 5} {
		if _, err := ps.SetTopicPriority(ctx, tn, disc, p, "HUM-10", r.t0); err != nil {
			t.Fatal(err)
		}
	}
	ask := r.queue(t, "feature", disc)
	l, ok := queuedRowOf(getQueuedLanes(t, r, r.admin), ask)
	if !ok || l.Priority != 5 || l.PrioritySource != store.AskPrioDiscussion {
		t.Fatalf("C1: %+v (found %v), want 5 from the operator workspace's own discussion row", l, ok)
	}
	if !l.PrioSet || l.PrioLock != "" || l.PrioVia != "ask" {
		t.Fatalf("C2 admin: set %v lock %q via %q, want set, no lock, via ask", l.PrioSet, l.PrioLock, l.PrioVia)
	}
	if code, out := r.prio(t, r.admin, ask, map[string]any{"priority": 4}); code != http.StatusOK {
		t.Fatalf("C2 PUT the ask's priority: %d %v", code, out)
	}
	if l, ok = queuedRowOf(getQueuedLanes(t, r, r.admin), ask); !ok || l.Priority != 4 || l.PrioritySource != store.AskPrioOwn {
		t.Errorf("C2 after: %+v (found %v), want 4 from the ask's own priority", l, ok)
	}
	po := seat(t, r.e, r.op, rbac.ProductOwner)
	if l, ok = queuedRowOf(getQueuedLanes(t, r, po), ask); !ok || l.PrioSet || l.PrioLock != "other_workspace" || l.PrioVia != "" {
		t.Errorf("C3 product owner: %+v (found %v), want the lock other_workspace", l, ok)
	}
	if code, _ := r.prio(t, po, ask, map[string]any{"priority": 1}); code != http.StatusForbidden {
		t.Errorf("C3 the PUT answered the product owner %d, want 403", code)
	}
}
