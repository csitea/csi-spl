package store

import (
	"errors"
	"fmt"
	"slices"
	"sort"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
)

// The cluster share evaluator (spec 199 row B1c, SPL-7152): pure functions, no
// DB. Which min and max a workspace has at an instant (2.2), what the
// unscheduled workspaces share (group G), whether a new lane may start (2.5,
// 2.6) and whether a set of schedules promises over 100% (4.4).

const (
	// ClusterShareGroup is the id of G, all workspaces without an enabled
	// schedule. No tenant id can look like it.
	ClusterShareGroup = "(unscheduled)"
	// clusterShareSweepDays is 53 weeks: every weekday and both DST changes.
	clusterShareSweepDays = 371
	shareDayMinutes       = 24 * 60
)

// ErrBadShareSchedule: a schedule the API answers 400 bad_schedule for.
var ErrBadShareSchedule = errors.New("bad cluster share schedule")

// ClusterShareWindow is one window: ISO weekdays (1 = Mon) and the wall clock
// [Start, End) in the schedule's zone. Start after End runs over midnight, and
// Days are then the days it starts on.
type ClusterShareWindow struct {
	Days   []int  `json:"days"`
	Start  string `json:"start"` // "HH:MM", 00:00..23:59
	End    string `json:"end"`   // "HH:MM", up to 24:00
	MinPct int    `json:"min_pct"`
	MaxPct int    `json:"max_pct"`
}

// ClusterShareSchedule is one workspace's schedule; the defaults hold outside
// its windows. A disabled one counts as none: its workspace is in G.
type ClusterShareSchedule struct {
	WorkspaceID   string               `json:"workspace_id"`
	Timezone      string               `json:"timezone"`
	DefaultMinPct int                  `json:"default_min_pct"`
	DefaultMaxPct int                  `json:"default_max_pct"`
	Windows       []ClusterShareWindow `json:"windows"`
	Enabled       bool                 `json:"enabled"`
}

// ClusterShareLimits is a min and a max, in % of the cluster.
type ClusterShareLimits struct{ MinPct, MaxPct int }

func (l ClusterShareLimits) valid() bool {
	return 0 <= l.MinPct && l.MinPct <= l.MaxPct && l.MaxPct <= 100
}

// shareSpan is a window's part inside one local day: minutes [from, to).
type shareSpan struct {
	from, to int
	limits   ClusterShareLimits
}

// shareCalendar is a checked schedule, its windows split at midnight.
type shareCalendar struct {
	id   string
	loc  *time.Location
	rest ClusterShareLimits
	days [7][]shareSpan // 0 = Monday
}

// Validate is nil, or ErrBadShareSchedule with the reason.
func (s ClusterShareSchedule) Validate() error {
	_, err := s.calendar()
	return err
}

func (s ClusterShareSchedule) calendar() (shareCalendar, error) {
	c := shareCalendar{id: s.WorkspaceID, rest: ClusterShareLimits{s.DefaultMinPct, s.DefaultMaxPct}}
	bad := func(why string) (shareCalendar, error) {
		return c, fmt.Errorf("%w: workspace %q: %s", ErrBadShareSchedule, s.WorkspaceID, why)
	}
	loc, ok := topicLoopZone(s.Timezone)
	if !ok || s.Timezone == "" {
		return bad(fmt.Sprintf("unknown timezone %q", s.Timezone))
	}
	c.loc = loc
	if !c.rest.valid() {
		return bad("the defaults need 0 <= min_pct <= max_pct <= 100")
	}
	for i, w := range s.Windows {
		if why := c.add(w); why != "" {
			return bad(fmt.Sprintf("window %d: %s", i+1, why))
		}
	}
	return c, nil
}

// add puts w on its days; the answer is why it cannot, "" when it can.
func (c *shareCalendar) add(w ClusterShareWindow) string {
	from, to := slotMinute(w.Start), slotMinute(w.End)
	if w.End == "24:00" {
		to = shareDayMinutes
	}
	limits := ClusterShareLimits{w.MinPct, w.MaxPct}
	switch {
	case from < 0 || to < 0 || from == to:
		return "start and end must be two different HH:MM times"
	case !limits.valid():
		return "needs 0 <= min_pct <= max_pct <= 100"
	case len(w.Days) == 0:
		return "days is empty"
	}
	for _, d := range w.Days {
		if d < 1 || d > 7 {
			return "days are 1 (Mon) to 7 (Sun)"
		}
		var ok bool
		if from < to {
			ok = c.put(d-1, shareSpan{from, to, limits})
		} else {
			ok = c.put(d-1, shareSpan{from, shareDayMinutes, limits}) && c.put(d%7, shareSpan{0, to, limits})
		}
		if !ok {
			return "overlaps another window or repeats a day"
		}
	}
	return ""
}

