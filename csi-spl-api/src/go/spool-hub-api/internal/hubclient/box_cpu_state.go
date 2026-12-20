package hubclient

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// SPL-8700 (spec 071 8.3.3): box_pick reads a box's free CPU from cpu_pct.
// Two reads 250 ms apart, taken by the 5-minute box-stats cron right after
// its own git fetch, sample the cron's own busiest second (sat: ~96 % busy
// in seconds 1-7 of a minute vs ~89 % at 55-59). So the cron's sampler keeps
// its /proc/stat read in a state file and the next sample takes the delta
// since it: the busy share of the whole 5 minutes.
//
// The aggregate counts only the cores this process may run on (the
// Cpus_allowed_list of /proc/self/status), the cores runtime.NumCPU and so
// the sample's `cpus` count: on a box that caps its slices to 25 of 32 cores
// the 7 others are not room for a lane, and the all-core line would read
// the 25 up to 22 points too idle (deb blocker 174f5e35, the reason the room
// idle carried a load5 term until SPL-8700).

// boxCPUStateMaxAge is the oldest previous read the delta takes: three
// box-stats ticks. An older one (a stopped cron) falls back to the window.
const boxCPUStateMaxAge = 15 * time.Minute

// boxCPUStateFile is the state file: the previous read and when it was taken.
type boxCPUStateFile struct {
	At    int64                  `json:"at_unix_ms"`
	Btime int64                  `json:"btime"`
	All   boxCPUTimes            `json:"all"`
	Cores []string               `json:"cores"`
	Core  map[string]boxCPUTimes `json:"core"`
}

func (s BoxSampler) now() time.Time {
	if s.Now != nil {
		return s.Now()
	}
	return time.Now()
}

func (s BoxSampler) logf(format string, a ...any) {
	if s.Log != nil {
		s.Log(fmt.Sprintf(format, a...))
	}
}

// cpuPrev reads CPUState: the previous read when it is usable against cur
// at now, else false and why not (said in the log line).
func (s BoxSampler) cpuPrev(cur boxCPUStat, now time.Time) (boxCPUStat, string, bool) {
	if s.CPUState == "" {
		return boxCPUStat{}, "over a 250 ms window (no state file)", false
	}
	raw, err := os.ReadFile(s.CPUState) // #nosec G304 -- the box-stats dir's state file
	if err != nil {
		return boxCPUStat{}, "over a 250 ms window (no previous sample: " + boxErrWhy(err) + ")", false
	}
	var f boxCPUStateFile
	if err := json.Unmarshal(raw, &f); err != nil || f.At <= 0 {
		return boxCPUStat{}, "over a 250 ms window (unreadable previous sample)", false
	}
	age := now.Sub(time.UnixMilli(f.At))
	switch {
	case f.Btime != cur.btime:
		return boxCPUStat{}, "over a 250 ms window (previous sample from another boot)", false
	case age > boxCPUStateMaxAge:
		return boxCPUStat{}, fmt.Sprintf("over a 250 ms window (previous sample stale: %s old)", age.Round(time.Second)), false
	case age < boxSampleCPUWindow:
		return boxCPUStat{}, fmt.Sprintf("over a 250 ms window (previous sample only %s old)", age), false
	}
	if f.Core == nil {
		f.Core = map[string]boxCPUTimes{}
	}
	prev := boxCPUStat{btime: f.Btime, all: f.All, cores: f.Cores, core: f.Core}
	return prev, fmt.Sprintf("since the previous sample (%s)", age.Round(time.Second)), true
}

// cpuSave writes cur as the next sample's previous read: a temp file in the
// same dir, then a rename, so a reader never sees half a file. Two samplers
// at once each write a whole read; the later rename wins, and either read is
// a valid start for the next delta. A failure is logged, never fatal.
func (s BoxSampler) cpuSave(cur boxCPUStat, now time.Time) {
	if s.CPUState == "" {
		return
	}
	raw, err := json.Marshal(boxCPUStateFile{At: now.UnixMilli(), Btime: cur.btime, All: cur.all, Cores: cur.cores, Core: cur.core})
	if err == nil {
		err = boxWriteAtomic(s.CPUState, raw)
	}
	if err != nil {
		s.logf("box sample: WARN the CPU state was not saved, the next sample reads a 250 ms window: %s", boxErrWhy(err))
	}
}

func boxWriteAtomic(path string, raw []byte) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".cpu-state-*")
	if err != nil {
		return err
	}
	_, werr := tmp.Write(raw)
	cerr := tmp.Close()
	if werr == nil {
		werr = cerr
	}
	if werr == nil {
		werr = os.Rename(tmp.Name(), path)
	}
	if werr != nil {
		_ = os.Remove(tmp.Name())
	}
	return werr
}

func boxErrWhy(err error) string {
	if os.IsNotExist(err) {
		return "no state file yet"
	}
	return err.Error()
}

// cpuAllowed is the set of core names ("cpu3") this process may run on, from
// the Cpus_allowed_list of Status (default /proc/self/status); nil when it
// cannot be read: then the aggregate line counts.
func (s BoxSampler) cpuAllowed() map[string]bool {
	raw, err := os.ReadFile(orDefault(s.Status, "/proc/self/status")) // #nosec G304 -- /proc/self/status or a test fixture
	if err != nil {
		return nil
	}
	for _, line := range strings.Split(string(raw), "\n") {
		if v, ok := strings.CutPrefix(line, "Cpus_allowed_list:"); ok {
			return boxCPUList(strings.TrimSpace(v))
		}
	}
	return nil
}

// boxCPUList parses a cpu list ("0-5,8,16-30") into core names; nil when
// any part is not a number or a low-high range.
func boxCPUList(v string) map[string]bool {
	out := map[string]bool{}
	for _, part := range strings.Split(v, ",") {
		lo, hi, isRange := strings.Cut(part, "-")
		if !isRange {
			hi = lo
		}
		a, err1 := strconv.Atoi(lo)
		b, err2 := strconv.Atoi(hi)
		if err1 != nil || err2 != nil || a < 0 || b < a || b-a > 4096 {
			return nil
		}
		for i := a; i <= b; i++ {
			out["cpu"+strconv.Itoa(i)] = true
		}
	}
	return out
}

// boxCPUAgg is the pair of times boxCPUPct takes for the aggregate: the sum
// of the allowed cores found in both reads, and how many; the aggregate line
// (n = 0) when allowed is nil, names every core, or names none of both.
func boxCPUAgg(a, b boxCPUStat, allowed map[string]bool) (boxCPUTimes, boxCPUTimes, int) {
	if allowed == nil {
		return a.all, b.all, 0
	}
	var sa, sb boxCPUTimes
	n := 0
	for _, name := range b.cores {
		prev, ok := a.core[name]
		if !ok || !allowed[name] {
			continue
		}
		cur := b.core[name]
		for i := range sa {
			sa[i] += prev[i]
			sb[i] += cur[i]
		}
		n++
	}
	if n == 0 || n == len(b.cores) {
		return a.all, b.all, 0
	}
	return sa, sb, n
}

// boxCPUCoresSaid names the cores the aggregate counted.
func boxCPUCoresSaid(n, all int) string {
	if n == 0 {
		return fmt.Sprintf("all %d cores", all)
	}
	return fmt.Sprintf("%d of %d cores (this process's Cpus_allowed_list)", n, all)
}
