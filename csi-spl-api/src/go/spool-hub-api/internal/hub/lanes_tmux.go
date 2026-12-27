package hub

import (
	"cmp"
	"maps"
	"regexp"
	"slices"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Live means a tmux window (spec 153 3.41, SPL-8683; owner HUM-10, t1
// f11c6364, msg 73d32c18: "stil lthe lanes do not show the real situation on
// the boxes"). Every box writes its load row BOX-0@<box> from its box-stats
// cron (csi-spl-orc spl_lane_box_report, every 5 min), and that row's scope
// ends `live=<the agent ids of the box's live tmux panes>`. That is the box's
// window report: on a box with a fresh full report a live row is Live only
// when its window is in it, a live row with none is no_window, and a window
// with no row is its own row.

const (
	// fleetLaneWindowsFresh: a BOX-0 row older than this is no report (three
	// box-stats ticks).
	fleetLaneWindowsFresh = 15 * time.Minute
	// laneBoxRowID is the box's load row (csi-spl-orc LANE_BOX_ROW_ID).
	laneBoxRowID = "BOX-0"
	// laneBoxScopeCap: the box cuts the load row's scope at 500 characters.
	laneBoxScopeCap = 500
	// laneStateNoWindow: a live row whose box reports no window for it.
	laneStateNoWindow = "no_window"
)

// boxWindows is one box's window report: the lane ids with a live tmux pane,
// when the box read them, whether the list is whole (not cut at 500), and
// whether the report is young enough to decide a lane's state.
type boxWindows struct {
	at    time.Time
	ids   map[string]bool
	full  bool
	fresh bool
	noID  []idlessAgent
}

// idlessAgent is a running agent CLI with no agent id, as its box names it
// (the noid= field, spec 153 3.41.4, SPL-9721).
type idlessAgent struct {
	vendor, name string
	window       bool
}

// fleetLaneBoxJSON is one box and the time of its newest window report, so
// the page can say that a box stopped reporting (spec 153 3.41.2, SPL-9611).
type fleetLaneBoxJSON struct {
	Box        string `json:"box"`
	ReportedAt string `json:"reported_at"`
	Fresh      bool   `json:"fresh"`
	noID       []idlessAgent
}

// laneBoxReports is each box's newest report of any age, from its live BOX-0
// row with a live= field; a box with none is absent.
func laneBoxReports(ls []store.FleetLane) map[string]boxWindows {
	out := map[string]boxWindows{}
	for _, l := range ls {
		if l.AgentID != laneBoxRowID || l.State != store.LaneLive {
			continue
		}
		if cur, seen := out[l.AgentBox]; seen && !l.UpdatedAt.After(cur.at) {
			continue
		}
		if ids, full, ok := laneBoxLiveIDs(l.Scope); ok {
			out[l.AgentBox] = boxWindows{at: l.UpdatedAt, ids: ids, full: full, fresh: l.Age <= fleetLaneWindowsFresh, noID: laneBoxIdless(l.Scope)}
		}
	}
	return out
}

// laneBoxWindows is the fresh ones of reports: a stale report decides no
// lane's state.
func laneBoxWindows(reports map[string]boxWindows) map[string]boxWindows {
	out := map[string]boxWindows{}
	for box, w := range reports {
		if w.fresh {
			out[box] = w
		}
	}
	return out
}

// laneBoxRows is reports as the operator view sends them, in box order.
func laneBoxRows(reports map[string]boxWindows) []fleetLaneBoxJSON {
	out := []fleetLaneBoxJSON{}
	for _, box := range slices.Sorted(maps.Keys(reports)) {
		w := reports[box]
		out = append(out, fleetLaneBoxJSON{Box: box, ReportedAt: w.at.UTC().Format(time.RFC3339), Fresh: w.fresh, noID: w.noID})
	}
	return out
}

// laneBoxLiveIDs reads the lane ids of a load row's live= field; ok false
// when it has none. full is false when the box's cut ended inside live= (500
// characters, live= the last field): its last id is dropped, others may be
// lost.
func laneBoxLiveIDs(scope string) (ids map[string]bool, full, ok bool) {
	fields := strings.Fields(scope)
	for i, f := range fields {
		v, found := strings.CutPrefix(f, "live=")
		if !found {
			continue
		}
		full = len([]rune(scope)) < laneBoxScopeCap || i < len(fields)-1
		parts := strings.Split(v, ",")
		if !full {
			parts = parts[:len(parts)-1]
		}
		ids = map[string]bool{}
		for _, id := range parts {
			if laneIDRe.MatchString(id) {
				ids[id] = true
			}
		}
		return ids, full, true
	}
	return nil, false, false
}

// laneIdlessRe is one agent of noid=: <vendor>:<name>:<w|n>, w = it has a
// tmux window.
var laneIdlessRe = regexp.MustCompile(`^([a-z]{1,16}):([A-Za-z0-9._-]{1,48}):([wn])$`)

// laneBoxIdless reads a load row's noid= field; a malformed entry is dropped.
func laneBoxIdless(scope string) []idlessAgent {
	out := []idlessAgent{}
	for _, f := range strings.Fields(scope) {
		v, found := strings.CutPrefix(f, "noid=")
		if !found {
			continue
		}
		for _, e := range strings.Split(v, ",") {
			if m := laneIdlessRe.FindStringSubmatch(e); m != nil {
				out = append(out, idlessAgent{vendor: m[1], name: m[2], window: m[3] == "w"})
			}
		}
	}
	return out
}

// laneIdlessRows is each agent with no id of the boxes with a fresh report as
// a view row (3.41.4): no agent id, its plain name in brief, no topic, no
// issue, live in a window and no_window without one. It is shown only: no id,
// so no console, no pause and no close reaches it.
func laneIdlessRows(boxes []fleetLaneBoxJSON, now time.Time, tenant string, names map[string]string) []fleetLaneViewJSON {
	out := []fleetLaneViewJSON{}
	for _, b := range boxes {
		at, err := time.Parse(time.RFC3339, b.ReportedAt)
		if err != nil || !b.Fresh {
			continue
		}
		for _, a := range b.noID {
			l := store.FleetLane{AgentBox: b.Box, State: store.LaneLive, UpdatedAt: at, Age: now.Sub(at)}
			if !a.window {
				l.State = laneStateNoWindow
			}
			v := windowOnlyRow(l, nil, tenant, names)
			v.Vendor, v.Brief = a.vendor, a.name
			out = append(out, v)
		}
	}
	return out
}

// laneWindowState is a live lane row's state by its box's report: live when
// its window is in it; no_window when the report is full, written after the
// row and has none; "" when the report cannot tell (no report, a row written
// since, a partial one without it): 3.2's rule then decides.
func laneWindowState(l store.FleetLane, wins map[string]boxWindows) string {
	w, ok := wins[l.AgentBox]
	switch {
	case !ok:
		return ""
	case w.ids[l.AgentID]:
		return store.LaneLive
	case w.full && !l.UpdatedAt.After(w.at):
		return laneStateNoWindow
	}
	return ""
}

// laneActiveState is a row's state in the view and whether it is active: a
// paused lane always (stopped: no burn, no write, spec 179 3.4); a live one
// by its box's report (laneWindowState), else by 3.2's rule (burn within
// fleetLaneBurnFresh or a write within fleetLaneWriteFresh).
func laneActiveState(l store.FleetLane, wins map[string]boxWindows, burn map[[2]string]store.FleetTokenBucket, now time.Time) (string, bool) {
	if !laneIDRe.MatchString(l.AgentID) {
		return "", false
	}
	switch {
	case l.State == store.LanePaused:
		return l.State, true
	case l.State != store.LaneLive:
		return "", false
	}
	if st := laneWindowState(l, wins); st != "" {
		return st, true
	}
	b, burnt := burn[[2]string{l.AgentBox, l.AgentID}]
	return l.State, (burnt && now.Sub(b.Minute) <= fleetLaneBurnFresh) || l.Age <= fleetLaneWriteFresh
}

// laneWindowsOnly is each reported window with no live or paused row of its
// <id>@<box> and no row of it written after the report (a done since: the
// window closed after the box read tmux), as a live lane with no topic and no
// issue, written at the report's time, in box then id order.
func laneWindowsOnly(ls []store.FleetLane, wins map[string]boxWindows, now time.Time) []store.FleetLane {
	held := map[[2]string]bool{}
	for _, l := range ls {
		w, reported := wins[l.AgentBox]
		if l.State == store.LaneLive || l.State == store.LanePaused || (reported && l.UpdatedAt.After(w.at)) {
			held[[2]string{l.AgentBox, l.AgentID}] = true
		}
	}
	out := []store.FleetLane{}
	for _, box := range slices.Sorted(maps.Keys(wins)) {
		w := wins[box]
		for _, id := range slices.Sorted(maps.Keys(w.ids)) {
			if !held[[2]string{box, id}] {
				out = append(out, store.FleetLane{AgentID: id, AgentBox: box, State: store.LaneLive,
					UpdatedAt: w.at, Age: now.Sub(w.at), Files: []string{}})
			}
		}
	}
	return out
}

// windowOnlyRows is each window with no lane row as a view row (3.41).
func windowOnlyRows(windows []store.FleetLane, burn map[[2]string]store.FleetTokenBucket, tenant string, names map[string]string) []fleetLaneViewJSON {
	out := make([]fleetLaneViewJSON, 0, len(windows))
	for _, l := range windows {
		out = append(out, windowOnlyRow(l, burn, tenant, names))
	}
	return out
}

// windowOnlyRow is a window with no lane row as a view row (3.41): no topic,
// no issue, its prio read only, in the operator workspace under its name.
func windowOnlyRow(l store.FleetLane, burn map[[2]string]store.FleetTokenBucket, tenant string, names map[string]string) fleetLaneViewJSON {
	v := fleetLaneRow(l, burn)
	v.NoLaneRow, v.prioHome = true, tenant
	v.Workspace, v.WorkspaceName = tenant, cmp.Or(names[tenant], tenant)
	v.PrioLock = queuedPrioLockNoDiscussion
	if agentid.IsRoleSeat(v.AgentID) {
		v.PrioLock = livePrioLockRoleSeat
	}
	return v
}