// put adds s to day, false when it overlaps a span already there. An empty
// span (a window that ends at 00:00) adds nothing.
func (c *shareCalendar) put(day int, s shareSpan) bool {
	if s.from == s.to {
		return true
	}
	for _, o := range c.days[day] {
		if s.from < o.to && o.from < s.to {
			return false
		}
	}
	c.days[day] = append(c.days[day], s)
	return true
}

// at is the limits at instant t, read off the zone's wall clock: an hour DST
// skips is in no window, an hour it repeats is in its window both times.
func (c *shareCalendar) at(t time.Time) ClusterShareLimits {
	local := t.In(c.loc)
	minute := local.Hour()*60 + local.Minute()
	for _, s := range c.days[(int(local.Weekday())+6)%7] {
		if s.from <= minute && minute < s.to {
			return s.limits
		}
	}
	return c.rest
}

// changes is every instant in [from, to) at which c's limits can change: from
// itself, each window edge, and each jump of the zone's clock. Between two
// jumps the offset is fixed, so an edge is plain arithmetic there.
func (c *shareCalendar) changes(from, to time.Time) []time.Time {
	edges := map[int]bool{}
	for _, day := range c.days {
		for _, s := range day {
			edges[s.from], edges[s.to] = true, true
		}
	}
	var out []time.Time
	for start := from; start.Before(to); {
		local := start.In(c.loc)
		_, offset := local.Zone()
		_, end := local.ZoneBounds()
		if end.IsZero() || end.After(to) {
			end = to
		}
		out = append(out, start)
		y, m, d := local.Date()
		midnight := time.Date(y, m, d, 0, 0, -offset, 0, time.UTC)
		for ; midnight.Before(end); midnight = midnight.Add(24 * time.Hour) {
			for e := range edges {
				if at := midnight.Add(time.Duration(e) * time.Minute); at.After(start) && at.Before(end) {
					out = append(out, at)
				}
			}
		}
		start = end
	}
	return out
}

// shareCalendars checks the enabled schedules, at most one per workspace.
func shareCalendars(schedules []ClusterShareSchedule) ([]shareCalendar, error) {
	var out []shareCalendar
	seen := map[string]bool{}
	for _, s := range schedules {
		if !s.Enabled {
			continue
		}
		c, err := s.calendar()
		if err != nil {
			return nil, err
		}
		if s.WorkspaceID == "" || seen[s.WorkspaceID] {
			return nil, fmt.Errorf("%w: workspace %q: no id, or two schedules", ErrBadShareSchedule, s.WorkspaceID)
		}
		seen[s.WorkspaceID] = true
		out = append(out, c)
	}
	return out, nil
}

// ClusterShareBoard is every limit at one instant: a scheduled workspace's
// under its id, and G's under ClusterShareGroup.
type ClusterShareBoard struct {
	At     time.Time
	Limits map[string]ClusterShareLimits
}

// ClusterSharesAt evaluates the schedules at t. G's min is what the scheduled
// mins leave of 100, never below 0; its max is 100.
func ClusterSharesAt(schedules []ClusterShareSchedule, t time.Time) (ClusterShareBoard, error) {
	b := ClusterShareBoard{At: t, Limits: map[string]ClusterShareLimits{}}
	calendars, err := shareCalendars(schedules)
	if err != nil {
		return b, err
	}
	left := 100
	for _, c := range calendars {
		b.Limits[c.id] = c.at(t)
		left -= b.Limits[c.id].MinPct
	}
	b.Limits[ClusterShareGroup] = ClusterShareLimits{max(0, left), 100}
	return b, nil
}

// Unit is whom workspace id is compared as: itself, or G with no schedule.
func (b ClusterShareBoard) Unit(id string) string {
	if _, ok := b.Limits[id]; ok {
		return id
	}
	return ClusterShareGroup
}

// ClusterShareAsk is a new lane or seat. It names no review seat, SPAWN_URGENT
// or SPAWN_BYPASS: those get the normal verdict (2.5 row 1).
type ClusterShareAsk struct {
	WorkspaceID string
	AgentID     string // "" before the lane has an id
	Class       string // one of AskClasses
}

