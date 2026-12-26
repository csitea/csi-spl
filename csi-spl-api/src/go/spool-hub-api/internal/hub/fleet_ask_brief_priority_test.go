package hub_test

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
)

// SPL-8975 (spec 150 row B10b, rdb 0413): a queue op whose brief says
// `Priority: 2`, on an ask whose discussion has no priority, ranked at the default 3
// before (SPL-8962 row 69370571, SPL-8972 row 8ec6b88c, n=3). Through the
// real CLI and hub: the queue answer and another box's list carry
// brief_priority 2 and the effective priority 2 from the brief; a re-queue
// with no brief keeps it. The hub refuses brief_priority outside 1..5 or off
// a queue op (a raw frame, past the client's own check), writing nothing.
func TestBoxFleetAskQueueBriefPriority(t *testing.T) {
	_, _, _, _, b, c := boxArchiveRig(t)
	const id = "b8975b89-0000-4000-8000-000000008975"
	path := filepath.Join(t.TempDir(), "brief.md")
	if err := os.WriteFile(path, []byte("# Lane brief\n\nKind: simple_coding\nPriority: 2\nIssue: SPL-8975\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	askCall(t, b, action.AskArgs{Fleet: "main", Op: "put", AskID: id, Kind: "task", From: "c-002@box-b", Discussion: laneDisc1, Summary: "QUEUE spl8975"})
	got := askCall(t, b, action.AskArgs{Fleet: "main", Op: "queue", AskID: id, By: "c-003@box-b", Class: "bug", IssueKey: "SPL-8975", BriefFile: path})
	if r := got.Asks[0]; r.BriefPriority != 2 || r.State != "queued" {
		t.Fatalf("queue answer: %+v", r)
	}
	askCall(t, c, action.AskArgs{Fleet: "main", Op: "queue", AskID: id, By: "c-001@box-c"})
	if r := askCall(t, c, action.AskArgs{Fleet: "main", Role: "orch"}).Asks[0]; r.BriefPriority != 2 || r.Priority != 2 || r.PrioritySource != "brief" {
		t.Fatalf("box-c list: brief_priority %d priority %d (%s), want 2, 2 (brief)", r.BriefPriority, r.Priority, r.PrioritySource)
	}

	const other = "b8975b89-0000-4000-8000-000000008976"
	askCall(t, b, action.AskArgs{Fleet: "main", Op: "put", AskID: other, Kind: "task", From: "c-002@box-b", Summary: "QUEUE refused"})
	for _, tc := range []struct {
		op   string
		body map[string]any
		want string
	}{
		{"queue", map[string]any{"class": "bug", "brief_priority": 6}, "brief_priority must be 1..5"},
		{"queue", map[string]any{"class": "bug", "brief_priority": -1}, "brief_priority must be 1..5"},
		{"ack", map[string]any{"brief_priority": 2}, "queue op only"},
	} {
		tc.body["ask_id"], tc.body["by"] = other, "c-003@box-b"
		raw, _ := json.Marshal(tc.body)
		if _, err := b.c.Ask(context.Background(), tc.op, "main", raw); err == nil || !strings.Contains(err.Error(), tc.want) {
			t.Errorf("%s %s: %v, want %q", tc.op, raw, err, tc.want)
		}
	}
	for _, r := range askCall(t, b, action.AskArgs{Fleet: "main", Role: "orch"}).Asks {
		if r.AskID == other && (r.BriefPriority != 0 || r.State != "open") {
			t.Fatalf("a refused op wrote: %+v", r)
		}
	}
}
