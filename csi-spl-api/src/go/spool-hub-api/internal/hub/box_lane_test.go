package hub_test

import (
	"context"
	"encoding/json"
	"slices"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
)

// CLE-77920 (specs/058 G4): two machines' boxes share one lane map through
// the real front end (action.Lane == `spool lane`). Each machine sees the
// other's lanes, which `git worktree list` never could; the hub records the
// writing box from the session; a malformed frame is refused before the store.

type laneOut struct {
	Fleet string        `json:"fleet"`
	Lanes []hub.LaneRow `json:"lanes"`
}

func laneCall(t *testing.T, b *box, in action.LaneArgs) laneOut {
	t.Helper()
	in.Hub = b.c
	raw, err := action.Lane(context.Background(), b.cfg, in)
	if err != nil {
		t.Fatalf("lane %+v: %v", in, err)
	}
	var out laneOut
	if err := json.Unmarshal(raw, &out); err != nil {
		t.Fatalf("answer %s: %v", raw, err)
	}
	return out
}

func TestBoxFleetLaneMap(t *testing.T) {
	e, tid, _, _, home, sat := boxArchiveRig(t)

	if got := laneCall(t, home, action.LaneArgs{Fleet: "main"}); got.Fleet != "main" || len(got.Lanes) != 0 {
		t.Fatalf("empty map: %+v", got)
	}
	got := laneCall(t, home, action.LaneArgs{Fleet: "main", Agent: "CLE-77920", Box: "box-b", Repo: "csi-spl",
		Branch: "CLE-77920-lane-map", Scope: "lane map", Files: []string{"csi-spl-orc/src/bash/run/spl-lane-map.func.sh"}, Topic: laneDisc1, Issue: "SPL-1"})
	if len(got.Lanes) != 1 || got.Lanes[0].State != "live" || got.Lanes[0].WriterBox != "box-b" {
		t.Fatalf("home put (state defaults to live, box from the session): %+v", got)
	}
	laneCall(t, sat, action.LaneArgs{Fleet: "main", Agent: "CLE-100001", Box: "box-c", Repo: "csi-spl",
		Files: []string{"csi-spl-orc/src/bash/run/spl-lane-map.func.sh"}, Topic: laneDisc2, Issue: "SPL-2"})

	// the home box reads the satellite's lane, and the other way round
	for _, b := range []*box{home, sat} {
		m := laneCall(t, b, action.LaneArgs{Fleet: "main"})
		if len(m.Lanes) != 2 {
			t.Fatalf("both machines' lanes: %+v", m)
		}
		seen := map[string]string{}
		for _, l := range m.Lanes {
			seen[l.AgentID] = l.AgentBox + "/" + l.WriterBox
		}
		if seen["CLE-77920"] != "box-b/box-b" || seen["CLE-100001"] != "box-c/box-c" {
			t.Fatalf("rows: %v", seen)
		}
	}

	// exit-clean on the home box flips its row, written from either box
	laneCall(t, home, action.LaneArgs{Fleet: "main", Agent: "CLE-77920", Box: "box-b", Topic: laneDisc1, Issue: "SPL-1", State: "done"})
	m := laneCall(t, sat, action.LaneArgs{Fleet: "main"})
	if len(m.Lanes) != 2 || m.Lanes[0].AgentID != "CLE-100001" || m.Lanes[1].State != "done" {
		t.Fatalf("done row sorts after live: %+v", m)
	}

	// refusals: the client checks, and the hub checks a raw frame too
	for _, in := range []action.LaneArgs{
		{Fleet: "Main"},
		{Fleet: "main", Agent: "cle-1", Box: "box-b"},
		{Fleet: "main", Agent: "CLE-1", Box: ""},
		{Fleet: "main", Agent: "CLE-1", Box: "box-b", State: "gone"},
		{Fleet: "main", Agent: "CLE-1", Box: "box-b", Scope: "two\nlines"},
	} {
		in.Hub = home.c
		if _, err := action.Lane(context.Background(), home.cfg, in); err == nil {
			t.Fatalf("accepted %+v", in)
		}
	}
	if _, err := home.c.Lane(context.Background(), "drop", "main", nil); err == nil {
		t.Fatalf("hub accepted lane_op drop")
	}
	if _, err := home.c.Lane(context.Background(), "put", "main", json.RawMessage(`{"agent_id":"CLE-1","agent_box":"box-b","state":"gone"}`)); err == nil {
		t.Fatalf("hub accepted state gone")
	}
	if _, err := home.c.Lane(context.Background(), "put", "main", json.RawMessage(`"not an object"`)); err == nil {
		t.Fatalf("hub accepted a non-object lane")
	}
	if ls, _ := e.st.ListFleetLanes(context.Background(), tid, "main", time.Now()); len(ls) != 2 {
		t.Fatalf("a refusal wrote: %+v", ls)
	}
}

