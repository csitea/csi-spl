// SPDX-License-Identifier: AGPL-3.0-only

package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/sysload"
)

// tree writes a mocked /proc and an empty cgroup root; it returns the two
// paths and a func that writes /proc/stat with the given busy and idle ticks.
func tree(t *testing.T) (proc, cg string, stat func(busy, idle uint64)) {
	t.Helper()
	root := t.TempDir()
	proc, cg = filepath.Join(root, "proc"), filepath.Join(root, "cgroup")
	put := func(rel, body string) {
		p := filepath.Join(proc, rel)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.MkdirAll(cg, 0o755); err != nil {
		t.Fatal(err)
	}
	put("self/cgroup", "0::/\n")
	put("meminfo", "MemTotal: 1000 kB\nMemFree: 10 kB\nMemAvailable: 319 kB\n")
	put("pressure/cpu", "some avg10=1.24 avg60=0.00 avg300=0.00 total=1\n")
	put("pressure/memory", "some avg10=0.00 avg60=0.00 avg300=0.00 total=1\n")
	stat = func(busy, idle uint64) { put("stat", fmt.Sprintf("cpu  %d 0 0 %d 0 0 0 0 0 0\n", busy, idle)) }
	stat(0, 0)
	return proc, cg, stat
}

// fakeClock makes newCollector's Sleep advance the ticks instead of waiting:
// each sleep adds busy ticks and 1000-busy idle ticks from loads in turn.
func fakeClock(t *testing.T, stat func(busy, idle uint64), loads ...uint64) *[]time.Duration {
	t.Helper()
	var slept []time.Duration
	var busy, idle uint64
	old := newCollector
	t.Cleanup(func() { newCollector = old })
	newCollector = func(p sysload.Paths) (*sysload.Collector, error) {
		c, err := old(p)
		if err != nil {
			return nil, err
		}
		c.Sleep = func(ctx context.Context, d time.Duration) error {
			slept = append(slept, d)
			if len(loads) > 0 {
				busy, idle = busy+loads[0]*10, idle+(100-loads[0])*10
				loads = loads[1:]
				stat(busy, idle)
			}
			return nil
		}
		return c, nil
	}
	return &slept
}

func TestHwloadOneLine(t *testing.T) {
	proc, cg, stat := tree(t)
	slept := fakeClock(t, stat, 76)
	var out, errb bytes.Buffer
	code := run(context.Background(), []string{"-proc", proc, "-cgroup-root", cg, "-window", "10ms"}, &out, &errb)
	if code != 0 {
		t.Fatalf("exit %d, stderr %s", code, errb.String())
	}
	want := `{"hw_load_pct":76,"cpu_pct":76,"ram_pct":68.1,"psi_cpu_avg10":1.2,"psi_mem_avg10":0,"action":"HOLD"}` + "\n"
	if out.String() != want {
		t.Fatalf("out\n got %s\nwant %s", out.String(), want)
	}
	if len(*slept) != 1 || (*slept)[0] != sysload.MinWindow {
		t.Fatalf("slept %v, want one MinWindow (a -window under 1s is raised)", *slept)
	}
}

// -n 4: four lines, smoothed, walking SCALE_UP -> HOLD -> HOLD -> THROTTLE.
func TestHwloadSeriesSmoothed(t *testing.T) {
	proc, cg, stat := tree(t)
	// one load per sleep: window, pause, window, pause, ...
	slept := fakeClock(t, stat, 20, 0, 100, 0, 100, 0, 100)
	var out, errb bytes.Buffer
	code := run(context.Background(), []string{"-proc", proc, "-cgroup-root", cg, "-n", "4", "-every", "2s"}, &out, &errb)
	if code != 0 {
		t.Fatalf("exit %d, stderr %s", code, errb.String())
	}
	var got []sysload.Status
	for _, line := range strings.Split(strings.TrimSpace(out.String()), "\n") {
		var s sysload.Status
		if err := json.Unmarshal([]byte(line), &s); err != nil {
			t.Fatal(err)
		}
		got = append(got, s)
	}
	// raw = max(cpu, ram 68.1): 68.1, 100, 100, 100 -> ema 68.1, 77.67,
	// 84.37, 89.06.
	want := []struct {
		load float64
		act  sysload.Action
	}{{68.1, sysload.ScaleUp}, {77.7, sysload.Hold}, {84.4, sysload.Hold}, {89.1, sysload.Throttle}}
	if len(got) != len(want) {
		t.Fatalf("%d lines, want %d: %s", len(got), len(want), out.String())
	}
	for i, w := range want {
		if got[i].HWLoadPct != w.load || got[i].Action != w.act {
			t.Errorf("line %d %+v, want %.1f %s", i+1, got[i], w.load, w.act)
		}
	}
	if (*slept)[1] != time.Second {
		t.Fatalf("pause %v, want every-window = 1s", (*slept)[1])
	}
}

func TestHwloadBadFlags(t *testing.T) {
	for _, args := range [][]string{{"-n", "0"}, {"-bogus"}, {"extra"}, {"-psi-mem-max", "-1"}, {"-psi-cpu-max", "x"}} {
		var out, errb bytes.Buffer
		if code := run(context.Background(), args, &out, &errb); code != 2 {
			t.Errorf("%v: exit %d, want 2", args, code)
		}
	}
}

func TestHwloadUnreadableSource(t *testing.T) {
	var out, errb bytes.Buffer
	code := run(context.Background(), []string{"-proc", filepath.Join(t.TempDir(), "none")}, &out, &errb)
	if code != 1 || !strings.Contains(errb.String(), "hwload:") {
		t.Fatalf("exit %d stderr %q, want 1 and a hwload: line", code, errb.String())
	}
	proc, cg, _ := tree(t)
	fakeClock(t, func(uint64, uint64) {}) // the ticks never advance
	errb.Reset()
	code = run(context.Background(), []string{"-proc", proc, "-cgroup-root", cg}, &out, &errb)
	if code != 1 || !strings.Contains(errb.String(), "did not advance") {
		t.Fatalf("exit %d stderr %q, want 1 and did-not-advance", code, errb.String())
	}
}

// -psi-cpu-max: the same reading (psi cpu 1.24, cpu 30, ram 68.1) is SCALE_UP
// under the default marks and THROTTLE at 86 once a mark is under its PSI
// (spawn admission passes the cnf's marks, spec 122 section 15.6).
func TestHwloadPSIMarksFromFlags(t *testing.T) {
	for _, c := range []struct {
		args []string
		want string
	}{
		{nil, `"hw_load_pct":68.1,"cpu_pct":30,"ram_pct":68.1,"psi_cpu_avg10":1.2,"psi_mem_avg10":0,"action":"SCALE_UP"`},
		{[]string{"-psi-cpu-max", "1"}, `"hw_load_pct":86,"cpu_pct":30,"ram_pct":68.1,"psi_cpu_avg10":1.2,"psi_mem_avg10":0,"action":"THROTTLE"`},
		{[]string{"-psi-mem-max", "5", "-psi-cpu-max", "15"}, `"action":"SCALE_UP"`},
	} {
		proc, cg, stat := tree(t)
		fakeClock(t, stat, 30)
		var out, errb bytes.Buffer
		args := append([]string{"-proc", proc, "-cgroup-root", cg}, c.args...)
		if code := run(context.Background(), args, &out, &errb); code != 0 {
			t.Fatalf("%v: exit %d, stderr %s", c.args, code, errb.String())
		}
		if !strings.Contains(out.String(), c.want) {
			t.Errorf("%v: got %s, want %s", c.args, out.String(), c.want)
		}
	}
}
