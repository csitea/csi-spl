// SPDX-License-Identifier: AGPL-3.0-only

// Package sysload measures how loaded this box really is, for the fleet's
// spawn admission (spec 122 section 15): one composite hw_load_pct (0-100)
// and a SCALE_UP / HOLD / THROTTLE decision that keeps the fleet in the
// 70-85 % band.
//
// It avoids the three traps that made the old readings false on Debian 13:
//
//   - CPU is a delta of two /proc/stat samples at least MinWindow apart,
//     never an instantaneous snapshot;
//   - RAM is MemTotal - MemAvailable (page cache counts as free), never
//     MemFree;
//   - inside a cgroup v2 slice or container the cgroup's own limits count
//     too: cpu.stat usage_usec over the cpu.max quota and
//     memory.current - inactive_file over memory.max, and the higher of the
//     host and the cgroup number wins.
//
// PSI (/proc/pressure/{cpu,memory}, "some avg10") is read as a contention
// override: see Governor. Under memory pressure each lane scope is read too, to
// tell a lane at its own memory.high from a box that is short: see lanes.go.
//
// The host files are parsed with github.com/prometheus/procfs (the owner's
// choice: exact kernel numbers, one small dependency); the cgroup v2 files
// are read directly, since procfs has no cgroup v2 limit reader.
package sysload

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/prometheus/procfs"
)

// MinWindow is the shortest time between the two samples of one CPU reading.
const MinWindow = time.Second

// Paths names the trees a Collector reads. Empty fields take the defaults.
type Paths struct {
	Proc       string // the proc mount, default /proc
	CgroupRoot string // the cgroup v2 mount, default /sys/fs/cgroup
	// Cgroup is this process's cgroup path under CgroupRoot ("/a/b.slice").
	// Empty: read from <Proc>/self/cgroup (the "0::" line).
	Cgroup string
}

// Collector reads one Sample at a time from the kernel.
type Collector struct {
	fs     procfs.FS
	proc   string
	cgRoot string
	cgPath string
	// Now and Sleep are the clock; tests replace them.
	Now   func() time.Time
	Sleep func(ctx context.Context, d time.Duration) error
}

// CPUTimes is the host's cumulative CPU time in seconds.
type CPUTimes struct{ Idle, Total float64 }

// cgroupSample is what the most restrictive cgroup limits read.
type cgroupSample struct {
	cpuDir     string  // the cgroup whose cpu.max is the tightest ("" = none)
	quotaCores float64 // its quota in cores (0 = no quota)
	usageUsec  uint64  // its cpu.stat usage_usec
	memDir     string  // the cgroup whose memory.max is the tightest ("" = none)
	memMax     uint64  // bytes (0 = no limit)
	memCurrent uint64  // memory.current, bytes
	inactive   uint64  // memory.stat inactive_file, bytes
}

// Sample is one read of every source at one instant.
type Sample struct {
	At             time.Time
	host           CPUTimes
	MemTotalKB     uint64
	MemAvailableKB uint64
	cg             cgroupSample
	PSICPUAvg10    float64 // "some avg10" of /proc/pressure/cpu, 0 when absent
	PSIMemAvg10    float64 // "some avg10" of /proc/pressure/memory, 0 when absent
	lanes          []LaneMem
	laneErr        error // the lane scopes could not be read: lanes is nil
}

// Reading is the load between two samples, each number in percent.
type Reading struct {
	HostCPUPct   float64
	CgroupCPUPct float64 // 0 when no cpu.max quota applies
	CPUPct       float64 // max(HostCPUPct, CgroupCPUPct)
	HostRAMPct   float64
	CgroupRAMPct float64 // 0 when no memory.max limit applies
	RAMPct       float64 // max(HostRAMPct, CgroupRAMPct)
	PSICPUAvg10  float64
	PSIMemAvg10  float64

	MemAvailableKB uint64
	Lanes          []LaneMem // read only under memory pressure
	LaneErr        error     // why Lanes is nil, when a scope could not be read
}

