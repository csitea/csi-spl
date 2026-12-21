package hub

import (
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// FleetSurgeIDOf is the alert msg_id of a surge of agent on box ending at
// end, for the external tests.
func FleetSurgeIDOf(box, agent string, end time.Time) string {
	var sg fleetTokenSurge
	sg.box, sg.agent = box, agent
	sg.minutes[fleetTokenSurgeMinutes-1].Minute = end
	return fleetSurgeID(sg)
}

// spec 140 4.4.2: the newest run of 3 consecutive minutes above 60k fresh
// tokens is the surge; a gap minute or a minute at or below 60k breaks it,
// and cache reads never count. Each lane starts with a quiet row 10 minutes
// earlier, so the cold-start grace (TestFleetSurgeColdStartGrace) is past.
func TestLatestFleetSurge(t *testing.T) {
	m0 := time.Date(2026, 10, 15, 10, 0, 0, 0, time.UTC)
	b := func(min int, fresh, cacheRead int64) store.FleetTokenBucket {
		return store.FleetTokenBucket{BoxTag: "sat", AgentID: "c-1", Vendor: "claude", Model: "claude-opus-5-5",
			Minute: m0.Add(time.Duration(min) * time.Minute), TokensIn: fresh, CacheRead: cacheRead, IsMetered: true}
	}
	old := func(rs ...store.FleetTokenBucket) []store.FleetTokenBucket {
		return append([]store.FleetTokenBucket{b(-10, 1000, 0)}, rs...)
	}
	cases := []struct {
		name string
		rs   []store.FleetTokenBucket
		end  int // -1 = no surge
	}{
		{"three above", old(b(0, 64200, 0), b(1, 71500, 0), b(2, 68900, 0)), 2},
		{"two then a drop", old(b(0, 65000, 0), b(1, 65000, 0), b(2, 20000, 0)), -1},
		{"only two", old(b(0, 65000, 0), b(1, 65000, 0)), -1},
		{"a gap minute", old(b(0, 65000, 0), b(1, 65000, 0), b(3, 65000, 0)), -1},
		{"exactly 60k is not above", old(b(0, 60000, 0), b(1, 65000, 0), b(2, 65000, 0)), -1},
		{"cache reads do not count", old(b(0, 100, 900000), b(1, 100, 900000), b(2, 100, 900000)), -1},
		{"the newest of two runs", old(b(0, 61000, 0), b(1, 61000, 0), b(2, 61000, 0), b(3, 61000, 0)), 3},
	}
	for _, c := range cases {
		sg, ok := latestFleetSurge(c.rs, time.Time{})
		switch {
		case c.end < 0 && ok:
			t.Errorf("%s: surge %+v, want none", c.name, sg)
		case c.end >= 0 && (!ok || !sg.minutes[2].Minute.Equal(m0.Add(time.Duration(c.end)*time.Minute))):
			t.Errorf("%s: %v %+v, want a surge ending at minute %d", c.name, ok, sg, c.end)
		}
	}
	sg, _ := latestFleetSurge(cases[0].rs, time.Time{})
	sg.minutes[0].CostMicros, sg.minutes[0].Priced, sg.minutes[0].Currency = 480000, true, "USD"
	body := fleetSurgeBody(sg)
	for _, want := range []string{":warning: **Fleet Token Surge Alert**", "Agent `c-1` (`claude` / `claude-opus-5-5`) on box `sat`",
		"3 consecutive minutes", "- Minute 1 (10:00Z): 64,200 fresh tokens/min", "- Minute 3 (10:02Z): 68,900", "Cumulative cost in window: USD 0.48."} {
		if !strings.Contains(body, want) {
			t.Errorf("body lacks %q:\n%s", want, body)
		}
	}
	if groupDigits(1234567) != "1,234,567" || groupDigits(999) != "999" || groupDigits(0) != "0" {
		t.Error("groupDigits")
	}
	if id := fleetSurgeID(sg); len(id) != 36 || !uuidRe.MatchString(id) || id != FleetSurgeIDOf("sat", "c-1", sg.minutes[2].Minute) {
		t.Errorf("surge id %q", id)
	}
}

// SPL-7099: a surge in a lane's first fleetTokenSurgeColdStart (5 minutes)
// is its cold start (an agy lane reading its seed and docs uncached) and
// does not alert; the same 3 minutes after an earlier quiet row (the c-210
// case, 2026-11-25) alert once. RED CONTROL: without the grace the lane's
// first 3 minutes alert.
func TestFleetSurgeColdStartGrace(t *testing.T) {
	m0 := time.Date(2026, 12, 2, 10, 0, 0, 0, time.UTC)
	b := func(min int, fresh int64) store.FleetTokenBucket {
		return store.FleetTokenBucket{BoxTag: "box-1", AgentID: "a-9", Vendor: "agy", Minute: m0.Add(time.Duration(min) * time.Minute),
			TokensIn: fresh, IsMetered: true}
	}
	cold := []store.FleetTokenBucket{b(0, 90000), b(1, 120000), b(2, 80000)}
	if sg, ok := latestFleetSurge(cold, time.Time{}); ok {
		t.Errorf("a lane's first 3 minutes alerted: %+v", sg)
	}
	if sg, ok := latestFleetSurge(append([]store.FleetTokenBucket{b(-2, 1000)}, cold...), time.Time{}); ok {
		t.Errorf("a surge 2 minutes into the lane alerted: %+v", sg)
	}
	// Still surging past the grace: minutes 5..7 start 5 minutes after the
	// first row, so they alert.
	long := append(cold, b(3, 90000), b(4, 90000), b(5, 90000), b(6, 90000), b(7, 90000))
	if sg, ok := latestFleetSurge(long, time.Time{}); !ok || !sg.minutes[0].Minute.Equal(m0.Add(5*time.Minute)) {
		t.Errorf("a surge past the grace: %v %+v, want one starting at minute 5", ok, sg)
	}
	warm := append([]store.FleetTokenBucket{b(-10, 8000)}, cold...)
	n := 0
	for i := range warm {
		if sg, ok := latestFleetSurge(warm[:i+1], time.Time{}); ok && sg.minutes[2].Minute.Equal(m0.Add(2*time.Minute)) {
			n++
		}
	}
	if n != 1 {
		t.Errorf("after a quiet row the surge was found %d times over the pushes, want 1", n)
	}
}

// SPL-8864: an hourly orch rotation keeps the lane's id and rows, so the
// lane's first row is an hour old when its new session reads seed, brief and
// docs uncached. A surge in the first fleetTokenSurgeColdStart of the newest
// session start a sample names does not alert; with no session start (an
// older collector) it alerts as before; a surge of the old session, ended
// before the new one began, still alerts; one past the new session's grace
// alerts. RED CONTROL: without the session start the rotation's 3 minutes
// alert.
func TestFleetSurgeRotationGrace(t *testing.T) {
	m0 := time.Date(2026, 12, 18, 10, 5, 0, 0, time.UTC)
	b := func(min int, fresh int64) store.FleetTokenBucket {
		return store.FleetTokenBucket{BoxTag: "box-2", AgentID: "c-001", Vendor: "claude", Minute: m0.Add(time.Duration(min) * time.Minute),
			TokensIn: fresh, IsMetered: true}
	}
	rotated := []store.FleetTokenBucket{b(-60, 5000), b(-30, 8000), b(0, 95000), b(1, 110000), b(2, 70000)}
	if sg, ok := latestFleetSurge(rotated, m0); ok {
		t.Errorf("the rotation's first 3 minutes alerted: %+v", sg)
	}
	if _, ok := latestFleetSurge(rotated, time.Time{}); !ok {
		t.Error("RED CONTROL: with no session start (an older collector) the surge does not alert as before")
	}
	if sg, ok := latestFleetSurge(rotated, m0.Add(10*time.Minute)); !ok || !sg.minutes[2].Minute.Equal(m0.Add(2*time.Minute)) {
		t.Errorf("a surge that ended before the newest session began: %v %+v, want it to alert", ok, sg)
	}
	// A restart does not hide an older surge: the newer run, in the new
	// session's grace, is skipped and the search goes on to the old
	// session's completed surge at minutes -10..-8, which alerts. RED
	// CONTROL: an in-grace run that ends the search hides it.
	restarted := []store.FleetTokenBucket{b(-60, 5000), b(-10, 90000), b(-9, 90000), b(-8, 90000), b(0, 95000), b(1, 110000), b(2, 70000)}
	if sg, ok := latestFleetSurge(restarted, m0); !ok || !sg.minutes[0].Minute.Equal(m0.Add(-10*time.Minute)) {
		t.Errorf("an older surge behind a newer in-grace run: %v %+v, want the one starting at minute -10", ok, sg)
	}
	long := append(rotated, b(3, 90000), b(4, 90000), b(5, 90000), b(6, 90000), b(7, 90000))
	if sg, ok := latestFleetSurge(long, m0); !ok || !sg.minutes[0].Minute.Equal(m0.Add(5*time.Minute)) {
		t.Errorf("a surge past the new session's grace: %v %+v, want one starting at minute 5", ok, sg)
	}
	if got := fleetSurgeStart(m0, m0.Add(-time.Hour), m0.Add(2*time.Minute)); !got.Equal(m0) {
		t.Errorf("a session start before the lane's first row: %v, want the first row", got)
	}
}