// TestBoxFleetLaneListState (SPL-4630): done rows were 88 % of a fleet's
// lane read, so the map asks the live rows only. 2 done + 1 live: a list with
// state live answers the 1 live row, state done the 2, no state all 3 (a hub
// before this, and LANE_ALL=1); a state other than live or done is refused.
// Memory, and Postgres under SPOOL_TEST_PG_DSN (PRE_PUSH_TIER=full).
func TestBoxFleetLaneListState(t *testing.T) {
	_, _, _, _, home, _ := boxArchiveRig(t)
	for _, l := range []struct{ id, state string }{{"c-101", "done"}, {"c-102", "live"}, {"c-103", "done"}} {
		laneCall(t, home, action.LaneArgs{Fleet: "main", Agent: l.id, Box: "box-b", Repo: "csi-spl", Topic: laneDisc1,
			Issue: "SPL-1", State: l.state})
	}
	for _, c := range []struct {
		state string
		want  []string
	}{{"live", []string{"c-102"}}, {"done", []string{"c-101", "c-103"}}, {"", []string{"c-101", "c-102", "c-103"}}} {
		m := laneCall(t, home, action.LaneArgs{Fleet: "main", ListState: c.state})
		got := []string{}
		for _, l := range m.Lanes {
			if c.state != "" && l.State != c.state {
				t.Errorf("state %q listed a %s row: %+v", c.state, l.State, l)
			}
			got = append(got, l.AgentID)
		}
		slices.Sort(got)
		if !slices.Equal(got, c.want) {
			t.Errorf("state %q listed %v, want %v", c.state, got, c.want)
		}
	}
	for _, raw := range []string{`{"state":"gone"}`, `"live"`} {
		if out, err := home.c.Lane(context.Background(), "list", "main", json.RawMessage(raw)); err == nil {
			t.Errorf("hub listed with lane %s: %s", raw, out)
		}
	}
}

