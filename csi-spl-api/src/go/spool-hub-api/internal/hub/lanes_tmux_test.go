package hub_test

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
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
	Brief     string `json:"brief"`
	Vendor    string `json:"vendor"`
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

// laneBoxes is the answer's boxes field on path as hum, "<box> <reported_at>
// <fresh>" each; sent is false when the answer has no such field.
func laneBoxes(t *testing.T, r *fleetTokensRig, tid, path, hum string) (got []string, sent bool) {
	t.Helper()
	code, body := call(t, r.e, tid, http.MethodGet, path, hum, nil)
	if code != http.StatusOK {
		t.Fatalf("GET %s: %d %v", path, code, body)
	}
	raw, sent := body["boxes"]
	rows, isList := raw.([]any)
	if sent && !isList {
		t.Fatalf("boxes is %v, want a list", raw)
	}
	for _, x := range rows {
		m := x.(map[string]any)
		if len(m) != 3 {
			t.Errorf("box entry %v, want box, reported_at and fresh only", m)
		}
		got = append(got, fmt.Sprint(m["box"], " ", m["reported_at"], " ", m["fresh"]))
	}
	return got, sent
}

// C230-C236 (SPL-9611): the operator answer names each box and the time of
// its newest report, stale ones too. The hub's clock stands still, so the
// 15-minute edge is exact. RED CONTROL (master): no boxes field at all.
func TestFleetLanesBoxReports(t *testing.T) {
	now := time.Now().UTC().Truncate(time.Second)
	type rep struct {
		box, scope, state string
		age               time.Duration
	}
	const live = "mem_kb=1 live=c-499"
	line := func(box string, age time.Duration, fresh bool) string {
		return fmt.Sprint(box, " ", now.Add(-age).Format(time.RFC3339), " ", fresh)
	}
	for _, tc := range []struct {
		name string
		reps []rep
		want []string
	}{
		{"C230 no BOX-0 row", nil, nil},
		{"C231 a stale box and a fresh one, by box", []rep{{"box-b", live, "live", time.Minute}, {"box-a", live, "live", 3 * time.Hour}},
			[]string{line("box-a", 3*time.Hour, false), line("box-b", time.Minute, true)}},
		{"C232 two reports of one box", []rep{{"box-a", live, "live", 40 * time.Minute}, {"box-a", live, "live", 2 * time.Minute}},
			[]string{line("box-a", 2*time.Minute, true)}},
		{"C233 no live= field", []rep{{"box-a", "mem_kb=1 cli=claude", "live", time.Minute}}, nil},
		{"C234 exactly 15 minutes, and a second more", []rep{{"box-a", live, "live", 15 * time.Minute}, {"box-b", live, "live", 15*time.Minute + time.Second}},
			[]string{line("box-a", 15*time.Minute, true), line("box-b", 15*time.Minute+time.Second, false)}},
		{"C235 a report with no lane", []rep{{"box-a", "mem_kb=1 live=", "live", time.Minute}}, []string{line("box-a", time.Minute, true)}},
		{"C236 a BOX-0 row that is not live", []rep{{"box-a", live, "done", time.Minute}}, nil},
	} {
		t.Run(tc.name, func(t *testing.T) {
			r := newFleetTokensRig(t, func(o *hub.Options) { o.Now = func() time.Time { return now } })
			for _, x := range tc.reps {
				l := store.FleetLane{Fleet: "main", AgentID: "BOX-0", AgentBox: x.box, Scope: x.scope, Topic: store.LaneUnknown,
					IssueKey: store.LaneUnknown, State: x.state, Files: []string{}}
				if _, err := r.e.st.PutFleetLane(context.Background(), r.op, l, x.box, now.Add(-x.age)); err != nil {
					t.Fatal(err)
				}
			}
			got, sent := laneBoxes(t, r, r.op, fleetLanesPath, r.admin)
			if !sent || !slices.Equal(got, tc.want) {
				t.Errorf("boxes %v (sent %v), want %v", got, sent, tc.want)
			}
		})
	}
}

// C237: the workspace route never names a box, though its lane is listed;
// the operator route on the same rows does.
func TestWorkspaceLanesNoBoxReports(t *testing.T) {
	r := newWSLanesRig(t)
	now, box := time.Now(), r.opBox.id
	laneAt(t, r.fleetTokensRig, "c-501", box, r.t1, "", now.Add(-time.Minute))
	boxReport(t, r.fleetTokensRig, box, "mem_kb=1 live=c-501", now.Add(-30*time.Second))
	if v, raw := wsLanes(t, r, r.w1, r.w1Admin, http.StatusOK); len(v.Lanes) != 1 || strings.Contains(raw, box) {
		t.Errorf("w1 lanes %s, want c-501 only and no box name", raw)
	}
	if got, sent := laneBoxes(t, r.fleetTokensRig, r.w1, workspaceLanesPath, r.w1Admin); sent {
		t.Errorf("the workspace route sends boxes %v, want no such field", got)
	}
	if got, _ := laneBoxes(t, r.fleetTokensRig, r.op, fleetLanesPath, r.admin); len(got) != 1 || !strings.HasPrefix(got[0], box+" ") {
		t.Errorf("operator boxes %v, want %s only", got, box)
	}
}

// C255, C256 (spec 153 3.41.4, SPL-9721): an agent with no id that a box
// reports in noid= is its own row under its plain name: live in a window,
// no_window without one, no agent id, no issue; a malformed entry and a stale
// report add none. RED CONTROL (master 3ff4b00a5): no row.
func TestFleetLanesTmuxIdlessAgents(t *testing.T) {
	r := newFleetTokensRig(t)
	now, box := time.Now(), r.opBox.id
	boxReport(t, r, box, "mem_kb=1 noid=claude:ad-hoc:w,grok:grok:n,bad:entry,claude:x:z live=", now.Add(-time.Minute))
	boxReport(t, r, "box-stale", "mem_kb=1 noid=claude:old:w live=", now.Add(-20*time.Minute))
	by, keys := tmuxLanes(t, r, box)
	want := []string{" live norow", " no_window norow"}
	if got := slices.Sorted(slices.Values(keys)); !slices.Equal(got, want) {
		t.Fatalf("C255 rows %q, want %q", got, want)
	}
	for _, l := range by[""] {
		name, vendor := "ad-hoc", "claude"
		if l.State == "no_window" {
			name, vendor = "grok", "grok"
		}
		if l.Brief != name || l.Vendor != vendor || l.PrioLock != "no_discussion" || len(l.Issues) != 0 || l.Workspace != r.op {
			t.Errorf("C255 %s: %+v", l.State, l)
		}
	}
	if _, stale := tmuxLanes(t, r, "box-stale"); len(stale) != 0 {
		t.Errorf("C256 a stale report's agent is listed: %q", stale)
	}
}
