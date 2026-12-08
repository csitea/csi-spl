package store

import (
	"context"
	"errors"
	"testing"
	"time"
)

// dayNight is the owner's two slots (spec 074 section 14): day 08:00-20:00
// and night 20:00-08:00 UTC, night with its own band and per-box band.
func dayNight(n func(int) *int) []FleetLoadSlot {
	return []FleetLoadSlot{
		{Name: "day", From: "08:00", To: "20:00"},
		{Name: "night", From: "20:00", To: "08:00", Low: n(80), High: n(95), RunnerCPUPct: n(90), RunnerCPUs: n(4),
			Boxes: map[string]BoxBand{"box-s": {Low: 85, High: 98, Aim: 90}}},
	}
}

// rdb 0362: the slots are stored and read back on Memory and Postgres; a
// patch replaces them, [] resets them; a set that does not tile the day, a
// bad clock, a duplicate name, one slot alone or a value out of range is
// refused and leaves the row.
func TestFleetLoadSlots(t *testing.T) {
	ctx := context.Background()
	n := func(v int) *int { return &v }
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			fl := st.(FleetLoadTarget)
			tid := newTenant(t, st)
			got, err := fl.FleetLoadOf(ctx, tid)
			if err != nil || got.Slots != nil || len(got.Effective().Slots) != 0 || got.Effective().Slots == nil {
				t.Fatalf("fresh row slots = %+v, %v; want unset and [] in force", got.Slots, err)
			}
			if _, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{SlotsSet: true, Slots: dayNight(n)}); err != nil {
				t.Fatalf("set day/night: %v", err)
			}
			got, err = fl.FleetLoadOf(ctx, tid)
			if err != nil || len(got.Slots) != 2 || got.Slots[1].Name != "night" || *got.Slots[1].High != 95 ||
				got.Slots[1].Boxes["box-s"].Aim != 90 || got.Slots[0].Low != nil || got.Slots[0].Boxes != nil {
				t.Fatalf("read back = %+v, %v", got.Slots, err)
			}
			for label, bad := range badSlotSets(n) {
				if _, err := fl.SetFleetLoad(ctx, tid, FleetLoadPatch{SlotsSet: true, Slots: bad}); !errors.Is(err, ErrBadFleetLoad) {
					t.Errorf("%s: %v, want ErrBadFleetLoad", label, err)
				}
			}
			if _, err := fl.SetFleetLoad(ctx, tid, FleetLoadPatch{HighSet: true, High: n(70), LowSet: true, Low: n(60)}); err != nil {
				t.Fatalf("single band under the slots: %v", err)
			}
			if _, err := fl.SetFleetLoad(ctx, tid, FleetLoadPatch{LowSet: true, Low: n(75)}); !errors.Is(err, ErrBadFleetLoad) {
				t.Errorf("single low 75 >= high 70 in the day slot (no own marks): %v, want ErrBadFleetLoad", err)
			}
			if got, _ = fl.FleetLoadOf(ctx, tid); len(got.Slots) != 2 {
				t.Fatalf("a refused patch changed the slots: %+v", got.Slots)
			}
			if got, err = fl.SetFleetLoad(ctx, tid, FleetLoadPatch{SlotsSet: true, Slots: []FleetLoadSlot{}}); err != nil || got.Slots != nil {
				t.Fatalf("reset = %+v, %v", got.Slots, err)
			}
		})
	}
}