// TestBoxFleetLanePhase (spec 206 R13, F4, SPL-7811): a lane row carries a
// phase, build (default), wait-review, wait-go or wait-land, so the box
// limit can count only the lanes that build (R14a). The state stays live, so
// the lane map (state live) still sees a waiting lane's files (S7).
//   - a put of wait-land is stored and listed, state still live;
//   - a new row with no phase reads build;
//   - a put with no phase keeps the stored phase (a re-put of the row by the
//     spawn path or the map never resets a wait);
//   - landed (rdb 0400, SPL-8319: the lane's sha is on master, it waits
//     for its ACCEPTED) is stored like the waits, on Postgres too (the CHECK);
//   - wait-gate (rdb 0452, SPL-8958: the lane's gate waits for a box slot)
//     is stored like the waits, on Postgres too (the CHECK);
//   - every answer carries phase_since (rdb 0452) and phase_age_s: kept by
//     a re-put with no phase, stamped again by a change;
//   - a put of build turns it back; a phase outside the six is refused.
//
// Raw frames, as an older box or the R14a writer sends them, then the action
// (spool lane --phase). Memory, and
// Postgres under SPOOL_TEST_PG_DSN (PRE_PUSH_TIER=full).
func TestBoxFleetLanePhase(t *testing.T) {
	_, _, _, _, home, sat := boxArchiveRig(t)
	ctx := context.Background()
	put := func(body string) map[string]any {
		t.Helper()
		raw, err := home.c.Lane(ctx, "put", "main", json.RawMessage(body))
		if err != nil {
			t.Fatalf("put %s: %v", body, err)
		}
		ls, _ := archiveAnswer(t, raw)["lanes"].([]any)
		if len(ls) != 1 {
			t.Fatalf("put %s answered %s", body, raw)
		}
		return ls[0].(map[string]any)
	}
	listed := func(b *box, agent string) map[string]any {
		t.Helper()
		raw, err := b.c.Lane(ctx, "list", "main", json.RawMessage(`{"state":"live"}`))
		if err != nil {
			t.Fatalf("list: %v", err)
		}
		ls, _ := archiveAnswer(t, raw)["lanes"].([]any)
		for _, l := range ls {
			if r := l.(map[string]any); r["agent_id"] == agent {
				return r
			}
		}
		t.Fatalf("live list lost %s: %s", agent, raw)
		return nil
	}
	row := `{"agent_id":"c-201","agent_box":"box-b","repo":"csi-spl","files":["a/b.sh"],"topic":"` + laneDisc1 + `","issue_key":"SPL-1","state":"live"`

	if got := put(row + `,"phase":"wait-land"}`); got["phase"] != "wait-land" || got["state"] != "live" {
		t.Fatalf("a put of wait-land: phase %v state %v, want wait-land live", got["phase"], got["state"])
	}
	other := `{"agent_id":"c-202","agent_box":"box-b","repo":"csi-spl","topic":"` + laneDisc2 + `","issue_key":"SPL-2","state":"live"}`
	if got := put(other); got["phase"] != "build" {
		t.Fatalf("a new row with no phase: phase %v, want build", got["phase"])
	}
	for _, b := range []*box{home, sat} {
		if got := listed(b, "c-201"); got["phase"] != "wait-land" || got["state"] != "live" {
			t.Fatalf("listed: phase %v state %v, want wait-land live (S7: a waiting lane stays on the live map)", got["phase"], got["state"])
		}
	}
	since := listed(home, "c-201")["phase_since"]
	if s, _ := since.(string); s == "" {
		t.Fatalf("a listed row has no phase_since: %v", listed(home, "c-201"))
	}
	if got := put(row + `}`); got["phase"] != "wait-land" || got["phase_since"] != since {
		t.Fatalf("a re-put with no phase reset the wait: phase %v since %v, want wait-land since %v", got["phase"], got["phase_since"], since)
	}
	for _, p := range []string{"wait-gate", "wait-review", "wait-go", "landed", "build"} {
		if got := put(row + `,"phase":"` + p + `"}`); got["phase"] != p {
			t.Fatalf("a put of %s: phase %v", p, got["phase"])
		}
	}
	if out, err := home.c.Lane(ctx, "put", "main", json.RawMessage(row+`,"phase":"parked"}`)); err == nil {
		t.Fatalf("hub stored phase parked: %s", out)
	}
	if got := listed(home, "c-201"); got["phase"] != "build" {
		t.Fatalf("a refused phase wrote: phase %v", got["phase"])
	}

	// the action (spool lane --phase): sends it, "" sends none, a bad one is refused before the hub
	in := action.LaneArgs{Fleet: "main", Agent: "c-201", Box: "box-b", Repo: "csi-spl", Topic: laneDisc1, Issue: "SPL-1"}
	in.Phase = "wait-go"
	if got := laneCall(t, home, in); got.Lanes[0].Phase != "wait-go" {
		t.Fatalf("action put of wait-go: %+v", got.Lanes[0])
	}
	in.Phase = ""
	if got := laneCall(t, home, in); got.Lanes[0].Phase != "wait-go" {
		t.Fatalf("action re-put with no phase: %+v", got.Lanes[0])
	}
	in.Phase, in.Hub = "parked", home.c
	if _, err := action.Lane(ctx, home.cfg, in); err == nil {
		t.Fatalf("action accepted phase parked")
	}
}
