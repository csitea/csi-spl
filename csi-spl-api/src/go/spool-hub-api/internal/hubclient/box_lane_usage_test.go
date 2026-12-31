package hubclient

import (
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 199 row B3 part 1 (SPL-7152): the lanes' CPU and memory from a fixture
// /proc and panes. AC-17: a process with no pane and a role seat add nothing.

// laneProc is a fixture process: ticks own / child, memory in MB; comm "" = "x".
type laneProc struct {
	pid, ppid, start, own, child, rssMB, swapMB int
	comm                                        string
}

// laneFix is a sampler whose /proc the test rewrites between two samples.
type laneFix struct {
	t     *testing.T
	s     BoxSampler
	now   time.Time
	state string
	log   []string
}

func newLaneFix(t *testing.T) *laneFix {
	dir := t.TempDir()
	f := &laneFix{t: t, now: time.Unix(1700000000, 0), state: filepath.Join(dir, "box-stats", "proc-prev.json")}
	f.s = BoxSampler{Proc: filepath.Join(dir, "proc"), Stat: filepath.Join(dir, "stat"),
		Now: func() time.Time { return f.now }, Log: func(l string) { f.log = append(f.log, l) }}
	f.boot(1600000000)
	return f
}

func (f *laneFix) write(path, body string) {
	f.t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		f.t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(body), 0o600); err != nil {
		f.t.Fatal(err)
	}
}

func (f *laneFix) boot(btime int) {
	f.write(f.s.Stat, fmt.Sprintf("cpu  1 0 1 1 0 0 0 0 0 0\nbtime %d\n", btime))
}

// procs replaces the whole /proc.
func (f *laneFix) procs(ps ...laneProc) {
	f.t.Helper()
	if err := os.RemoveAll(f.s.Proc); err != nil {
		f.t.Fatal(err)
	}
	f.write(filepath.Join(f.s.Proc, "self", "stat"), "not a pid")
	for _, p := range ps {
		d := filepath.Join(f.s.Proc, fmt.Sprint(p.pid))
		f.write(filepath.Join(d, "stat"), fmt.Sprintf("%d (%s) S %d 1 1 0 -1 0 0 0 0 0 %d 0 %d 0 20 0 1 0 %d 9999 %d 0 0\n",
			p.pid, orDefault(p.comm, "x"), p.ppid, p.own, p.child, p.start, p.rssMB*1024*1024/os.Getpagesize()))
		status := "Name:\tx\nVmRSS:\t1 kB\n"
		if p.swapMB > 0 {
			status += fmt.Sprintf("VmSwap:\t%8d kB\n", p.swapMB*1024)
		}
		f.write(filepath.Join(d, "status"), status+"Threads:\t1\n")
	}
}

// want samples and compares: "<id> <cores> <rss MB> <swap MB>" per lane.
func (f *laneFix) want(why string, panes map[int]string, cpuKnown bool, lanes ...string) {
	f.t.Helper()
	got, err := f.s.LaneUsage(panes, f.state)
	if err != nil {
		f.t.Fatalf("%s: %v", why, err)
	}
	rows := []string{}
	for _, l := range got.Lanes {
		if l != (store.BoxLaneUsage{AgentID: l.AgentID, CPUCores: l.CPUCores, RSSKB: l.RSSKB, SwapKB: l.SwapKB}) {
			f.t.Errorf("%s: %+v sets a field the hub sets", why, l)
		}
		rows = append(rows, fmt.Sprintf("%s %.2f %d %d", l.AgentID, l.CPUCores, l.RSSKB/1024, l.SwapKB/1024))
	}
	if !reflect.DeepEqual(rows, append([]string{}, lanes...)) || got.CPUKnown != cpuKnown {
		f.t.Errorf("%s:\n got %q cpu known %v\nwant %q cpu known %v", why, rows, got.CPUKnown, lanes, cpuKnown)
	}
}

func (f *laneFix) after(d time.Duration) { f.now = f.now.Add(d) }

func TestBoxLaneUsageAC17(t *testing.T) {
	f := newLaneFix(t)
	panes := map[int]string{200: "c-123@box-a a title", 210: "box-a: g-007 title", 220: "c-001@box-a", 230: "notes", 240: "c-123@box-a"}
	at := func(k int) []laneProc {
		return []laneProc{
			{pid: 1, own: 10 * k, rssMB: 9},
			{pid: 50, ppid: 1, own: 30000 * k, rssMB: 900, comm: "postgres"},
			{pid: 60, ppid: 1, own: 30000 * k, rssMB: 900, swapMB: 9, comm: "Runner.Worker"},
			{pid: 200, ppid: 1, rssMB: 1},
			{pid: 201, ppid: 200, own: 15000 * k, rssMB: 300, swapMB: 2, comm: "a) S 1 (b c"},
			{pid: 210, ppid: 1, child: 3000 * k, rssMB: 5},
			{pid: 220, ppid: 1, own: 30000 * k, rssMB: 700},
			{pid: 221, ppid: 220, own: 30000 * k, rssMB: 700},
			{pid: 230, ppid: 200, own: 30000 * k, rssMB: 700}, // the nearest pane decides, and it names no agent
			{pid: 240, ppid: 1, own: 7500 * k, rssMB: 10},     // a second pane of c-123
			{pid: 70, ppid: 71, own: 30000 * k, rssMB: 700},   // a parent chain that loops
			{pid: 71, ppid: 70},
		}
	}
	f.procs(at(1)...)
	f.want("first sample: memory only", panes, false, "c-123 0.00 311 2", "g-007 0.00 5 0")
	f.after(300 * time.Second)
	f.procs(at(2)...)
	f.want("300 s later", panes, true, "c-123 0.75 311 2", "g-007 0.10 5 0")
	f.after(300 * time.Second)
	f.want("no panes", nil, true)
}