// badSlotSets are slot lists store.CheckFleetLoad refuses.
func badSlotSets(n func(int) *int) map[string][]FleetLoadSlot {
	return map[string][]FleetLoadSlot{
		"one slot":    {{Name: "all", From: "00:00", To: "08:00"}},
		"gap":         {{Name: "day", From: "08:00", To: "19:00"}, {Name: "night", From: "20:00", To: "08:00"}},
		"overlap":     {{Name: "day", From: "08:00", To: "21:00"}, {Name: "night", From: "20:00", To: "08:00"}},
		"same name":   {{Name: "day", From: "08:00", To: "20:00"}, {Name: "day", From: "20:00", To: "08:00"}},
		"bad clock":   {{Name: "day", From: "8:00", To: "20:00"}, {Name: "night", From: "20:00", To: "8:00"}},
		"24:00":       {{Name: "day", From: "08:00", To: "24:00"}, {Name: "night", From: "24:00", To: "08:00"}},
		"from == to":  {{Name: "day", From: "08:00", To: "08:00"}, {Name: "night", From: "08:00", To: "08:00"}},
		"bad name":    {{Name: "Day", From: "08:00", To: "20:00"}, {Name: "night", From: "20:00", To: "08:00"}},
		"low >= high": {{Name: "day", From: "08:00", To: "20:00", Low: n(90), High: n(80)}, {Name: "night", From: "20:00", To: "08:00"}},
		"low 0":       {{Name: "day", From: "08:00", To: "20:00", Low: n(0)}, {Name: "night", From: "20:00", To: "08:00"}},
		"cpu 101":     {{Name: "day", From: "08:00", To: "20:00", RunnerCPUPct: n(101)}, {Name: "night", From: "20:00", To: "08:00"}},
		"cpus 257":    {{Name: "day", From: "08:00", To: "20:00", RunnerCPUs: n(257)}, {Name: "night", From: "20:00", To: "08:00"}},
		"box aim out": {{Name: "day", From: "08:00", To: "20:00", Boxes: map[string]BoxBand{"box-s": {Low: 60, High: 80, Aim: 90}}},
			{Name: "night", From: "20:00", To: "08:00"}},
		"seven": {{Name: "a", From: "00:00", To: "01:00"}, {Name: "b", From: "01:00", To: "02:00"}, {Name: "c", From: "02:00", To: "03:00"},
			{Name: "d", From: "03:00", To: "04:00"}, {Name: "e", From: "04:00", To: "05:00"}, {Name: "f", From: "05:00", To: "06:00"},
			{Name: "g", From: "06:00", To: "00:00"}},
	}
}

// InSlot: at 09:00 UTC the day slot (no values of its own) is the single
// band; at 21:00 and at 03:00 (over midnight) the night band; the minute a
// slot ends belongs to the next, its last second (seconds are ignored) to
// the slot it is in; no slots = the single band, Slot "".
func TestFleetLoadInSlot(t *testing.T) {
	n := func(v int) *int { return &v }
	base := FleetLoadStored{Low: n(70), High: n(80), Boxes: map[string]BoxBand{"box-s": {Low: 70, High: 90}}, Slots: dayNight(n)}.Effective()
	at := func(hhmm string) time.Time {
		if len(hhmm) == 5 {
			hhmm += ":00"
		}
		tm, _ := time.Parse(time.RFC3339, "2026-12-08T"+hhmm+"Z")
		return tm
	}
	for _, c := range []struct {
		at, slot          string
		low, high, cpu, b int
	}{
		{"09:00", "day", 70, 80, DefaultRunnerCPUPct, 90},
		{"19:59", "day", 70, 80, DefaultRunnerCPUPct, 90},
		{"19:59:59", "day", 70, 80, DefaultRunnerCPUPct, 90},
		{"07:59:59", "night", 80, 95, 90, 98},
		{"20:00", "night", 80, 95, 90, 98},
		{"21:00", "night", 80, 95, 90, 98},
		{"03:00", "night", 80, 95, 90, 98},
		{"08:00", "day", 70, 80, DefaultRunnerCPUPct, 90},
	} {
		got := base.InSlot(at(c.at))
		if got.Slot != c.slot || got.Low != c.low || got.High != c.high || got.RunnerCPUPct != c.cpu || got.Boxes["box-s"].High != c.b {
			t.Errorf("%s: slot %q %d..%d cpu %d box high %d; want %q %d..%d cpu %d box high %d", c.at,
				got.Slot, got.Low, got.High, got.RunnerCPUPct, got.Boxes["box-s"].High, c.slot, c.low, c.high, c.cpu, c.b)
		}
	}
	if got := base.InSlot(at("21:00")); got.Slots[1].Boxes["box-s"].High != 98 || base.Boxes["box-s"].High != 90 {
		t.Errorf("InSlot changed the single band's map: %+v", base.Boxes)
	}
	none := FleetLoadStored{Low: n(70)}.Effective().InSlot(at("21:00"))
	if none.Slot != "" || none.Low != 70 {
		t.Errorf("no slots at 21:00 = slot %q low %d, want \"\" 70", none.Slot, none.Low)
	}
}
