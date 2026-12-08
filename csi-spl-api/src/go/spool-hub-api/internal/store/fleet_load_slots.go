package store

import (
	"maps"
	"regexp"
	"slices"
	"time"
)

// The fleet load bands per time slot (rdb 0362, spec 074 section 14; owner
// HUM-10, t1 a71d8e63 msg ec440d26 and t1 39155c5f msg 400721ab: "at least 2
// time slots from 08:00 till 20:00 and from 20:00 till 08:00 as daily and
// nightly time slots with the same ui as the current single one").
//
// A slot names a stretch of the day, From..To as "HH:MM" in UTC (the clock
// the fleet runs on: the boxes, the hub, cron and the logs; no daylight
// saving jump, so a 12 h slot stays 12 h all year), and the band values it
// sets: low, high, the runner CPU cap, the CI runner cores and the per-box
// bands. A value the slot leaves out is the single band's (Low, High,
// RunnerCPUPct, RunnerCPUs, Boxes), so a workspace with no slots, or a slot
// with no values, behaves as before. The slots tile the day: every minute
// is in exactly one slot.

// FleetLoadSlot is one time slot's band; a nil value = the single band's.
type FleetLoadSlot struct {
	Name         string             `json:"name"`
	From         string             `json:"from"` // "HH:MM" UTC, in the slot
	To           string             `json:"to"`   // "HH:MM" UTC, the next slot's From
	Low          *int               `json:"low,omitempty"`
	High         *int               `json:"high,omitempty"`
	RunnerCPUPct *int               `json:"runner_cpu_pct,omitempty"`
	RunnerCPUs   *int               `json:"runner_cpus,omitempty"`
	Boxes        map[string]BoxBand `json:"boxes,omitempty"` // nil or empty = the single band's per-box bands
}

// MaxFleetSlots bounds the slots of a day.
const MaxFleetSlots = 6

// FleetSlotNameRe is a slot's name: a short lower-case word.
var FleetSlotNameRe = regexp.MustCompile(`^[a-z][a-z0-9-]{0,15}$`)

var fleetSlotClockRe = regexp.MustCompile(`^([01][0-9]|2[0-3]):[0-5][0-9]$`)

// slotMinute is an "HH:MM" clock as minutes of the day; -1: not one.
func slotMinute(hhmm string) int {
	if !fleetSlotClockRe.MatchString(hhmm) {
		return -1
	}
	return (int(hhmm[0]-'0')*10+int(hhmm[1]-'0'))*60 + int(hhmm[3]-'0')*10 + int(hhmm[4]-'0')
}

// holds: the minute of the day m is in s (From inclusive, To exclusive; a
// slot whose To is before its From runs over midnight).
func (s FleetLoadSlot) holds(m int) bool {
	from, to := slotMinute(s.From), slotMinute(s.To)
	if from < to {
		return m >= from && m < to
	}
	return m >= from || m < to
}

// SlotAt is the slot that holds now (UTC); ok=false when there is none.
func SlotAt(slots []FleetLoadSlot, now time.Time) (FleetLoadSlot, bool) {
	u := now.UTC()
	m := u.Hour()*60 + u.Minute()
	for _, s := range slots {
		if s.holds(m) {
			return s, true
		}
	}
	return FleetLoadSlot{}, false
}

// InSlot is f with the band of the slot in force at now laid over the single
// band, and Slot naming it; f unchanged when no slot holds now.
func (f FleetLoad) InSlot(now time.Time) FleetLoad {
	s, ok := SlotAt(f.Slots, now)
	if !ok {
		return f
	}
	f.Slot = s.Name
	if s.Low != nil {
		f.Low = *s.Low
	}
	if s.High != nil {
		f.High = *s.High
	}
	if s.RunnerCPUPct != nil {
		f.RunnerCPUPct = *s.RunnerCPUPct
	}
	if s.RunnerCPUs != nil {
		f.RunnerCPUs = *s.RunnerCPUs
	}
	if len(s.Boxes) > 0 {
		f.Boxes = maps.Clone(s.Boxes)
	}
	return f
}

// cloneSlots is a deep copy of slots; nil stays nil.
func cloneSlots(slots []FleetLoadSlot) []FleetLoadSlot {
	if slots == nil {
		return nil
	}
	out := make([]FleetLoadSlot, len(slots))
	for i, s := range slots {
		s.Boxes = maps.Clone(s.Boxes)
		out[i] = s
	}
	return out
}

// checkSlots is nil when the slots are none, or 2..MaxFleetSlots distinct
// names that tile the day (sorted by From, each To is the next From, the
// last To the first From), each value in the single band's range, low < high
// on the values in force in that slot, and each per-box band as
// checkBoxBands.
func checkSlots(f FleetLoadStored) error {
	if len(f.Slots) == 0 {
		return nil
	}
	if len(f.Slots) < 2 || len(f.Slots) > MaxFleetSlots {
		return ErrBadFleetLoad
	}
	names := map[string]bool{}
	for _, s := range f.Slots {
		if !FleetSlotNameRe.MatchString(s.Name) || names[s.Name] || slotMinute(s.From) < 0 || slotMinute(s.To) < 0 || s.From == s.To {
			return ErrBadFleetLoad
		}
		names[s.Name] = true
	}
	if !slotsTile(f.Slots) {
		return ErrBadFleetLoad
	}
	base := f.Effective()
	for _, s := range f.Slots {
		if checkSlotBand(s, base) != nil {
			return ErrBadFleetLoad
		}
	}
	return nil
}

// slotsTile: sorted by From, each slot ends where the next begins and the
// last where the first begins, so every minute is in exactly one slot.
func slotsTile(slots []FleetLoadSlot) bool {
	sorted := slices.Clone(slots)
	slices.SortFunc(sorted, func(a, b FleetLoadSlot) int { return slotMinute(a.From) - slotMinute(b.From) })
	for i, s := range sorted {
		if s.To != sorted[(i+1)%len(sorted)].From {
			return false
		}
	}
	return true
}

// checkSlotBand: s's own values in range, and low < high on the values in
// force in s (its own, else base's).
func checkSlotBand(s FleetLoadSlot, base FleetLoad) error {
	low, high := base.Low, base.High
	if s.Low != nil {
		if low = *s.Low; low < 1 || low > 99 {
			return ErrBadFleetLoad
		}
	}
	if s.High != nil {
		if high = *s.High; high < 2 || high > 100 {
			return ErrBadFleetLoad
		}
	}
	if low >= high || (s.RunnerCPUPct != nil && (*s.RunnerCPUPct < 1 || *s.RunnerCPUPct > 100)) ||
		(s.RunnerCPUs != nil && (*s.RunnerCPUs < 0 || *s.RunnerCPUs > MaxRunnerCPUs)) {
		return ErrBadFleetLoad
	}
	return checkBoxBands(s.Boxes)
}
