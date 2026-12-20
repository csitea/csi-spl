package auth

import "testing"

// SPL-1990 (owner HUM-10, t1 dbf2f39b): Monitoring is a rail entry. An order
// holding it is admitted, every order stored before it still is, and a set
// the DB check (rdb 0198) refuses is refused here too. Red control: on the
// RailTabs before SPL-1990 the "twelve with monitoring" row fails.
func TestIsRailOrderMonitoring(t *testing.T) {
	eleven := []string{"calendar", "boxes", "agents", "people", "events", "archive", "flow", "topics", "issues", "channels", "dm"}
	for _, c := range []struct {
		name  string
		order []string
		want  bool
	}{
		{"twelve with monitoring", append([]string{"monitoring"}, eleven...), true},
		{"eleven, stored before monitoring", eleven, true},
		{"ten, stored before calendar", eleven[1:], true},
		{"the legacy six", []string{"events", "flow", "topics", "issues", "channels", "dm"}, true},
		{"monitoring without calendar", append([]string{"monitoring"}, eleven[1:]...), false},
		{"monitoring twice", append([]string{"monitoring", "monitoring"}, eleven...), false},
		{"twelve with hours", append([]string{"hours"}, eleven...), false},
		{"twelve with an unknown", append([]string{"gauges"}, eleven...), false},
	} {
		if got := IsRailOrder(c.order); got != c.want {
			t.Errorf("%s: IsRailOrder = %v, want %v", c.name, got, c.want)
		}
	}
	if !isPermutation(append([]string{"views", "expenses", "notes", "reporting", "monitoring"}, eleven...), RailTabs) {
		t.Errorf("RailTabs = %v, want the eleven plus monitoring, reporting, notes, expenses and views", RailTabs)
	}
}

// SPL-2587 (spec 143 1.1): Reporting is a rail entry. An order holding it is
// admitted, every order stored before it still is, and a set the DB check
// (rdb 0209) refuses is refused here too. Red control: on the RailTabs before
// SPL-2587 the "thirteen with reporting" row fails.
func TestIsRailOrderReporting(t *testing.T) {
	twelve := []string{"monitoring", "calendar", "boxes", "agents", "people", "events", "archive", "flow", "topics", "issues", "channels", "dm"}
	for _, c := range []struct {
		name  string
		order []string
		want  bool
	}{
		{"thirteen with reporting", append([]string{"reporting"}, twelve...), true},
		{"twelve, stored before reporting", twelve, true},
		{"eleven, stored before monitoring", twelve[1:], true},
		{"reporting without monitoring", append([]string{"reporting"}, twelve[1:]...), false},
		{"reporting twice", append([]string{"reporting", "reporting"}, twelve...), false},
		{"thirteen with an unknown", append([]string{"gauges"}, twelve...), false},
		{"thirteen with hours", append([]string{"hours"}, twelve...), false},
	} {
		if got := IsRailOrder(c.order); got != c.want {
			t.Errorf("%s: IsRailOrder = %v, want %v", c.name, got, c.want)
		}
	}
	if !isPermutation(append([]string{"views", "expenses", "notes", "reporting"}, twelve...), RailTabs) {
		t.Errorf("RailTabs = %v, want the twelve plus reporting, notes, expenses and views", RailTabs)
	}
}

// SPL-3223 (spec 155 B1, case C1): Notes is a rail entry. A 14-id order holding
// it is admitted, every order stored before it still is, and a set the DB
// check (rdb 0224) refuses is refused here too. Red control: on the RailTabs
// before SPL-3223 the "fourteen with notes" row fails.
func TestIsRailOrderNotes(t *testing.T) {
	thirteen := []string{"reporting", "monitoring", "calendar", "boxes", "agents", "people", "events", "archive", "flow", "topics", "issues", "channels", "dm"}
	for _, c := range []struct {
		name  string
		order []string
		want  bool
	}{
		{"fourteen with notes", append([]string{"notes"}, thirteen...), true},
		{"thirteen, stored before notes", thirteen, true},
		{"twelve, stored before reporting", thirteen[1:], true},
		{"notes without reporting", append([]string{"notes"}, thirteen[1:]...), false},
		{"notes twice", append([]string{"notes", "notes"}, thirteen...), false},
		{"fourteen with an unknown", append([]string{"gauges"}, thirteen...), false},
		{"fifteen with notes and an unknown", append([]string{"gauges", "notes"}, thirteen...), false},
	} {
		if got := IsRailOrder(c.order); got != c.want {
			t.Errorf("%s: IsRailOrder = %v, want %v", c.name, got, c.want)
		}
	}
	if !isPermutation(append([]string{"views", "expenses", "notes"}, thirteen...), RailTabs) {
		t.Errorf("RailTabs = %v, want the thirteen plus notes, expenses and views", RailTabs)
	}
}

