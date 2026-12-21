package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 153 3.41 (SPL-8683): on a box whose BOX-0 row carries a fresh tmux
// report (live=), a lane is Live only with its window, a live row with none
// is no_window, and a window with no row is its own row. RED CONTROL
// (master 75c9c4de87): C206's c-401 was absent, C207's c-402 was live and
// C209's c-404 / c-405 were not listed live.

type tmuxLaneRow struct {
	AgentID   string `json:"agent_id"`
	AgentBox  string `json:"agent_box"`
	State     string `json:"state"`
	NoLaneRow bool   `json:"no_lane_row"`
	Issues    []any  `json:"issues"`
	Workspace string `json:"workspace"`
	WsName    string `json:"workspace_name"`
	PrioLock  string `json:"prio_lock"`
	UpdatedAt string `json:"updated_at"`
}

// tmuxLanes is the operator view's rows of box, "<id> <state>[ norow]" each.
func tmuxLanes(t *testing.T, r *fleetTokensRig, box string) (map[string][]tmuxLaneRow, []string) {
	t.Helper()
	code, body := call(t, r.e, r.op, http.MethodGet, fleetLanesPath, r.admin, nil)
	if code != http.StatusOK {
		t.Fatalf("GET %s: %d %v", fleetLanesPath, code, body)
	}
	raw, _ := json.Marshal(body)
	var v struct {
		Lanes []tmuxLaneRow `json:"lanes"`
	}
	if err := json.Unmarshal(raw, &v); err != nil {
		t.Fatal(err)
	}
	by, keys := map[string][]tmuxLaneRow{}, []string{}
	for _, l := range v.Lanes {
		if l.AgentBox != box {
			continue
		}
		k := l.AgentID + " " + l.State
		if l.NoLaneRow {
			k += " norow"
		}
		by[l.AgentID] = append(by[l.AgentID], l)
		keys = append(keys, k)
	}
	return by, keys
}

// boxReport stores box's BOX-0 load row with scope, written at.
func boxReport(t *testing.T, r *fleetTokensRig, box, scope string, at time.Time) {
	t.Helper()
	l := store.FleetLane{Fleet: "main", AgentID: "BOX-0", AgentBox: box, Scope: scope, Topic: store.LaneUnknown,
		IssueKey: store.LaneUnknown, State: "live", Files: []string{}}
	if _, err := r.e.st.PutFleetLane(context.Background(), r.op, l, box, at); err != nil {
		t.Fatalf("BOX-0@%s: %v", box, err)
	}
}

func laneDoneAt(t *testing.T, r *fleetTokensRig, agent, box string, at time.Time) {
	t.Helper()
	l := store.FleetLane{Fleet: "main", AgentID: agent, AgentBox: box, Topic: store.LaneUnknown, IssueKey: store.LaneUnknown,
		State: "done", Files: []string{}}
	if _, err := r.e.st.PutFleetLane(context.Background(), r.op, l, box, at); err != nil {
		t.Fatal(err)
	}
}

func hasKey(keys []string, k string) bool {
	for _, x := range keys {
		if x == k {
			return true
		}
	}
	return false
}

// C206-C210: a full fresh report. Every row carries the workspace's display
// name, a window row too.
func TestFleetLanesTmuxFullReport(t *testing.T) {
	r := newFleetTokensRig(t)
	now := time.Now()
	box, name := r.opBox.id, "Operator Name"
	if err := r.e.st.(store.TenantSettings).SetTenantConfig(context.Background(), r.op, store.TenantConfigPatch{DisplayName: &name}); err != nil {
		t.Fatal(err)
	}
	laneAt(t, r, "c-401", box, "", "", now.Add(-3*time.Hour))   // C206: window, old, no burn
	laneAt(t, r, "c-402", box, "", "", now.Add(-4*time.Minute)) // C207: no window, written before the report
	laneDoneAt(t, r, "c-405", box, now.Add(-10*time.Minute))    // C209: done before the report, window open
	boxReport(t, r, box, "mem_kb=1 cli=claude live=c-401,c-404,c-405,c-406", now.Add(-2*time.Minute))
	laneAt(t, r, "c-403", box, "", "", now.Add(-time.Minute)) // C208: written after the report
	laneDoneAt(t, r, "c-406", box, now.Add(-30*time.Second))  // C210: done after the report
	m := now.UTC().Truncate(time.Minute)
	if _, err := r.push(t, r.opBox, tokSample{agent: "c-402", vendor: "claude", minute: m.Add(-time.Minute), in: 10, out: 1}); err != nil {
		t.Fatal(err)
	}

	by, keys := tmuxLanes(t, r, box)
	// The exact rows: C210's c-406 (done after the report) is its ended row
	// only, and the BOX-0 load row is no lane.
	want := []string{"c-401 live", "c-402 no_window", "c-403 live", "c-404 live norow", "c-405 ended", "c-405 live norow", "c-406 ended"}
	if got := slices.Sorted(slices.Values(keys)); !slices.Equal(got, want) {
		t.Errorf("rows %v, want exactly %v", got, want)
	}
	for id, rows := range by {
		for _, l := range rows {
			if l.Workspace != r.op || l.WsName != name {
				t.Errorf("%s %s: workspace %q named %q, want %q named %q", id, l.State, l.Workspace, l.WsName, r.op, name)
			}
		}
	}
	for _, l := range by["c-404"] {
		if len(l.Issues) != 0 || l.PrioLock != "no_discussion" || l.UpdatedAt == "" {
			t.Errorf("C209 window row: %+v", l)
		}
	}
}

// C211, C212: a stale report, one with no live= field, and a partial one
// keep 3.2's rule; the full twin of C212 marks no_window.
func TestFleetLanesTmuxNoOrPartialReport(t *testing.T) {
	now := time.Now()
	full := "mem_kb=1 live=c-499"
	partial := "mem_kb=1 live=" + strings.Repeat("c-499,", 100)
	partial = partial[:500]
	for _, tc := range []struct {
		name, scope string
		age         time.Duration
		want        []string // c-407's keys
	}{
		{"stale report", full, 20 * time.Minute, nil},
		{"no live= field", "mem_kb=1 cli=claude", time.Minute, nil},
		{"partial report", partial, time.Minute, nil},
		{"full twin", full, time.Minute, []string{"c-407 no_window"}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			r := newFleetTokensRig(t)
			box := r.opBox.id
			laneAt(t, r, "c-407", box, "", "", now.Add(-3*time.Hour))
			boxReport(t, r, box, tc.scope, now.Add(-tc.age))
			_, keys := tmuxLanes(t, r, box)
			got := []string{}
			for _, k := range keys {
				if strings.HasPrefix(k, "c-407 ") {
					got = append(got, k)
				}
			}
			if strings.Join(got, ",") != strings.Join(tc.want, ",") {
				t.Errorf("c-407 rows %v, want %v (all rows %v)", got, tc.want, keys)
			}
			if tc.name != "full twin" && hasKey(keys, "c-499 live norow") != (tc.name == "partial report") {
				t.Errorf("window rows %v: a partial report lists its ids, a stale or absent one none", keys)
			}
		})
	}
}