// NewCollector opens the proc tree and resolves this process's cgroup.
func NewCollector(p Paths) (*Collector, error) {
	if p.Proc == "" {
		p.Proc = "/proc"
	}
	if p.CgroupRoot == "" {
		p.CgroupRoot = "/sys/fs/cgroup"
	}
	fs, err := procfs.NewFS(p.Proc)
	if err != nil {
		return nil, fmt.Errorf("sysload: proc mount %s: %w", p.Proc, err)
	}
	cg := p.Cgroup
	if cg == "" {
		cg, err = selfCgroup(p.Proc)
		if err != nil {
			return nil, err
		}
	}
	return &Collector{fs: fs, proc: p.Proc, cgRoot: p.CgroupRoot, cgPath: cg,
		Now: time.Now, Sleep: sleepCtx}, nil
}

func sleepCtx(ctx context.Context, d time.Duration) error {
	t := time.NewTimer(d)
	defer t.Stop()
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-t.C:
		return nil
	}
}

// selfCgroup reads the unified-hierarchy path of this process ("0::<path>").
// A box without cgroup v2 answers "/" (host numbers only).
func selfCgroup(proc string) (string, error) {
	b, err := os.ReadFile(filepath.Join(proc, "self", "cgroup"))
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return "/", nil
		}
		return "", fmt.Errorf("sysload: read self cgroup: %w", err)
	}
	for _, line := range strings.Split(string(b), "\n") {
		if p, ok := strings.CutPrefix(line, "0::"); ok {
			return p, nil
		}
	}
	return "/", nil
}

// Measure takes two samples window apart (at least MinWindow) and returns
// the load between them.
func (c *Collector) Measure(ctx context.Context, window time.Duration) (Reading, error) {
	if window < MinWindow {
		window = MinWindow
	}
	a, err := c.Sample()
	if err != nil {
		return Reading{}, err
	}
	if err := c.Sleep(ctx, window); err != nil {
		return Reading{}, err
	}
	b, err := c.Sample()
	if err != nil {
		return Reading{}, err
	}
	return Delta(a, b)
}

// Sample reads every source once.
func (c *Collector) Sample() (Sample, error) {
	s := Sample{At: c.Now()}
	st, err := c.fs.Stat()
	if err != nil {
		return s, fmt.Errorf("sysload: /proc/stat: %w", err)
	}
	t := st.CPUTotal
	// Guest and GuestNice are already counted in User and Nice.
	s.host = CPUTimes{Idle: t.Idle + t.Iowait,
		Total: t.User + t.Nice + t.System + t.Idle + t.Iowait + t.IRQ + t.SoftIRQ + t.Steal}
	mi, err := c.fs.Meminfo()
	if err != nil {
		return s, fmt.Errorf("sysload: /proc/meminfo: %w", err)
	}
	if mi.MemTotal == nil || mi.MemAvailable == nil {
		return s, errors.New("sysload: /proc/meminfo has no MemTotal or MemAvailable (MemFree is never used)")
	}
	s.MemTotalKB, s.MemAvailableKB = *mi.MemTotal, *mi.MemAvailable
	if s.PSICPUAvg10, err = c.psiSome("cpu"); err != nil {
		return s, err
	}
	if s.PSIMemAvg10, err = c.psiSome("memory"); err != nil {
		return s, err
	}
	if s.PSIMemAvg10 > 0 {
		s.lanes, s.laneErr = c.lanes()
	}
	s.cg, err = c.cgroup()
	return s, err
}

// psiSome reads "some avg10" of one resource. A kernel without PSI (no
// file) reads 0; a file that is there but unreadable or malformed is an
// error, never a silent 0 that would hide a stall.
func (c *Collector) psiSome(resource string) (float64, error) {
	ps, err := c.fs.PSIStatsForResource(resource)
	if errors.Is(err, os.ErrNotExist) {
		return 0, nil
	}
	if err != nil {
		return 0, fmt.Errorf("sysload: /proc/pressure/%s: %w", resource, err)
	}
	if ps.Some == nil {
		return 0, fmt.Errorf("sysload: /proc/pressure/%s has no \"some\" line", resource)
	}
	return ps.Some.Avg10, nil
}

