package store

import (
	"fmt"
	"slices"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
)

// judge says whether workspace ws may seat the agents of next on box, where had
// sits already (spec 199 2.5 and 3.2, row B1b part 2b, SPL-7152): nil, or a
// *ErrClusterShareExceeded when the rule holds one of the new agents. dedicated:
// ws's OWN pin of box is dedicated, so it is another machine than a pool box of
// that name. note is for the log, "" unless a hold was let go because its
// numbers rest on missing data, which never refuses anybody: with a use of ws's
// own the agent is admitted, and a debt to a workspace of unknown use is left
// out and the rule asked again, so that a measured debt behind it still holds.
//
// It reads no database and takes no lock. NOTHING calls it yet: its call in
// SetRoster of both stores is the next change.
func (m ClusterShareMeasure) judge(ws, box string, dedicated bool, had, next []string) (note string, err error) {
	if !m.Pool || !m.Boxes[box] || dedicated {
		return "", nil
	}
	unit, load := m.Board.Unit(ws), m.Load()
	load.Waiting = append(slices.Clone(m.Waiting), ClusterShareWaiting{WorkspaceID: ws}) // 2.6
	for _, a := range newShareAgents(had, next) {
		ask := ClusterShareAsk{WorkspaceID: ws, AgentID: a}
		for v := m.Board.Verdict(ask, load); !v.Admit; v = m.Board.Verdict(ask, load) {
			on := m.missingData(ws, v)
			if on == "" {
				l := m.Board.Limits[unit]
				return "", &ErrClusterShareExceeded{Workspace: ws, Reason: v.Reason, MinPct: l.MinPct, MaxPct: l.MaxPct,
					UsedPct: load.UsedPct[unit], Window: m.windowText(ws)}
			}
			if !strings.Contains(note, on) {
				note += fmt.Sprintf("; cluster share: %s admitted, its %s rests on missing data%s", ws, v.Reason, on)
			}
			if m.Units[unit].Estimated {
				break
			}
			owed := m.Board.Unit(v.OwedTo)
			load.Waiting = slices.DeleteFunc(load.Waiting, func(w ClusterShareWaiting) bool { return m.Board.Unit(w.WorkspaceID) == owed })
		}
		load.UsedPct[unit] += m.LanePct // Pending for the ones after it: 2.5 asks about Used before the new lane
	}
	return strings.TrimPrefix(note, "; "), nil
}

// newShareAgents is the agents of next that are not in had, each once and with
// no "@<box>". No role seat, and as in overVendorCap nothing that is no agent.
func newShareAgents(had, next []string) []string {
	var out []string
	seen := map[string]bool{}
	for _, a := range had {
		id, _ := agentid.SplitAtBox(a)
		seen[id] = true
	}
	for _, a := range next {
		id, _ := agentid.SplitAtBox(a)
		if !seen[id] && agentid.Kind(id) != "" && !agentid.IsRoleSeat(id) {
			out = append(out, id)
		}
		seen[id] = true
	}
	return out
}

// missingData names the Estimated uses hold v of ws rests on, its own and that of
// the workspace the min is owed to; "" when both are measured.
func (m ClusterShareMeasure) missingData(ws string, v ClusterShareVerdict) (on string) {
	for _, id := range []string{ws, v.OwedTo} {
		if u := m.Board.Unit(id); id != "" && m.Units[u].Estimated {
			on += fmt.Sprintf("; workspace %s has no lane usage from %s", id, strings.Join(m.Silent[u], ", "))
		}
	}
	return on
}

// windowText is ws's window in force, as "Mon,Tue 08:00-18:00 Europe/Berlin";
// "" outside every window and for a workspace with no enabled schedule.
func (m ClusterShareMeasure) windowText(ws string) string {
	for _, s := range m.schedules {
		for _, w := range s.Windows {
			// The window alone with a min of 100: the evaluator says whether it
			// is in force, over midnight and DST too.
			w.MinPct, w.MaxPct = 100, 100
			c, err := ClusterShareSchedule{Timezone: s.Timezone, Windows: []ClusterShareWindow{w}}.calendar()
			if s.WorkspaceID != ws || !s.Enabled || err != nil || c.at(m.Board.At).MinPct != 100 {
				continue
			}
			var days []string
			for _, d := range w.Days { // 1 = Mon .. 7 = Sun
				days = append(days, time.Weekday(d % 7).String()[:3])
			}
			return fmt.Sprintf("%s %s-%s %s", strings.Join(days, ","), w.Start, w.End, s.Timezone)
		}
	}
	return ""
}
