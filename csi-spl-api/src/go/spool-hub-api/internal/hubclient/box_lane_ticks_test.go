package hubclient

import (
	"encoding/json"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// LaneTicks (spec 199 row B3 part 3, SPL-7152): the list a sample carries, and
// each case in which it carries none.

// ticks is lane_usage as the sample's JSON has it, "null" = left out.
func (f *laneFix) ticks(panes string) string {
	f.t.Helper()
	file := filepath.Join(f.t.TempDir(), "panes")
	f.write(file, panes)
	raw, err := json.Marshal(f.s.LaneTicks(file, f.state))
	if err != nil {
		f.t.Fatal(err)
	}
	return string(raw)
}

func TestBoxLaneTicks(t *testing.T) {
	root := laneProc{pid: 1, start: 1}
	lane := func(own int) laneProc { return laneProc{pid: 10, ppid: 1, start: 5, own: own, rssMB: 100, swapMB: 2} }
	const pane = "10 c-100@box-a a title\n"
	const half = `[{"agent_id":"c-100","cpu_cores":0.5,"rss_kb":102400,"swap_kb":2048}]`
	for _, c := range []struct {
		name  string
		after time.Duration
		panes string
		procs []laneProc
		want  string
		log   string
	}{
		{"150 s of CPU in 300 s", 300 * time.Second, pane, []laneProc{root, lane(15000)}, half, ""},
		{"the oldest previous sample that counts", 900 * time.Second, pane, []laneProc{root, lane(45000)}, half, ""},
		{"an older one", 901 * time.Second, pane, []laneProc{root, lane(45000)}, "null", "stale"},
		{"no lane at all", 300 * time.Second, "", []laneProc{root}, "[]", ""},
		{"pid 1 hidden", 300 * time.Second, pane, []laneProc{lane(15000)}, "null", "1/stat"},
		{"a bad panes line", 300 * time.Second, pane + "x c-101\n", []laneProc{root, lane(15000)}, "null", "panes:"},
		{"pid 0", 300 * time.Second, "0 c-101\n", []laneProc{root, lane(15000)}, "null", "panes:"},
	} {
		t.Run(c.name, func(t *testing.T) {
			f := newLaneFix(t)
			f.procs(root, lane(0))
			if got := f.ticks(pane); got != "null" || !strings.Contains(strings.Join(f.log, "\n"), "no previous sample") {
				t.Fatalf("the first sample: %s, log %q", got, f.log)
			}
			f.log = nil
			f.after(c.after)
			f.procs(c.procs...)
			got, log := f.ticks(c.panes), strings.Join(f.log, "\n")
			if got != c.want || !strings.Contains(log, c.log) || (c.log == "") != (log == "") {
				t.Errorf("got %s, log %q\nwant %s, log with %q", got, log, c.want, c.log)
			}
		})
	}
	f := newLaneFix(t)
	if f.s.LaneTicks(filepath.Join(t.TempDir(), "none"), f.state) != nil {
		t.Error("no panes file: measured")
	}
}
