// SPDX-License-Identifier: AGPL-3.0-only

package sysload

import (
	"context"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// fixture is a mocked /proc and /sys/fs/cgroup tree in a per-test temp dir.
// The process sits in /spl.slice/lanes.slice/lane.scope.
type fixture struct {
	t         *testing.T
	proc, cg  string
	now       time.Time
	leaf      string
	slept     []time.Duration
	onSleep   func()
	cancelled bool
}

const leafCgroup = "/spl.slice/lanes.slice/lane.scope"

func newFixture(t *testing.T) *fixture {
	t.Helper()
	root := t.TempDir()
	f := &fixture{t: t, proc: filepath.Join(root, "proc"), cg: filepath.Join(root, "cgroup"),
		now: time.Date(2026, 12, 22, 12, 0, 0, 0, time.UTC)}
	f.leaf = filepath.Join(f.cg, leafCgroup)
	f.write(filepath.Join(f.proc, "self", "cgroup"), "0::"+leafCgroup+"\n")
	if err := os.MkdirAll(f.leaf, 0o755); err != nil {
		t.Fatal(err)
	}
	f.stat(0, 0, 0, 0)
	f.meminfo(1000000, 1000000, 1000000)
	f.psi("cpu", 0)
	f.psi("memory", 0)
	return f
}

func (f *fixture) write(path, body string) {
	f.t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		f.t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		f.t.Fatal(err)
	}
}

// cgFile writes a cgroup file at rel (a path under the cgroup root).
func (f *fixture) cgFile(rel, name, body string) {
	f.write(filepath.Join(f.cg, rel, name), body)
}

// stat writes /proc/stat in USER_HZ ticks: user, system, idle, iowait.
func (f *fixture) stat(user, system, idle, iowait uint64) {
	f.write(filepath.Join(f.proc, "stat"), fmt.Sprintf(
		"cpu  %d 0 %d %d %d 0 0 0 0 0\ncpu0 %d 0 %d %d %d 0 0 0 0 0\nbtime 1766400000\nprocs_running 3\n",
		user, system, idle, iowait, user, system, idle, iowait))
}

func (f *fixture) meminfo(totalKB, freeKB, availKB uint64) {
	f.write(filepath.Join(f.proc, "meminfo"), fmt.Sprintf(
		"MemTotal:       %d kB\nMemFree:        %d kB\nMemAvailable:   %d kB\nBuffers:        0 kB\nCached:         0 kB\n",
		totalKB, freeKB, availKB))
}

func (f *fixture) psi(resource string, avg10 float64) {
	f.write(filepath.Join(f.proc, "pressure", resource), fmt.Sprintf(
		"some avg10=%.2f avg60=0.00 avg300=0.00 total=1\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=0\n", avg10))
}

func (f *fixture) collector() *Collector {
	f.t.Helper()
	c, err := NewCollector(Paths{Proc: f.proc, CgroupRoot: f.cg})
	if err != nil {
		f.t.Fatal(err)
	}
	c.Now = func() time.Time { return f.now }
	c.Sleep = func(ctx context.Context, d time.Duration) error {
		f.slept = append(f.slept, d)
		if f.onSleep != nil {
			f.onSleep()
		}
		if f.cancelled {
			return context.Canceled
		}
		f.now = f.now.Add(d)
		return nil
	}
	return c
}

func near(t *testing.T, what string, got, want float64) {
	t.Helper()
	if math.Abs(got-want) > 1e-9 {
		t.Fatalf("%s = %v, want %v", what, got, want)
	}
}

// delta samples once, applies change, advances the clock by 1 s, samples again.
func (f *fixture) delta(change func()) Reading {
	f.t.Helper()
	c := f.collector()
	a, err := c.Sample()
	if err != nil {
		f.t.Fatal(err)
	}
	change()
	f.now = f.now.Add(time.Second)
	b, err := c.Sample()
	if err != nil {
		f.t.Fatal(err)
	}
	r, err := Delta(a, b)
	if err != nil {
		f.t.Fatal(err)
	}
	return r
}

// The CPU % is the delta between two samples: 30 % busy in the window,
// while the counters since boot read 20 % and 25 % (the instantaneous trap).
func TestHostCPUIsADelta(t *testing.T) {
	f := newFixture(t)
	f.stat(100, 100, 800, 0)
	r := f.delta(func() { f.stat(400, 100, 1300, 200) })
	near(t, "HostCPUPct", r.HostCPUPct, 30)
	near(t, "CPUPct (no cgroup quota)", r.CPUPct, 30)
	near(t, "CgroupCPUPct", r.CgroupCPUPct, 0)
}

func TestHostCPUCountsIowaitAsIdle(t *testing.T) {
	got, err := HostCPUPct(CPUTimes{Idle: 0, Total: 0}, CPUTimes{Idle: 50 + 25, Total: 100})
	if err != nil {
		t.Fatal(err)
	}
	near(t, "HostCPUPct", got, 25)
}