// cgroup walks from this process's cgroup up to the root and keeps the
// tightest cpu.max and memory.max: the effective limit is the smallest one
// on the path, wherever it is set (a scope often has no controller files).
func (c *Collector) cgroup() (cgroupSample, error) {
	var cs cgroupSample
	root := filepath.Clean(c.cgRoot)
	dir := filepath.Join(root, filepath.Clean("/"+c.cgPath))
	for {
		if q, ok, err := readCPUMax(dir); err != nil {
			return cs, err
		} else if ok && (cs.quotaCores == 0 || q < cs.quotaCores) {
			cs.quotaCores, cs.cpuDir = q, dir
		}
		if m, ok, err := readMemMax(dir); err != nil {
			return cs, err
		} else if ok && (cs.memMax == 0 || m < cs.memMax) {
			cs.memMax, cs.memDir = m, dir
		}
		if dir == root || len(dir) <= len(root) {
			break
		}
		dir = filepath.Dir(dir)
	}
	return cs, c.cgroupUsage(&cs)
}

// cgroupUsage reads the counters of the cgroups the limits came from.
func (c *Collector) cgroupUsage(cs *cgroupSample) error {
	var err error
	if cs.cpuDir != "" {
		if cs.usageUsec, err = readKey(filepath.Join(cs.cpuDir, "cpu.stat"), "usage_usec"); err != nil {
			return err
		}
	}
	if cs.memDir != "" {
		if cs.memCurrent, err = readUint(filepath.Join(cs.memDir, "memory.current")); err != nil {
			return err
		}
		if cs.inactive, err = readKey(filepath.Join(cs.memDir, "memory.stat"), "inactive_file"); err != nil {
			return err
		}
	}
	return nil
}

// readCPUMax parses cpu.max ("<quota> <period>" or "max <period>").
// ok is false when the file is absent or the quota is "max".
func readCPUMax(dir string) (cores float64, ok bool, err error) {
	b, err := os.ReadFile(filepath.Join(dir, "cpu.max"))
	if errors.Is(err, os.ErrNotExist) {
		return 0, false, nil
	} else if err != nil {
		return 0, false, fmt.Errorf("sysload: %w", err)
	}
	f := strings.Fields(string(b))
	if len(f) != 2 {
		return 0, false, fmt.Errorf("sysload: %s/cpu.max: want \"<quota> <period>\", got %q", dir, b)
	}
	if f[0] == "max" {
		return 0, false, nil
	}
	quota, err1 := strconv.ParseFloat(f[0], 64)
	period, err2 := strconv.ParseFloat(f[1], 64)
	if err1 != nil || err2 != nil || quota <= 0 || period <= 0 {
		return 0, false, fmt.Errorf("sysload: %s/cpu.max: bad numbers %q", dir, b)
	}
	return quota / period, true, nil
}

// readMemMax parses memory.max (bytes or "max").
func readMemMax(dir string) (limit uint64, ok bool, err error) {
	b, err := os.ReadFile(filepath.Join(dir, "memory.max"))
	if errors.Is(err, os.ErrNotExist) {
		return 0, false, nil
	} else if err != nil {
		return 0, false, fmt.Errorf("sysload: %w", err)
	}
	v := strings.TrimSpace(string(b))
	if v == "max" {
		return 0, false, nil
	}
	n, err := strconv.ParseUint(v, 10, 64)
	if err != nil || n == 0 {
		return 0, false, fmt.Errorf("sysload: %s/memory.max: bad value %q", dir, v)
	}
	return n, true, nil
}

func readUint(path string) (uint64, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return 0, fmt.Errorf("sysload: %w", err)
	}
	n, err := strconv.ParseUint(strings.TrimSpace(string(b)), 10, 64)
	if err != nil {
		return 0, fmt.Errorf("sysload: %s: %w", path, err)
	}
	return n, nil
}

