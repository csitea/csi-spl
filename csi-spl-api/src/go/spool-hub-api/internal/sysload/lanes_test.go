// SPDX-License-Identifier: AGPL-3.0-only

package sysload

import (
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

const (
	slice    = "user.slice/user-1000.slice/user@1000.service/spl.slice/spl-lanes.slice/"
	laneHigh = "8589934592\n" // 8 GiB
	atHigh   = "8589000000\n"
)

// lane writes the scope of one lane; avg10 is its own memory pressure.
func (f *fixture) lane(id, current, high, avg10 string) string {
	rel := slice + "spl-lane-" + id + "-4711.scope"
	f.cgFile(rel, "memory.current", current)
	f.cgFile(rel, "memory.high", high)
	f.cgFile(rel, "memory.pressure", "some avg10="+avg10+" avg60=0.00 avg300=0.00 total=1\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=0\n")
	return filepath.Join(f.cg, rel)
}

// observe is one governor answer on a 32 GB box at 10 % CPU.
func (f *fixture) observe(availGB uint64, psiMem float64) Status {
	f.t.Helper()
	f.meminfo(32<<20, 1<<20, availGB<<20)
	f.psi("memory", psiMem)
	return exact().Observe(f.delta(func() { f.stat(100, 0, 900, 0) }))
}

// SPL-10455: a lane at its own memory.high is that lane's stall, not the box's.
func TestLaneAtItsOwnLimit(t *testing.T) {
	// one lane: id, memory.current, memory.high, its avg10, a file gone mid-read
	type scope [5]string
	own := scope{"c-700", atHigh, laneHigh, "35.00"}
	for _, tc := range []struct {
		name   string
		avail  uint64
		scopes []scope
		want   Action
		lanes  []string
	}{
		{"at its limit, 16 of 32 GB available", 16, []scope{own}, ScaleUp, []string{"c-700"}},
		{"the same, 1 GB available", 1, []scope{own}, Throttle, nil},
		{"the same, just under the spare mark", 7, []scope{own}, Throttle, nil},
		{"two lanes at their limits", 16, []scope{{"c-700", atHigh, laneHigh, "12.00"}, {"g-701", atHigh, laneHigh, "9.00"}}, ScaleUp, []string{"c-700", "g-701"}},
		{"a quiet lane beside it", 16, []scope{own, {"c-702", "1\n", laneHigh, "0.00"}}, ScaleUp, []string{"c-700"}},
		{"another lane stalls under its limit", 16, []scope{own, {"c-702", "1\n", laneHigh, "9.00"}}, Throttle, nil},
		{"only a part of the box's stall", 16, []scope{{"c-700", atHigh, laneHigh, "6.00"}}, Throttle, nil},
		{"at its limit, no stall of its own", 16, []scope{{"c-700", atHigh, laneHigh, "0.00"}}, Throttle, nil},
		{"under its limit", 16, []scope{{"c-700", "4000000000\n", laneHigh, "35.00"}}, Throttle, nil},
		{"memory.high = max", 16, []scope{{"c-700", atHigh, "max\n", "35.00"}}, Throttle, nil},
		{"no lane scope", 16, nil, Throttle, nil},
		{"another scope ended during the read", 16, []scope{own, {"c-702", "1\n", laneHigh, "0.00", "memory.pressure"}}, ScaleUp, []string{"c-700"}},
		{"its scope ended during the read", 16, []scope{{"c-700", atHigh, laneHigh, "35.00", "memory.high"}}, Throttle, nil},
	} {
		f := newFixture(t)
		for _, l := range tc.scopes {
			if dir := f.lane(l[0], l[1], l[2], l[3]); l[4] != "" {
				_ = os.Remove(filepath.Join(dir, l[4]))
			}
		}
		s := f.observe(tc.avail, 20)
		if s.Action != tc.want || !reflect.DeepEqual(s.OwnLimitLanes, tc.lanes) || s.LaneErr != "" || (s.HWLoadPct >= 86) != (tc.want == Throttle) {
			t.Errorf("%s: %+v, want %s %v", tc.name, s, tc.want, tc.lanes)
		}
	}
}

// An unreadable (a directory fails for root too) or malformed file throttles.
func TestLaneFilesMalformed(t *testing.T) {
	for file, body := range map[string]string{"memory.current": "lots\n", "memory.high": "8G\n",
		"memory.pressure": "some avg10=NaN avg60=0.00\n", "memory.high/x": ""} {
		f := newFixture(t)
		f.lane("c-700", atHigh, laneHigh, "35.00")
		dir := f.lane("c-702", "1\n", laneHigh, "0.00")
		_ = os.Remove(filepath.Join(dir, filepath.Dir(file)))
		f.write(filepath.Join(dir, file), body)
		s := f.observe(16, 20)
		if s.Action != Throttle || s.OwnLimitLanes != nil || !strings.Contains(s.Rounded().LaneErr, strings.TrimSuffix(file, "/x")) {
			t.Errorf("%s %q: %+v, want THROTTLE and lane_err naming the file", file, body, s)
		}
	}
}

// CPU pressure over its mark throttles whatever the lane's state.
func TestLaneAtItsOwnLimitUnderCPUPressure(t *testing.T) {
	f := newFixture(t)
	f.lane("c-700", atHigh, laneHigh, "35.00")
	f.psi("cpu", 16)
	if s := f.observe(16, 20); s.Action != Throttle || s.HWLoadPct != 86 {
		t.Errorf("cpu pressure 16: %+v, want THROTTLE at 86", s)
	}
}
