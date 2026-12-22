// SPDX-License-Identifier: AGPL-3.0-only

// Command hwload prints this box's composite hardware load as one JSON line
// per reading, for shell, Python and LangGraph callers (spec 122 section 15):
//
//	{"hw_load_pct":76.4,"cpu_pct":76.4,"ram_pct":68.1,"psi_cpu_avg10":1.2,"psi_mem_avg10":0,"action":"HOLD"}
//
// Each reading is a delta of two samples -window apart (at least 1s); with
// -n > 1 it takes n readings -every apart and smooths them with the
// governor's EMA (alpha 0.3), so the action carries the hysteresis. It only
// reads /proc and /sys/fs/cgroup. Exit 0 with a line, 1 when a source cannot
// be read, 2 on a bad flag. -psi-mem-max and -psi-cpu-max set the governor's
// PSI override marks (default 5 and 15, spec 122 section 15.2); spawn
// admission passes the cnf's (env.box.hwload, section 15.6).
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"os"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/sysload"
)

// newCollector opens the sources; tests replace it to drive the clock.
var newCollector = sysload.NewCollector

func main() {
	os.Exit(run(context.Background(), os.Args[1:], os.Stdout, os.Stderr))
}

func run(ctx context.Context, args []string, stdout, stderr io.Writer) int {
	fl := flag.NewFlagSet("hwload", flag.ContinueOnError)
	fl.SetOutput(stderr)
	proc := fl.String("proc", "/proc", "the proc mount")
	cgRoot := fl.String("cgroup-root", "/sys/fs/cgroup", "the cgroup v2 mount")
	cg := fl.String("cgroup", "", "cgroup path under -cgroup-root (default: this process's, from /proc/self/cgroup)")
	n := fl.Int("n", 1, "readings to take, one JSON line each")
	every := fl.Duration("every", sysload.DefaultConfig().Interval, "time between readings when -n > 1")
	window := fl.Duration("window", sysload.MinWindow, "time between the two samples of one reading (at least 1s)")
	cfg := sysload.DefaultConfig()
	fl.Float64Var(&cfg.PSIMemMax, "psi-mem-max", cfg.PSIMemMax, "memory PSI some avg10 over this: THROTTLE at once")
	fl.Float64Var(&cfg.PSICPUMax, "psi-cpu-max", cfg.PSICPUMax, "cpu PSI some avg10 over this: THROTTLE at once")
	if err := fl.Parse(args); err != nil {
		return 2
	}
	if *n < 1 || fl.NArg() > 0 || cfg.PSIMemMax < 0 || cfg.PSICPUMax < 0 {
		_, _ = fmt.Fprintln(stderr, "hwload: -n must be >= 1, -psi-mem-max and -psi-cpu-max >= 0, and no arguments are taken")
		return 2
	}
	c, err := newCollector(sysload.Paths{Proc: *proc, CgroupRoot: *cgRoot, Cgroup: *cg})
	if err != nil {
		_, _ = fmt.Fprintln(stderr, "hwload:", err)
		return 1
	}
	if *window < sysload.MinWindow {
		*window = sysload.MinWindow
	}
	cfg.Interval = *every
	p := plan{n: *n, window: *window, pause: *every - *window}
	if err := readings(ctx, c, sysload.NewGovernor(cfg), p, stdout); err != nil {
		_, _ = fmt.Fprintln(stderr, "hwload:", err)
		return 1
	}
	return 0
}

// plan is how many readings to take and how far apart.
type plan struct {
	n             int
	window, pause time.Duration
}

// readings takes p.n readings, p.pause apart, and prints each status.
func readings(ctx context.Context, c *sysload.Collector, g *sysload.Governor, p plan, w io.Writer) error {
	enc := json.NewEncoder(w)
	for i := 0; i < p.n; i++ {
		if i > 0 && p.pause > 0 {
			if err := c.Sleep(ctx, p.pause); err != nil {
				return err
			}
		}
		r, err := c.Measure(ctx, p.window)
		if err != nil {
			return err
		}
		if err := enc.Encode(g.Observe(r).Rounded()); err != nil {
			return err
		}
	}
	return nil
}