// readKey reads "<key> <n>" from a flat-keyed cgroup file (cpu.stat,
// memory.stat).
func readKey(path, key string) (uint64, error) {
	f, err := os.Open(path)
	if err != nil {
		return 0, fmt.Errorf("sysload: %w", err)
	}
	defer func() { _ = f.Close() }()
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		k, v, ok := strings.Cut(sc.Text(), " ")
		if ok && k == key {
			n, err := strconv.ParseUint(strings.TrimSpace(v), 10, 64)
			if err != nil {
				return 0, fmt.Errorf("sysload: %s %s: %w", path, key, err)
			}
			return n, nil
		}
	}
	if err := sc.Err(); err != nil {
		return 0, fmt.Errorf("sysload: %s: %w", path, err)
	}
	return 0, fmt.Errorf("sysload: %s has no %s line", path, key)
}

// Delta computes the load between two samples of the same Collector.
func Delta(a, b Sample) (Reading, error) {
	r := Reading{PSICPUAvg10: b.PSICPUAvg10, PSIMemAvg10: b.PSIMemAvg10,
		MemAvailableKB: b.MemAvailableKB, Lanes: b.lanes, LaneErr: b.laneErr}
	var err error
	if r.HostCPUPct, err = HostCPUPct(a.host, b.host); err != nil {
		return r, err
	}
	if b.cg.quotaCores > 0 && a.cg.cpuDir == b.cg.cpuDir && b.cg.usageUsec >= a.cg.usageUsec {
		r.CgroupCPUPct = CgroupCPUPct(b.cg.usageUsec-a.cg.usageUsec, b.At.Sub(a.At), b.cg.quotaCores)
	}
	r.CPUPct = math.Max(r.HostCPUPct, r.CgroupCPUPct)
	r.HostRAMPct = HostRAMPct(b.MemTotalKB, b.MemAvailableKB)
	if b.cg.memMax > 0 {
		r.CgroupRAMPct = CgroupRAMPct(b.cg.memCurrent, b.cg.inactive, b.cg.memMax)
	}
	r.RAMPct = math.Max(r.HostRAMPct, r.CgroupRAMPct)
	return r, nil
}

// HostCPUPct is 100 * (1 - delta_idle / delta_total) between two /proc/stat
// reads. Idle counts iowait (a CPU waiting on disk runs nothing).
func HostCPUPct(a, b CPUTimes) (float64, error) {
	dt := b.Total - a.Total
	if dt <= 0 {
		return 0, fmt.Errorf("sysload: /proc/stat did not advance between samples (delta total %.3fs)", dt)
	}
	return clamp(100 * (1 - (b.Idle-a.Idle)/dt)), nil
}

// CgroupCPUPct is usage_usec delta / elapsed wall time / quota cores.
func CgroupCPUPct(dUsageUsec uint64, elapsed time.Duration, quotaCores float64) float64 {
	if elapsed <= 0 || quotaCores <= 0 {
		return 0
	}
	return clamp(100 * float64(dUsageUsec) / float64(elapsed.Microseconds()) / quotaCores)
}

// HostRAMPct is 100 * (MemTotal - MemAvailable) / MemTotal. Never MemFree.
func HostRAMPct(totalKB, availableKB uint64) float64 {
	if totalKB == 0 {
		return 0
	}
	if availableKB > totalKB {
		availableKB = totalKB
	}
	return clamp(100 * float64(totalKB-availableKB) / float64(totalKB))
}

// CgroupRAMPct is 100 * (memory.current - inactive_file) / memory.max.
func CgroupRAMPct(current, inactiveFile, limit uint64) float64 {
	if limit == 0 || current <= inactiveFile {
		return 0
	}
	return clamp(100 * float64(current-inactiveFile) / float64(limit))
}

func clamp(p float64) float64 {
	return math.Min(100, math.Max(0, p))
}
