package hubclient

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"strconv"
	"strings"
	"testing"
	"time"
)

// SPL-8700: cpu_pct is the /proc/stat delta since the previous box-stats
// sample (its state file), over the cores this process may run on; with no
// usable previous read it falls back to the 250 ms window and says so.

// boxCPUFix is a sampler on boxFixtures with a state file, a fixed clock at
// t0 + 300 s, a log, and a window that, if taken, writes an idle-only
// /proc/stat (so the fallback reads a cpu_pct of 0, never the delta's).
type boxCPUFix struct {
	s      BoxSampler
	dir    string
	log    *[]string
	waited *time.Duration
}

var boxCPUT0 = time.Unix(1700000000, 0)

func newBoxCPUFix(t *testing.T, stat string) boxCPUFix {
	t.Helper()
	dir, s := boxFixtures(t)
	if err := os.WriteFile(s.Stat, []byte(stat), 0o600); err != nil {
		t.Fatal(err)
	}
	f := boxCPUFix{dir: dir, log: &[]string{}, waited: new(time.Duration)}
	s.CPUState = filepath.Join(dir, "box-stats", "cpu-state.json")
	s.Now = func() time.Time { return boxCPUT0.Add(300 * time.Second) }
	s.Log = func(l string) { *f.log = append(*f.log, l) }
	s.CPUWait = func(_ context.Context, d time.Duration) error {
		*f.waited = d
		return nil // the second read equals the first: 0 % busy
	}
	f.s = s
	return f
}

// prev writes the state file: stat read at `at`, on boot btime.
func (f boxCPUFix) prev(t *testing.T, stat string, at time.Time) {
	t.Helper()
	st, err := readBoxCPUStatString(t, f.dir, stat)
	if err != nil {
		t.Fatal(err)
	}
	raw, _ := json.Marshal(boxCPUStateFile{At: at.UnixMilli(), Btime: st.btime, All: st.all, Cores: st.cores, Core: st.core})
	if err := os.MkdirAll(filepath.Dir(f.s.CPUState), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(f.s.CPUState, raw, 0o600); err != nil {
		t.Fatal(err)
	}
}

func readBoxCPUStatString(t *testing.T, dir, stat string) (boxCPUStat, error) {
	p := filepath.Join(dir, "stat-prev")
	if err := os.WriteFile(p, []byte(stat), 0o600); err != nil {
		t.Fatal(err)
	}
	return readBoxCPUStat(p)
}

func (f boxCPUFix) collect(t *testing.T) float64 {
	t.Helper()
	got, err := f.s.Collect(context.Background())
	if err != nil || got.Stat.CPUPct == nil {
		t.Fatalf("collect: cpu_pct %v err %v", got.Stat.CPUPct, err)
	}
	return *got.Stat.CPUPct
}

const boxFixBtime = "btime 1690000000\n"

// RED CONTROL: make cpuPrev always return false (the 250 ms window only, as
// on origin/master): cpu_pct reads 0 (the window's) instead of 60 and the
// test fails.
func TestBoxCPUDeltaSincePreviousSample(t *testing.T) {
	f := newBoxCPUFix(t, boxFixStat2+boxFixBtime)
	f.prev(t, boxFixStat1+boxFixBtime, boxCPUT0)
	if got := f.collect(t); got != 60 {
		t.Fatalf("cpu_pct %.1f, want 60.0 (active 600 of 1000 since the previous sample)", got)
	}
	if *f.waited != 0 {
		t.Fatalf("the delta took the %s window too", *f.waited)
	}
	if len(*f.log) != 1 || !strings.Contains((*f.log)[0], "cpu_pct 60.0 since the previous sample (5m0s)") {
		t.Fatalf("log %q, want the delta's source line", *f.log)
	}
	// The state now holds this read, for the next sample.
	var st boxCPUStateFile
	raw, err := os.ReadFile(f.s.CPUState)
	if err != nil || json.Unmarshal(raw, &st) != nil {
		t.Fatalf("state after the sample: %s %v", raw, err)
	}
	cur, _ := readBoxCPUStatString(t, f.dir, boxFixStat2+boxFixBtime)
	if st.At != boxCPUT0.Add(300*time.Second).UnixMilli() || st.All != cur.all || !reflect.DeepEqual(st.Core, cur.core) || st.Btime != 1690000000 {
		t.Fatalf("state %+v, want this read at t0+300s", st)
	}
}

// Every unusable previous read falls back to the window and says why; the
// state file is written either way, so the next tick has a delta.
func TestBoxCPUFallbackToWindow(t *testing.T) {
	cases := []struct {
		name, why string
		setup     func(t *testing.T, f boxCPUFix)
	}{
		{"first run", "no previous sample: no state file yet", func(*testing.T, boxCPUFix) {}},
		{"stale", "previous sample stale: 16m0s old", func(t *testing.T, f boxCPUFix) {
			f.prev(t, boxFixStat1+boxFixBtime, boxCPUT0.Add(300*time.Second-16*time.Minute))
		}},
		{"another boot", "previous sample from another boot", func(t *testing.T, f boxCPUFix) {
			f.prev(t, boxFixStat1+"btime 1680000000\n", boxCPUT0)
		}},
		{"broken", "unreadable previous sample", func(t *testing.T, f boxCPUFix) {
			if err := os.MkdirAll(filepath.Dir(f.s.CPUState), 0o700); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(f.s.CPUState, []byte("{not json"), 0o600); err != nil {
				t.Fatal(err)
			}
		}},
		{"too young", "previous sample only 100ms old", func(t *testing.T, f boxCPUFix) {
			f.prev(t, boxFixStat1+boxFixBtime, boxCPUT0.Add(300*time.Second-100*time.Millisecond))
		}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			f := newBoxCPUFix(t, boxFixStat2+boxFixBtime)
			c.setup(t, f)
			if got := f.collect(t); got != 0 {
				t.Fatalf("cpu_pct %.1f, want 0.0 (the fixture window)", got)
			}
			if *f.waited != boxSampleCPUWindow {
				t.Fatalf("window %s, want %s", *f.waited, boxSampleCPUWindow)
			}
			if len(*f.log) != 1 || !strings.Contains((*f.log)[0], "over a 250 ms window ("+c.why+")") {
				t.Fatalf("log %q, want the fallback and %q", *f.log, c.why)
			}
			if _, err := os.Stat(f.s.CPUState); err != nil {
				t.Fatalf("no state written for the next tick: %v", err)
			}
		})
	}
	// No state file configured (the Refresh-now path): the window, no file.
	f := newBoxCPUFix(t, boxFixStat2+boxFixBtime)
	f.s.CPUState = ""
	if got := f.collect(t); got != 0 || *f.waited != boxSampleCPUWindow || !strings.Contains((*f.log)[0], "(no state file)") {
		t.Fatalf("no CPUState: cpu_pct %.1f window %s log %q", got, *f.waited, *f.log)
	}
}

