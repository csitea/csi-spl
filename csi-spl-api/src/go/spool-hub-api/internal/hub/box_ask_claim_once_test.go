package hub_test

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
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

// SPL-9991 W1: only_queued goes with ack only, and it is refused BEFORE the
// op is dispatched, on every op that does not reach askUpdate's own checks
// (list, put, enqueue, lock-next, pool, category, holds, holds_merge,
// position, a seat release). Once through the CLI action, once as a raw frame
// straight at the hub. Control: the same call without the field answers as
// it did, never with the only_queued refusal.
func TestBoxFleetAskOnlyQueuedAckOnly(t *testing.T) {
	_, _, _, _, home, sat := boxArchiveRig(t)
	const a1 = "a1a1a1a1-0000-4000-8000-000000009992"
	const a2 = "a1a1a1a1-0000-4000-8000-000000009993"
	by := "c-001@box-c"
	cli := []action.AskArgs{
		{Op: "list", Role: "orch"},
		{Op: "put", AskID: a1, Kind: "task", From: "c-002@box-b", Discussion: laneDisc1, Summary: "SPAWN REQUEST j6 cli"},
		{Op: "enqueue", By: by},
		{Op: "lock-next", By: by},
		{Op: "pool", By: by},
		{Op: "category", AskID: a1, By: by},
		{Op: "holds", By: by, Role: "orch"},
		{Op: "holds_merge", By: by, Role: "orch"},
		{Op: "position", AskID: a1, By: by},
		{Op: "release", By: by},
	}
	for _, in := range cli {
		in.Fleet, in.Hub = "main", sat.c
		_, plainErr := action.Ask(context.Background(), sat.cfg, in)
		if plainErr != nil && strings.Contains(plainErr.Error(), "only-queued") {
			t.Fatalf("cli %s without the field: %v", in.Op, plainErr)
		}
		in.OnlyQueued = true
		if _, err := action.Ask(context.Background(), sat.cfg, in); err == nil || !strings.Contains(err.Error(), "--only-queued goes with ack only") {
			t.Errorf("cli %s with --only-queued: want the refusal, got %v", in.Op, err)
		}
	}
	put := `{"ask_id":"` + a2 + `","role":"orch","kind":"task","from":"c-002@box-b","discussion":"` + laneDisc1 + `","summary":"SPAWN REQUEST j6 raw"}`
	raw := map[string]string{
		"list":        `{"role":"orch","all":true}`,
		"put":         put,
		"enqueue":     `{"by":"` + by + `"}`,
		"lock-next":   `{"by":"` + by + `"}`,
		"pool":        `{"by":"` + by + `"}`,
		"category":    `{"ask_id":"` + a1 + `","by":"` + by + `"}`,
		"holds":       `{"by":"` + by + `","role":"orch","holds":{}}`,
		"holds_merge": `{"by":"` + by + `","role":"orch","holds":{}}`,
		"position":    `{"ask_id":"` + a1 + `","by":"` + by + `"}`,
		"release":     `{"by":"` + by + `"}`,
	}
	for op, body := range raw {
		withField := body[:len(body)-1] + `,"only_queued":true}`
		if _, err := home.c.Ask(context.Background(), op, "main", json.RawMessage(withField)); err == nil || !strings.Contains(err.Error(), "only_queued goes with an ack only") {
			t.Errorf("hub %s with only_queued: want 400 bad_frame, got %v", op, err)
		}
		if _, err := home.c.Ask(context.Background(), op, "main", json.RawMessage(body)); err != nil && strings.Contains(err.Error(), "only_queued") {
			t.Fatalf("hub %s without the field: %v", op, err)
		}
	}
	// the control put above landed: a valid put is never refused by the check
	if as := askCall(t, home, action.AskArgs{Fleet: "main", Op: "list", Role: "orch"}).Asks; !hasAsk(as, a2) {
		t.Fatalf("the plain raw put did not land: %+v", as)
	}
	// a body that is no object, or an only_queued that is false, answers as before
	for op, body := range map[string]string{
		"put":     `"not an object"`,
		"release": `[]`,
		"list":    `{"role":"orch","only_queued":false}`,
	} {
		_, err := home.c.Ask(context.Background(), op, "main", json.RawMessage(body))
		if err != nil && strings.Contains(err.Error(), "only_queued") {
			t.Fatalf("hub %s %s: %v", op, body, err)
		}
	}
	if _, err := home.c.Ask(context.Background(), "put", "main", json.RawMessage(`"not an object"`)); err == nil || !strings.Contains(err.Error(), "ask must be an ask object") {
		t.Fatalf("put of no object: want its own text, got %v", err)
	}
}

func hasAsk(as []hub.AskRow, id string) bool {
	for _, a := range as {
		if a.AskID == id {
			return true
		}
	}
	return false
}
