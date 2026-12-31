package hubclient

import (
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 199 row B3 part 1 (SPL-7152): the lanes' memory from a fixture
// /proc and panes. AC-17: a process with no pane and a role seat add nothing.

// laneProc is a fixture process: ticks own / child, memory in MB; comm "" = "x".
type laneProc struct {
	pid, ppid, start, own, child, rssMB, swapMB int
	comm                                        string
}

// laneFix is a sampler on a fixture /proc.
type laneFix struct {
	t *testing.T
	s BoxSampler
}

func newLaneFix(t *testing.T) *laneFix {
	return &laneFix{t: t, s: BoxSampler{Proc: filepath.Join(t.TempDir(), "proc")}}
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

// want samples and compares: "<id> <rss MB> <swap MB>" per lane.
func (f *laneFix) want(why string, panes map[int]string, lanes ...string) {
	f.t.Helper()
	got, err := f.s.LaneUsage(panes)
	if err != nil {
		f.t.Fatalf("%s: %v", why, err)
	}
	rows := []string{}
	for _, l := range got {
		if l != (store.BoxLaneUsage{AgentID: l.AgentID, RSSKB: l.RSSKB, SwapKB: l.SwapKB}) {
			f.t.Errorf("%s: %+v sets more than the memory", why, l)
		}
		rows = append(rows, fmt.Sprintf("%s %d %d", l.AgentID, l.RSSKB/1024, l.SwapKB/1024))
	}
	if !reflect.DeepEqual(rows, append([]string{}, lanes...)) {
		f.t.Errorf("%s:\n got %q\nwant %q", why, rows, lanes)
	}
}

func TestBoxLaneUsageAC17(t *testing.T) {
	f := newLaneFix(t)
	panes := map[int]string{200: "c-123@box-a a title", 210: "box-a: g-007 title", 220: "c-001@box-a", 230: "notes", 240: "c-123@box-a"}
	f.procs([]laneProc{
		{pid: 1, own: 10, rssMB: 9},
		{pid: 50, ppid: 1, own: 30000, rssMB: 900, comm: "postgres"},
		{pid: 60, ppid: 1, own: 30000, rssMB: 900, swapMB: 9, comm: "Runner.Worker"},
		{pid: 200, ppid: 1, rssMB: 1},
		{pid: 201, ppid: 200, own: 15000, rssMB: 300, swapMB: 2, comm: "a) S 1 (b c"},
		{pid: 210, ppid: 1, child: 3000, rssMB: 5},
		{pid: 220, ppid: 1, own: 30000, rssMB: 700},
		{pid: 221, ppid: 220, own: 30000, rssMB: 700},
		{pid: 230, ppid: 200, own: 30000, rssMB: 700}, // the nearest pane decides, and it names no agent
		{pid: 240, ppid: 1, own: 7500, rssMB: 10},     // a second pane of c-123
		{pid: 70, ppid: 71, own: 30000, rssMB: 700},   // a parent chain that loops
		{pid: 71, ppid: 70},
	}...)
	f.want("the lanes", panes, "c-123 311 2", "g-007 5 0")
	f.want("no panes", nil)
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
	f.want("half-read processes are left out", panes, "c-123 8 0")
	f.s.Proc += "-none"
	if _, err := f.s.LaneUsage(panes); err == nil {
		t.Error("no /proc gave a sample")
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