// ClusterShareWaiting is a workspace of the waiting set S; until StalledUntil
// its rows do not start, so nobody holds back for it (2.6).
type ClusterShareWaiting struct {
	WorkspaceID  string
	StalledUntil time.Time
}

// ClusterShareLoad is Used per workspace (2.3, Pending included) and S.
type ClusterShareLoad struct {
	UsedPct map[string]float64
	Waiting []ClusterShareWaiting
}

// ClusterShareVerdict is the answer of 2.5: Reason is bypass, at_max,
// below_min, min_owed or above_min; OwedTo is the workspace a min_owed waits
// for, kept apart because a tenant may not see it (5.2).
type ClusterShareVerdict struct {
	Admit  bool
	Reason string
	OwedTo string
}

// Verdict is the admission rule of 2.5, first match wins.
func (b ClusterShareBoard) Verdict(ask ClusterShareAsk, load ClusterShareLoad) ClusterShareVerdict {
	used := map[string]float64{}
	for id, pct := range load.UsedPct {
		used[b.Unit(id)] += pct
	}
	unit := b.Unit(ask.WorkspaceID)
	limits := b.Limits[unit]
	switch {
	case ask.Class == "ci" || agentid.IsRoleSeat(ask.AgentID):
		return ClusterShareVerdict{Admit: true, Reason: "bypass"}
	case used[unit] >= float64(limits.MaxPct):
		return ClusterShareVerdict{Reason: "at_max"}
	case used[unit] < float64(limits.MinPct):
		return ClusterShareVerdict{Admit: true, Reason: "below_min"}
	}
	if owed := b.owed(used, load.Waiting); owed != "" {
		return ClusterShareVerdict{Reason: "min_owed", OwedTo: owed}
	}
	return ClusterShareVerdict{Admit: true, Reason: "above_min"}
}

// owed is the waiting, not stalled workspace whose unit is below its min: the
// lowest Used/Min first (2.5 Order), then the lowest id; "" for none. It is
// never the asker or, in G, a fellow member: row 3 admitted a unit below its min.
func (b ClusterShareBoard) owed(used map[string]float64, waiting []ClusterShareWaiting) string {
	owed, lowest := "", 0.0
	for _, w := range waiting {
		u := b.Unit(w.WorkspaceID)
		minPct := float64(b.Limits[u].MinPct)
		if used[u] >= minPct || b.At.Before(w.StalledUntil) {
			continue
		}
		if r := used[u] / minPct; owed == "" || r < lowest || (r == lowest && w.WorkspaceID < owed) {
			owed, lowest = w.WorkspaceID, r
		}
	}
	return owed
}

// ClusterShareMin is one workspace's part of an overcommitted sum.
type ClusterShareMin struct {
	WorkspaceID string `json:"workspace_id"`
	MinPct      int    `json:"min_pct"`
}

// ClusterShareOvercommit is the body of 400 schedule_overcommit (4.4).
type ClusterShareOvercommit struct {
	At         time.Time         `json:"at"`
	SumMinPct  int               `json:"sum_min_pct"`
	Workspaces []ClusterShareMin `json:"workspaces"` // those with a min above 0, by id
}

// FindClusterOvercommit is the first instant in the 371 days from now at which
// the enabled schedules' mins add up to more than 100, nil when none does. The
// sum moves only at a change of some schedule, so those instants are enough.
func FindClusterOvercommit(schedules []ClusterShareSchedule, now time.Time) (*ClusterShareOvercommit, error) {
	calendars, err := shareCalendars(schedules)
	if err != nil {
		return nil, err
	}
	var instants []time.Time
	for _, c := range calendars {
		instants = append(instants, c.changes(now, now.Add(clusterShareSweepDays*24*time.Hour))...)
	}
	slices.SortFunc(instants, time.Time.Compare)
	instants = slices.CompactFunc(instants, time.Time.Equal)
	for _, at := range instants {
		over := ClusterShareOvercommit{At: at.UTC()}
		for _, c := range calendars {
			if m := c.at(at).MinPct; m > 0 {
				over.SumMinPct += m
				over.Workspaces = append(over.Workspaces, ClusterShareMin{c.id, m})
			}
		}
		if over.SumMinPct > 100 {
			sort.Slice(over.Workspaces, func(i, j int) bool {
				return over.Workspaces[i].WorkspaceID < over.Workspaces[j].WorkspaceID
			})
			return &over, nil
		}
	}
	return nil, nil
}