func TestBoxLaneUsageEndedChild(t *testing.T) {
	panes := map[int]string{200: "c-123"}
	for _, tc := range []struct {
		name          string
		before, after []laneProc
		want          string
	}{
		{"a child counted before, reaped: only its last 3000 ticks are new",
			[]laneProc{{pid: 200}, {pid: 300, ppid: 200, own: 30000}},
			[]laneProc{{pid: 200, child: 33000}}, "c-123 0.10 0 0"},
		{"a grandchild and its parent both reaped",
			[]laneProc{{pid: 200}, {pid: 300, ppid: 200, own: 100}, {pid: 301, ppid: 300, own: 30000}},
			[]laneProc{{pid: 200, child: 33100}}, "c-123 0.10 0 0"},
		{"a child born and reaped inside the interval counts whole",
			[]laneProc{{pid: 200}}, []laneProc{{pid: 200, child: 3000}}, "c-123 0.10 0 0"},
		{"a new process counts whole, with its reaped children",
			[]laneProc{{pid: 200}}, []laneProc{{pid: 200}, {pid: 300, ppid: 200, own: 3000, child: 3000}}, "c-123 0.20 0 0"},
		{"a pid used again is a new process",
			[]laneProc{{pid: 200}, {pid: 300, ppid: 1, start: 5, own: 90000}},
			[]laneProc{{pid: 200}, {pid: 300, ppid: 200, start: 9, own: 3000}}, "c-123 0.10 0 0"},
		{"a counter that went back is 0",
			[]laneProc{{pid: 200, own: 500, child: 500}}, []laneProc{{pid: 200}}, "c-123 0.00 0 0"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f := newLaneFix(t)
			f.procs(tc.before...)
			f.want("seed", panes, false, "c-123 0.00 0 0")
			f.after(300 * time.Second)
			f.procs(tc.after...)
			f.want("delta", panes, true, tc.want)
		})
	}
}

// No usable previous sample: memory is known, CPU is said to be unknown, and
// this sample is the next one's start.
func TestBoxLaneUsageNoCPU(t *testing.T) {
	for name, spoil := range map[string]func(*laneFix){
		"no state file yet":  func(f *laneFix) { _ = os.Remove(f.state) },
		"unreadable":         func(f *laneFix) { f.write(f.state, `{"at_unix_ms":17`) },
		"another boot":       func(f *laneFix) { f.boot(1600009999) },
		"clock did not move": func(f *laneFix) { f.after(-300 * time.Second) },
		"clock did not move on since the previous": func(f *laneFix) { f.after(-time.Hour) },
	} {
		t.Run(name, func(t *testing.T) {
			f := newLaneFix(t)
			panes := map[int]string{200: "c-123"}
			f.procs(laneProc{pid: 200, own: 1000, rssMB: 8})
			f.want("seed", panes, false, "c-123 0.00 8 0")
			f.after(300 * time.Second)
			f.log = nil
			spoil(f)
			f.procs(laneProc{pid: 200, own: 4000, rssMB: 8})
			f.want("spoiled", panes, false, "c-123 0.00 8 0")
			if len(f.log) != 1 || !strings.Contains(f.log[0], name) {
				t.Errorf("log %q, want one line with %q", f.log, name)
			}
			f.after(300 * time.Second)
			f.procs(laneProc{pid: 200, own: 7000, rssMB: 8})
			f.want("recovered", panes, true, "c-123 0.10 8 0")
		})
	}
}

func TestBoxLaneUsageUnreadable(t *testing.T) {
	f := newLaneFix(t)
	panes := map[int]string{200: "c-123"}
	f.procs(laneProc{pid: 200, rssMB: 8})
	f.write(filepath.Join(f.s.Proc, "201", "stat"), "201 (x) S 200 1\n")
	f.write(filepath.Join(f.s.Proc, "202", "stat"), "202 (x) S 200"+strings.Repeat(" ?", 30)+"\n")
	if err := os.MkdirAll(filepath.Join(f.s.Proc, "203"), 0o700); err != nil { // ended during the walk
		t.Fatal(err)
	}
	f.want("half-read processes are left out", panes, false, "c-123 0.00 8 0")

	good := f.state
	f.state = filepath.Join(good, "below-a-file")
	f.want("an unwritable state still gives the lanes", panes, false, "c-123 0.00 8 0")
	if l := strings.Join(f.log, "\n"); !strings.Contains(l, "WARN the sample was not saved") {
		t.Errorf("log %q, want the WARN", l)
	}
	s := f.s
	s.Proc += "-none"
	if _, err := s.LaneUsage(panes, good); err == nil {
		t.Error("no /proc gave a sample")
	}
	s = f.s
	s.Stat += "-none"
	if _, err := s.LaneUsage(panes, good); err == nil {
		t.Error("no /proc/stat gave a sample")
	}
}

func TestBoxWindowAgent(t *testing.T) {
	for name, want := range map[string]string{
		"c-100": "c-100", "c-100@box-a": "c-100", "c-100@box-a the title": "c-100", "box-a: c-100 the title": "c-100",
		"box-a: c-100@box-a": "c-100", "CLE-07 > wip": "CLE-07", "c-100 fix: a thing": "c-100",
		"": "", "bash": "", "c-1000": "", "c-000": "", "xc-100": "", "a b: c-100": "", "HUM-10": "", "box-a:c-100": "",
	} {
		if got := boxWindowAgent(name); got != want {
			t.Errorf("window %q -> %q, want %q", name, got, want)
		}
	}
}