func TestHostCPUNeedsTwoDistinctSamples(t *testing.T) {
	_, err := HostCPUPct(CPUTimes{Idle: 5, Total: 10}, CPUTimes{Idle: 5, Total: 10})
	if err == nil || !strings.Contains(err.Error(), "did not advance") {
		t.Fatalf("want a did-not-advance error, got %v", err)
	}
}

// RAM is MemTotal - MemAvailable: 40 %. MemFree would have read 95 %.
func TestRAMUsesMemAvailableNeverMemFree(t *testing.T) {
	f := newFixture(t)
	f.meminfo(1000000, 50000, 600000)
	r := f.delta(func() { f.stat(10, 10, 80, 0) })
	near(t, "HostRAMPct", r.HostRAMPct, 40)
	near(t, "RAMPct", r.RAMPct, 40)
}

func TestMeminfoWithoutMemAvailableFails(t *testing.T) {
	f := newFixture(t)
	f.write(filepath.Join(f.proc, "meminfo"), "MemTotal: 1000 kB\nMemFree: 10 kB\n")
	_, err := f.collector().Sample()
	if err == nil || !strings.Contains(err.Error(), "MemAvailable") {
		t.Fatalf("want a MemAvailable error, got %v", err)
	}
}

// cpu.max set on the lanes slice (2 cores), a looser one above it and none
// on the scope: the tightest wins, 1.8 core-seconds in 1 s is 90 % of it,
// and max(host 30, cgroup 90) is 90.
func TestCgroupCPUQuotaTightestAncestorAndMax(t *testing.T) {
	f := newFixture(t)
	f.cgFile("/spl.slice", "cpu.max", "400000 100000\n")
	f.cgFile("/spl.slice", "cpu.stat", "usage_usec 0\n")
	f.cgFile("/spl.slice/lanes.slice", "cpu.max", "200000 100000\n")
	f.cgFile("/spl.slice/lanes.slice", "cpu.stat", "usage_usec 1000\nuser_usec 1000\n")
	f.cgFile(leafCgroup, "cpu.max", "max 100000\n")
	f.stat(100, 100, 800, 0)
	r := f.delta(func() {
		f.stat(400, 100, 1300, 200)
		f.cgFile("/spl.slice/lanes.slice", "cpu.stat", "usage_usec 1801000\nuser_usec 1801000\n")
	})
	near(t, "CgroupCPUPct", r.CgroupCPUPct, 90)
	near(t, "HostCPUPct", r.HostCPUPct, 30)
	near(t, "CPUPct", r.CPUPct, 90)
}

// A quota of "max" everywhere means host numbers only.
func TestCgroupCPUMaxIsNoQuota(t *testing.T) {
	f := newFixture(t)
	f.cgFile(leafCgroup, "cpu.max", "max 100000\n")
	f.stat(100, 100, 800, 0)
	r := f.delta(func() { f.stat(400, 100, 1300, 200) })
	near(t, "CgroupCPUPct", r.CgroupCPUPct, 0)
	near(t, "CPUPct", r.CPUPct, 30)
}

// memory.max 1000 on the scope, current 900, inactive_file 300: 60 %;
// max(host 40, cgroup 60) is 60. A looser parent limit is ignored.
func TestCgroupMemoryLimitAndMax(t *testing.T) {
	f := newFixture(t)
	f.meminfo(1000000, 50000, 600000)
	f.cgFile("/spl.slice", "memory.max", "5000\n")
	f.cgFile(leafCgroup, "memory.max", "1000\n")
	f.cgFile(leafCgroup, "memory.current", "900\n")
	f.cgFile(leafCgroup, "memory.stat", "anon 600\nactive_file 0\ninactive_file 300\n")
	r := f.delta(func() { f.stat(10, 10, 80, 0) })
	near(t, "CgroupRAMPct", r.CgroupRAMPct, 60)
	near(t, "HostRAMPct", r.HostRAMPct, 40)
	near(t, "RAMPct", r.RAMPct, 60)
}

// The host number wins when it is the higher one.
func TestCgroupMemoryUnderHost(t *testing.T) {
	f := newFixture(t)
	f.meminfo(1000000, 50000, 100000)
	f.cgFile(leafCgroup, "memory.max", "1000\n")
	f.cgFile(leafCgroup, "memory.current", "500\n")
	f.cgFile(leafCgroup, "memory.stat", "inactive_file 400\n")
	r := f.delta(func() { f.stat(10, 10, 80, 0) })
	near(t, "CgroupRAMPct", r.CgroupRAMPct, 10)
	near(t, "RAMPct", r.RAMPct, 90)
}

func TestCgroupMemoryMaxIsNoLimit(t *testing.T) {
	f := newFixture(t)
	f.meminfo(1000000, 50000, 600000)
	f.cgFile(leafCgroup, "memory.max", "max\n")
	r := f.delta(func() { f.stat(10, 10, 80, 0) })
	near(t, "CgroupRAMPct", r.CgroupRAMPct, 0)
	near(t, "RAMPct", r.RAMPct, 40)
}

