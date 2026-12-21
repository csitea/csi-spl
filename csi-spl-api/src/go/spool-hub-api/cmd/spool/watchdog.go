package main

import (
	"errors"
	"flag"
	"fmt"
	"regexp"

	"github.com/csitea/csi-spl/spool-hub-api/internal/wdgather"
)

// cmdWatchdog is the box watchdog's door to its Go reads (SPL-8806, spec
// 206 Go port slice 1), called by do_spl_watchdog's bash loop:
//
//	watchdog probe                 prints wdgather.Protocol
//	watchdog gather --tick <dir> --ctx-root <dir> --spool-root <dir> --now <epoch>
//	                [--proc-root /proc] [--gate-re <ERE>]
//
// It needs no box config and writes only the instance's ctx dirs.
func cmdWatchdog(args []string) int {
	if len(args) == 0 {
		return fail(errors.New("usage: spool watchdog probe | spool watchdog gather --tick <dir> --ctx-root <dir> --spool-root <dir> --now <epoch>"))
	}
	switch args[0] {
	case "probe":
		fmt.Println(wdgather.Protocol)
		return 0
	case "gather":
		return watchdogGather(args[1:])
	}
	return fail(fmt.Errorf("watchdog: unknown sub-verb %q (probe | gather)", args[0]))
}

func watchdogGather(args []string) int {
	fs := flag.NewFlagSet("watchdog gather", flag.ContinueOnError)
	var o wdgather.Opts
	fs.StringVar(&o.Tick, "tick", "", "the tick dir (agents, ps, panes, clients)")
	fs.StringVar(&o.CtxRoot, "ctx-root", "", "the instance's ctx dir")
	fs.StringVar(&o.SpoolRoot, "spool-root", "", "the spool root")
	fs.StringVar(&o.ProcRoot, "proc-root", "/proc", "the proc root")
	fs.Int64Var(&o.Now, "now", 0, "the tick's epoch")
	gate := fs.String("gate-re", "", "spl_wd_gate_re (empty: no gate is read)")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if o.Tick == "" || o.CtxRoot == "" || o.SpoolRoot == "" || o.Now <= 0 {
		return fail(errors.New("watchdog gather: --tick, --ctx-root, --spool-root and --now are required"))
	}
	if *gate != "" {
		re, err := regexp.Compile(*gate)
		if err != nil {
			return fail(fmt.Errorf("watchdog gather: --gate-re: %w", err))
		}
		o.GateRE = re
	}
	if err := wdgather.Run(o); err != nil {
		return fail(fmt.Errorf("watchdog gather: %w", err))
	}
	return 0
}