// SPL-4382 (spec 143 costs-redesign.md 3.8): Expenses is a rail entry. A
// 15-id order holding it is admitted, every order stored before it still is,
// and a set the DB check (rdb 0268) refuses is refused here too. Red control:
// on the RailTabs before SPL-4382 the "fifteen with expenses" row fails.
func TestIsRailOrderExpenses(t *testing.T) {
	fourteen := []string{"notes", "reporting", "monitoring", "calendar", "boxes", "agents", "people", "events", "archive", "flow", "topics", "issues", "channels", "dm"}
	for _, c := range []struct {
		name  string
		order []string
		want  bool
	}{
		{"fifteen with expenses", append([]string{"expenses"}, fourteen...), true},
		{"fourteen, stored before expenses", fourteen, true},
		{"thirteen, stored before notes", fourteen[1:], true},
		{"expenses without notes", append([]string{"expenses"}, fourteen[1:]...), false},
		{"expenses twice", append([]string{"expenses", "expenses"}, fourteen...), false},
		{"fifteen with an unknown", append([]string{"gauges"}, fourteen...), false},
		{"sixteen with expenses and an unknown", append([]string{"gauges", "expenses"}, fourteen...), false},
	} {
		if got := IsRailOrder(c.order); got != c.want {
			t.Errorf("%s: IsRailOrder = %v, want %v", c.name, got, c.want)
		}
	}
	if RailTabs[len(RailTabs)-1] != "expenses" {
		t.Errorf("RailTabs ends with %q, want expenses last", RailTabs[len(RailTabs)-1])
	}
}

// SPL-8638 (spec 209 section 9.1, row A1): Views is a rail entry. The full
// sixteen (the fifteen plus views) is admitted, the fifteen stored before it
// still are, and every set rdb 0404 refuses is refused here too: views added
// to an older set, an unknown id, a duplicate. Red control: on the RailTabs
// before SPL-8638 the "sixteen with views" row fails.
func TestIsRailOrderViews(t *testing.T) {
	fifteen := []string{"expenses", "notes", "reporting", "monitoring", "calendar", "boxes", "agents", "people", "events", "archive", "flow", "topics", "issues", "dm", "channels"}
	six := []string{"events", "flow", "topics", "issues", "dm", "channels"}
	for _, c := range []struct {
		name  string
		order []string
		want  bool
	}{
		{"sixteen with views", append([]string{"views"}, fifteen...), true},
		{"fifteen, stored before views", fifteen, true},
		{"fourteen, stored before expenses", fifteen[1:], true},
		{"the legacy six", six, true},
		{"views added to the six", append([]string{"views"}, six...), false},
		{"views added to the fourteen", append([]string{"views"}, fifteen[1:]...), false},
		{"views twice", append([]string{"views", "views"}, fifteen...), false},
		{"sixteen with an unknown", append([]string{"gauges"}, fifteen...), false},
		{"seventeen with views and an unknown", append([]string{"gauges", "views"}, fifteen...), false},
	} {
		if got := IsRailOrder(c.order); got != c.want {
			t.Errorf("%s: IsRailOrder = %v, want %v", c.name, got, c.want)
		}
	}
	if len(RailTabs) != 16 || RailTabs[0] != "channels" || RailTabs[1] != "views" {
		t.Errorf("RailTabs = %v, want sixteen with views second, after channels", RailTabs)
	}
}