func TestCgroupFilesMalformed(t *testing.T) {
	for _, tc := range []struct{ name, body string }{
		{"cpu.max", "200000\n"},
		{"cpu.max", "abc 100000\n"},
		{"memory.max", "lots\n"},
		{"memory.max", "0\n"},
	} {
		f := newFixture(t)
		f.cgFile(leafCgroup, tc.name, tc.body)
		if _, err := f.collector().Sample(); err == nil {
			t.Errorf("%s %q: want an error", tc.name, tc.body)
		}
	}
}

func TestCgroupLimitWithoutCounterFails(t *testing.T) {
	f := newFixture(t)
	f.cgFile(leafCgroup, "memory.max", "1000\n")
	f.cgFile(leafCgroup, "memory.current", "900\n")
	f.cgFile(leafCgroup, "memory.stat", "anon 900\n")
	_, err := f.collector().Sample()
	if err == nil || !strings.Contains(err.Error(), "inactive_file") {
		t.Fatalf("want a no-inactive_file error, got %v", err)
	}
}

func TestPercentFunctionsClamp(t *testing.T) {
	near(t, "CgroupCPUPct over quota", CgroupCPUPct(5_000_000, time.Second, 2), 100)
	near(t, "CgroupCPUPct no elapsed", CgroupCPUPct(1, 0, 2), 0)
	near(t, "CgroupCPUPct no quota", CgroupCPUPct(1, time.Second, 0), 0)
	near(t, "CgroupRAMPct current under inactive", CgroupRAMPct(100, 300, 1000), 0)
	near(t, "CgroupRAMPct no limit", CgroupRAMPct(900, 0, 0), 0)
	near(t, "HostRAMPct available over total", HostRAMPct(100, 200), 0)
	near(t, "HostRAMPct no total", HostRAMPct(0, 0), 0)
}

func TestPSIReadAndAbsent(t *testing.T) {
	f := newFixture(t)
	f.psi("cpu", 16.5)
	f.psi("memory", 5.25)
	s, err := f.collector().Sample()
	if err != nil {
		t.Fatal(err)
	}
	near(t, "PSICPUAvg10", s.PSICPUAvg10, 16.5)
	near(t, "PSIMemAvg10", s.PSIMemAvg10, 5.25)

	if err := os.RemoveAll(filepath.Join(f.proc, "pressure")); err != nil {
		t.Fatal(err)
	}
	s, err = f.collector().Sample()
	if err != nil {
		t.Fatalf("a kernel without PSI must read 0, got %v", err)
	}
	near(t, "PSICPUAvg10 absent", s.PSICPUAvg10, 0)
}

func TestPSIMalformedFails(t *testing.T) {
	f := newFixture(t)
	f.write(filepath.Join(f.proc, "pressure", "memory"), "full avg10=1.00 avg60=0.00 avg300=0.00 total=0\n")
	if _, err := f.collector().Sample(); err == nil {
		t.Fatal("a PSI file with no some line must fail, not read 0")
	}
}

// Measure waits at least MinWindow between its two samples.
func TestMeasureWindowAtLeastOneSecond(t *testing.T) {
	f := newFixture(t)
	f.stat(100, 100, 800, 0)
	f.onSleep = func() { f.stat(400, 100, 1300, 200) }
	r, err := f.collector().Measure(context.Background(), 10*time.Millisecond)
	if err != nil {
		t.Fatal(err)
	}
	if len(f.slept) != 1 || f.slept[0] != MinWindow {
		t.Fatalf("slept %v, want [%v]", f.slept, MinWindow)
	}
	near(t, "CPUPct", r.CPUPct, 30)
}

func TestMeasureCancelled(t *testing.T) {
	f := newFixture(t)
	f.cancelled = true
	if _, err := f.collector().Measure(context.Background(), time.Second); err == nil {
		t.Fatal("want the context error")
	}
}

func TestSelfCgroupResolution(t *testing.T) {
	f := newFixture(t)
	got, err := selfCgroup(f.proc)
	if err != nil || got != leafCgroup {
		t.Fatalf("selfCgroup = %q, %v", got, err)
	}
	f.write(filepath.Join(f.proc, "self", "cgroup"), "1:name=systemd:/x\n")
	if got, _ := selfCgroup(f.proc); got != "/" {
		t.Fatalf("no 0:: line: got %q, want /", got)
	}
	if got, _ := selfCgroup(filepath.Join(f.proc, "nope")); got != "/" {
		t.Fatalf("no file: got %q, want /", got)
	}
}

func TestNewCollectorBadProc(t *testing.T) {
	if _, err := NewCollector(Paths{Proc: filepath.Join(t.TempDir(), "missing")}); err == nil {
		t.Fatal("want an error for a missing proc mount")
	}
}