// Four cores, the process allowed 0-1: since the previous sample cpu0 is
// 40 % busy, cpu1 20 %, cpu2 and cpu3 100 %. All four read 65 %; the two
// allowed read 30 %, the busy share of the cores a lane can run on.
const boxFix4Prev = "cpu  400 0 400 3200 0 0 0 0\n" +
	"cpu0 100 0 100 800 0 0 0 0\ncpu1 100 0 100 800 0 0 0 0\ncpu2 100 0 100 800 0 0 0 0\ncpu3 100 0 100 800 0 0 0 0\n" + boxFixBtime
const boxFix4Cur = "cpu  3000 0 400 4600 0 0 0 0\n" +
	"cpu0 500 0 100 1400 0 0 0 0\ncpu1 300 0 100 1600 0 0 0 0\ncpu2 1100 0 100 800 0 0 0 0\ncpu3 1100 0 100 800 0 0 0 0\n" + boxFixBtime

// RED CONTROL: return a.all, b.all from boxCPUAgg whatever allowed says (the
// all-core line, as on origin/master): the 0-1 case reads 65 and fails.
func TestBoxCPUAllowedCores(t *testing.T) {
	for _, c := range []struct {
		status string
		want   float64
		cores  string
	}{
		{"Name:\tspool\nCpus_allowed_list:\t0-1\n", 30, "2 of 4 cores"},
		{"Name:\tspool\nCpus_allowed_list:\t0-3\n", 65, "all 4 cores"},
		{"Name:\tspool\n", 65, "all 4 cores"},
		{"Cpus_allowed_list:\t0-x\n", 65, "all 4 cores"},
		{"Cpus_allowed_list:\t8-9\n", 65, "all 4 cores"},
	} {
		f := newBoxCPUFix(t, boxFix4Cur)
		f.prev(t, boxFix4Prev, boxCPUT0)
		f.s.Status = filepath.Join(f.dir, "status")
		if err := os.WriteFile(f.s.Status, []byte(c.status), 0o600); err != nil {
			t.Fatal(err)
		}
		got, err := f.s.Collect(context.Background())
		if err != nil || got.Stat.CPUPct == nil || *got.Stat.CPUPct != c.want {
			t.Fatalf("status %q: cpu_pct %s err %v, want %.1f", c.status, boxPctSaid(got.Stat.CPUPct), err, c.want)
		}
		if !reflect.DeepEqual(got.Snapshot.CPUCoresPct, []float64{40, 20, 100, 100}) {
			t.Fatalf("status %q: cores %v, want every core listed", c.status, got.Snapshot.CPUCoresPct)
		}
		if !strings.Contains((*f.log)[0], c.cores) {
			t.Fatalf("status %q: log %q, want %q", c.status, *f.log, c.cores)
		}
	}
}

func TestBoxCPUList(t *testing.T) {
	for in, want := range map[string][]string{
		"0":           {"cpu0"},
		"0-2,5":       {"cpu0", "cpu1", "cpu2", "cpu5"},
		"0-5,8-11,16": {"cpu0", "cpu1", "cpu2", "cpu3", "cpu4", "cpu5", "cpu8", "cpu9", "cpu10", "cpu11", "cpu16"},
	} {
		got := boxCPUList(in)
		if len(got) != len(want) {
			t.Fatalf("%q -> %v, want %v", in, got, want)
		}
		for _, n := range want {
			if !got[n] {
				t.Fatalf("%q -> %v, missing %s", in, got, n)
			}
		}
	}
	for _, in := range []string{"", "x", "1-", "-1", "3-1", "0,,1", "0-1 ", "0-99999"} {
		if got := boxCPUList(in); got != nil {
			t.Errorf("%q -> %v, want nil", in, got)
		}
	}
}

func boxPctSaid(p *float64) string {
	if p == nil {
		return "nil"
	}
	return strconv.FormatFloat(*p, 'f', 1, 64)
}
