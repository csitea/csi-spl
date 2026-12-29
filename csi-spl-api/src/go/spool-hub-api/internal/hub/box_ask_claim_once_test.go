package hub_test

import (
	"context"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
)

// SPL-9991 (spec 157 4.19.6, row J6) through the real front end (`spool ask
// ack --only-queued`): the first claim of a queued row wins, a second claim
// by the SAME id is 409 ask_held naming the holder; an ack without the field
// repeats as before; the field goes with ack only.
func TestBoxFleetAskClaimOnce(t *testing.T) {
	_, _, _, _, home, sat := boxArchiveRig(t)
	const a1 = "a1a1a1a1-0000-4000-8000-000000009991"
	askCall(t, home, action.AskArgs{Fleet: "main", Op: "put", AskID: a1, Kind: "task", From: "c-002@box-b", Discussion: laneDisc1, Summary: "SPAWN REQUEST j6"})
	askCall(t, sat, action.AskArgs{Fleet: "main", Op: "queue", AskID: a1, By: "c-001@box-c", IssueKey: "SPL-1", Class: "feature"})
	claim := action.AskArgs{Fleet: "main", Op: "ack", AskID: a1, By: "c-001@box-c", OnlyQueued: true}
	if r := askCall(t, sat, claim).Asks[0]; r.State != "acked" || r.AckedBy != "c-001@box-c" {
		t.Fatalf("first claim: %+v", r)
	}
	odRefused(t, sat, claim, "held by c-001@box-c")
	plain := claim
	plain.OnlyQueued = false
	if r := askCall(t, sat, plain).Asks[0]; r.State != "acked" {
		t.Fatalf("an old caller's repeated ack: %+v", r)
	}
	bad := claim
	bad.Op = "done"
	if _, err := action.Ask(context.Background(), sat.cfg, bad); err == nil || !strings.Contains(err.Error(), "--only-queued goes with ack only") {
		t.Fatalf("only-queued on done: %v", err)
	}
}
