package store

import (
	"errors"
	"reflect"
	"testing"
	"time"
)

// Spec 199 row B1c: AC-02, AC-08 (the sweep's numbers), AC-10, AC-21 (group)
// and the verdict table of 2.5; red controls C6, C7, C8 (sweep half), C9.

func shareAt(t *testing.T, rfc3339 string) time.Time {
	t.Helper()
	at, err := time.Parse(time.RFC3339, rfc3339)
	if err != nil {
		t.Fatal(err)
	}
	return at
}

func shareSchedule(id, tz string, minPct, maxPct int, windows ...ClusterShareWindow) ClusterShareSchedule {
	return ClusterShareSchedule{WorkspaceID: id, Timezone: tz, DefaultMinPct: minPct, DefaultMaxPct: maxPct,
		Windows: windows, Enabled: true}
}

// shareCsitea is the fixture of spec 199 section 6.1.
func shareCsitea() ClusterShareSchedule {
	return shareSchedule("csitea", "Europe/Berlin", 30, 100,
		ClusterShareWindow{[]int{1, 2, 3, 4, 5}, "08:00", "18:00", 75, 100})
}

func shareBoard(t *testing.T, at string, schedules ...ClusterShareSchedule) ClusterShareBoard {
	t.Helper()
	b, err := ClusterSharesAt(schedules, shareAt(t, at))
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func TestClusterShareWindows(t *testing.T) {
	night := shareSchedule("night", "Europe/Berlin", 5, 50,
		ClusterShareWindow{[]int{7}, "22:00", "06:00", 40, 90}, ClusterShareWindow{[]int{3}, "20:00", "24:00", 10, 60})
	for _, c := range []struct {
		name, at string
		s        ClusterShareSchedule
		want     ClusterShareLimits
	}{
		{"AC-02 08:00 CET", "2026-12-03T07:00:00Z", shareCsitea(), ClusterShareLimits{75, 100}},
		{"AC-02 08:00 CEST (C6)", "2026-07-02T06:00:00Z", shareCsitea(), ClusterShareLimits{75, 100}},
		{"AC-02 18:00 CET", "2026-12-03T17:00:00Z", shareCsitea(), ClusterShareLimits{30, 100}},
		{"AC-02 18:00 CEST", "2026-07-02T16:00:00Z", shareCsitea(), ClusterShareLimits{30, 100}},
		{"AC-02 Saturday", "2026-12-05T10:00:00Z", shareCsitea(), ClusterShareLimits{30, 100}},
		{"07:59:59 is before the start", "2026-12-03T06:59:59Z", shareCsitea(), ClusterShareLimits{30, 100}},
		{"17:59:59 is before the end", "2026-12-03T16:59:59Z", shareCsitea(), ClusterShareLimits{75, 100}},
		{"wrap: Sunday 22:00", "2026-12-06T21:00:00Z", night, ClusterShareLimits{40, 90}},
		{"wrap: Monday 05:59", "2026-12-07T04:59:00Z", night, ClusterShareLimits{40, 90}},
		{"wrap: Monday 06:00", "2026-12-07T05:00:00Z", night, ClusterShareLimits{5, 50}},
		{"wrap: Sunday 05:00 is Saturday's night", "2026-12-06T04:00:00Z", night, ClusterShareLimits{5, 50}},
		{"24:00: Wednesday 23:59", "2026-12-02T22:59:00Z", night, ClusterShareLimits{10, 60}},
		{"24:00: Thursday 00:00", "2026-12-02T23:00:00Z", night, ClusterShareLimits{5, 50}},
	} {
		if got := shareBoard(t, c.at, c.s).Limits[c.s.WorkspaceID]; got != c.want {
			t.Errorf("%s: got %v, want %v", c.name, got, c.want)
		}
	}
}

func TestClusterShareGroupMin(t *testing.T) {
	third := shareSchedule("ws-third", "UTC", 10, 100)
	off := third
	off.Enabled = false
	for _, c := range []struct {
		name, at string
		s        []ClusterShareSchedule
		want     int
	}{
		{"AC-10 in the window", "2026-12-03T10:00:00Z", []ClusterShareSchedule{shareCsitea()}, 25},
		{"AC-10 outside it", "2026-12-03T20:00:00Z", []ClusterShareSchedule{shareCsitea()}, 70},
		{"AC-10 ws-third scheduled", "2026-12-03T10:00:00Z", []ClusterShareSchedule{shareCsitea(), third}, 15},
		{"a disabled schedule is none", "2026-12-03T10:00:00Z", []ClusterShareSchedule{shareCsitea(), off}, 25},
		{"nobody scheduled", "2026-12-03T10:00:00Z", nil, 100},
		{"never below 0", "2026-12-03T10:00:00Z", []ClusterShareSchedule{shareCsitea(), shareSchedule("x", "UTC", 40, 50)}, 0},
	} {
		if got := shareBoard(t, c.at, c.s...).Limits[ClusterShareGroup]; got != (ClusterShareLimits{c.want, 100}) {
			t.Errorf("%s: got %v, want min %d max 100", c.name, got, c.want)
		}
	}
}

func TestClusterShareVerdict(t *testing.T) {
	const now = "2026-12-01T09:00:00Z" // Tuesday 10:00 in Berlin: csitea 75, G 25
	capped := shareCsitea()
	capped.Windows[0].MaxPct = 90
	b := shareBoard(t, now, capped, shareSchedule("ws-low", "UTC", 0, 100))
	other, third := ClusterShareWaiting{WorkspaceID: "ws-other"}, ClusterShareWaiting{WorkspaceID: "ws-third"}
	stalled := ClusterShareWaiting{"ws-other", b.At.Add(time.Minute)}
	over := ClusterShareWaiting{"ws-other", b.At}
	ask := func(ws string) ClusterShareAsk { return ClusterShareAsk{ws, "c-044", "feature"} }
	admit := func(reason string) ClusterShareVerdict { return ClusterShareVerdict{Admit: true, Reason: reason} }
	owed := func(to string) ClusterShareVerdict { return ClusterShareVerdict{Reason: "min_owed", OwedTo: to} }
	atMax := ClusterShareVerdict{Reason: "at_max"}
	type used = map[string]float64
	type waits = []ClusterShareWaiting
	for _, c := range []struct {
		name string
		ask  ClusterShareAsk
		used used
		s    waits
		want ClusterShareVerdict
	}{
		{"row 1: ci at max", ClusterShareAsk{"csitea", "", "ci"}, used{"csitea": 95}, nil, admit("bypass")},
		{"row 1: role seat at max", ClusterShareAsk{"csitea", "c-002", ""}, used{"csitea": 95}, nil, admit("bypass")},
		{"row 1 (C9): a review seat is no bypass", ClusterShareAsk{"csitea", "g-044", "review"}, used{"csitea": 95}, nil, atMax},
		{"row 1 (C9): urgent is no bypass", ClusterShareAsk{"csitea", "", "urgent"}, used{"csitea": 95}, nil, atMax},
		{"row 2: used = max on an idle cluster", ask("csitea"), used{"csitea": 90}, nil, atMax},
		{"row 3: below min, others wait", ask("csitea"), used{"csitea": 74.9}, waits{other}, admit("below_min")},
		{"row 4 (C7): the lent min goes back", ask("csitea"), used{"csitea": 80}, waits{other}, owed("ws-other")},
		{"row 4: used = min owes too", ask("csitea"), used{"csitea": 75}, waits{other}, owed("ws-other")},
		{"row 4: G owes csitea", ask("ws-other"), used{"csitea": 40, "ws-other": 30}, waits{{WorkspaceID: "csitea"}}, owed("csitea")},
		{"row 4: the lowest Used/Min is named", ask("ws-low"), used{"csitea": 60, "ws-other": 5},
			waits{{WorkspaceID: "csitea"}, third, other}, owed("ws-other")},
		{"row 5: nobody waits", ask("csitea"), used{"csitea": 85}, nil, admit("above_min")},
		{"row 5: only itself waits", ask("csitea"), used{"csitea": 85}, waits{{WorkspaceID: "csitea"}}, admit("above_min")},
		{"row 5: the waiting one has its min", ask("csitea"), used{"csitea": 80, "ws-other": 25}, waits{other}, admit("above_min")},
		{"row 5: a min of 0 is owed nothing", ask("csitea"), used{"csitea": 80}, waits{{WorkspaceID: "ws-low"}}, admit("above_min")},
		{"2.6: a stalled one is owed nothing", ask("csitea"), used{"csitea": 80}, waits{stalled}, admit("above_min")},
		{"2.6: its member that is not stalled is", ask("csitea"), used{"csitea": 80}, waits{stalled, third}, owed("ws-third")},
		{"2.6: the stall has ended", ask("csitea"), used{"csitea": 80}, waits{over}, owed("ws-other")},
		{"AC-10: G is judged on its summed use", ask("ws-other"), used{"ws-other": 15, "ws-third": 15}, nil, admit("above_min")},
		{"AC-10: G below its min", ask("ws-other"), used{"ws-other": 10, "ws-third": 10}, nil, admit("below_min")},
		{"AC-10: G waits but has its min", ask("csitea"), used{"csitea": 80, "ws-other": 25}, waits{third}, admit("above_min")},
		{"AC-21: G's members never owe each other", ask("ws-other"), used{"ws-other": 30}, waits{third}, admit("above_min")},
	} {
		if got := b.Verdict(c.ask, ClusterShareLoad{c.used, c.s}); got != c.want {
			t.Errorf("%s: got %+v, want %+v", c.name, got, c.want)
		}
	}
}

func TestFindClusterOvercommit(t *testing.T) {
	const thursday = "2026-12-03T10:00:00Z"
	monday := func(minPct int) ClusterShareSchedule {
		return shareSchedule("ws-other", "Europe/Berlin", 0, 100, ClusterShareWindow{[]int{1}, "17:00", "19:00", minPct, 100})
	}
	off := monday(30)
	off.Enabled = false
	workday := ClusterShareWindow{[]int{1, 2, 3, 4, 5}, "08:00", "18:00", 60, 100}
	for _, c := range []struct {
		name, now string
		a, b      ClusterShareSchedule
		wantAt    string // "" = fits
		wantSum   int
	}{
		{"AC-08 min 30 on Monday 17:00 (C8)", thursday, shareCsitea(), monday(30), "2026-12-07T16:00:00Z", 105},
		{"AC-08 min 25 fits at exactly 100", thursday, shareCsitea(), monday(25), "", 0},
		{"AC-08 two max 100 fit (C8)", thursday, shareSchedule("a", "UTC", 0, 100), shareSchedule("b", "UTC", 0, 100), "", 0},
		{"a disabled schedule promises nothing", thursday, shareCsitea(), off, "", 0},
		{"over already now", thursday, shareCsitea(), shareSchedule("b", "UTC", 26, 100), thursday, 101},
		// 12:00 in New York is 18:00 in Berlin, but 17:00 while only the US is on summer time.
		{"only between the two DST changes", thursday, shareSchedule("a", "Europe/Berlin", 0, 100, workday),
			shareSchedule("b", "America/New_York", 0, 100, ClusterShareWindow{[]int{1, 2, 3, 4, 5}, "12:00", "14:00", 50, 100}),
			"2027-03-15T16:00:00Z", 110},
		// The clock jumps from 02:00 to 03:00 at 01:00Z, into the window.
		{"the window starts in the skipped hour", "2027-03-28T00:00:00Z", shareSchedule("a", "Europe/Berlin", 0, 100,
			ClusterShareWindow{[]int{7}, "02:30", "04:00", 60, 100}), shareSchedule("b", "UTC", 50, 100), "2027-03-28T01:00:00Z", 110},
	} {
		got, err := FindClusterOvercommit([]ClusterShareSchedule{c.b, c.a}, shareAt(t, c.now))
		if err != nil {
			t.Fatalf("%s: %v", c.name, err)
		}
		if c.wantAt == "" {
			if got != nil {
				t.Errorf("%s: got %+v, want none", c.name, *got)
			}
			continue
		}
		if got == nil || !got.At.Equal(shareAt(t, c.wantAt)) || got.SumMinPct != c.wantSum {
			t.Errorf("%s: got %+v, want %s sum %d", c.name, got, c.wantAt, c.wantSum)
		}
	}
	got, err := FindClusterOvercommit([]ClusterShareSchedule{monday(30), shareCsitea()}, shareAt(t, thursday))
	want := []ClusterShareMin{{"csitea", 75}, {"ws-other", 30}}
	if err != nil || got == nil || !reflect.DeepEqual(got.Workspaces, want) {
		t.Errorf("named workspaces: got %+v (%v), want %v", got, err, want)
	}
}

func TestClusterShareScheduleValidate(t *testing.T) {
	w := func(start, end string, minPct, maxPct int, days ...int) ClusterShareWindow {
		return ClusterShareWindow{days, start, end, minPct, maxPct}
	}
	for name, s := range map[string]ClusterShareSchedule{
		"no zone":            shareSchedule("a", "", 0, 100),
		"Local":              shareSchedule("a", "Local", 0, 100),
		"unknown zone":       shareSchedule("a", "Europe/Nowhere", 0, 100),
		"default min > max":  shareSchedule("a", "UTC", 50, 40),
		"default max > 100":  shareSchedule("a", "UTC", 0, 101),
		"window min < 0":     shareSchedule("a", "UTC", 0, 100, w("08:00", "09:00", -1, 100, 1)),
		"no days":            shareSchedule("a", "UTC", 0, 100, w("08:00", "09:00", 0, 100)),
		"day 0":              shareSchedule("a", "UTC", 0, 100, w("08:00", "09:00", 0, 100, 0)),
		"day 8":              shareSchedule("a", "UTC", 0, 100, w("08:00", "09:00", 0, 100, 8)),
		"a day twice":        shareSchedule("a", "UTC", 0, 100, w("08:00", "09:00", 0, 100, 1, 1)),
		"start = end":        shareSchedule("a", "UTC", 0, 100, w("08:00", "08:00", 0, 100, 1)),
		"start 24:00":        shareSchedule("a", "UTC", 0, 100, w("24:00", "08:00", 0, 100, 1)),
		"8:00":               shareSchedule("a", "UTC", 0, 100, w("8:00", "09:00", 0, 100, 1)),
		"trailing newline":   shareSchedule("a", "UTC", 0, 100, w("08:00\n", "09:00", 0, 100, 1)),
		"24:01":              shareSchedule("a", "UTC", 0, 100, w("08:00", "24:01", 0, 100, 1)),
		"overlap":            shareSchedule("a", "UTC", 0, 100, w("08:00", "10:00", 0, 100, 1), w("09:59", "11:00", 0, 100, 1)),
		"overlap over night": shareSchedule("a", "UTC", 0, 100, w("22:00", "06:00", 0, 100, 7), w("05:00", "07:00", 0, 100, 1)),
	} {
		if err := s.Validate(); !errors.Is(err, ErrBadShareSchedule) {
			t.Errorf("%s: got %v, want ErrBadShareSchedule", name, err)
		}
		if _, err := ClusterSharesAt([]ClusterShareSchedule{s}, time.Now()); !errors.Is(err, ErrBadShareSchedule) {
			t.Errorf("%s: ClusterSharesAt got %v, want ErrBadShareSchedule", name, err)
		}
	}
	ok := shareSchedule("a", "UTC", 0, 0, w("22:00", "00:00", 0, 100, 7), w("00:00", "08:00", 0, 100, 1), w("08:00", "24:00", 0, 100, 1))
	if err := ok.Validate(); err != nil {
		t.Errorf("windows that touch: %v", err)
	}
	for name, two := range map[string][]ClusterShareSchedule{"twice": {ok, ok}, "no id": {shareSchedule("", "UTC", 0, 100)}} {
		if _, err := FindClusterOvercommit(two, time.Now()); !errors.Is(err, ErrBadShareSchedule) {
			t.Errorf("%s: got %v, want ErrBadShareSchedule", name, err)
		}
	}
}
