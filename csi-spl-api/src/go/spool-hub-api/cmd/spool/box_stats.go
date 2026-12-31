package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// cmdBoxStats is the box's door to the hardware history (rdb 0117), over the
// authenticated hello like `spool lane`:
//
//	box-stats put --json <file|->              append one sample (the lane-map tick)
//	box-stats list [--box <b>] [--since 20h]   {since, rows, hours} as JSON
//
// and, on the box alone, with no hub (spec 071 8.4.1, SPL-6318 row T12a):
//
//	box-stats sample [--box <b>] [--top-dirs <f>] [--agents-live <n>]
//	    [--panes <f> --lane-state <f>]         one sample as put takes it
//	box-stats du-cache [--out <f>] [--cursor <f>] [--lock <f>] [--max-age 15m]
//	    [--force] [--lock-nonblock] [--timeout 30s] [--bucket-timeout 5s] [--mount <m>]...
//	                                           the time-capped du walk into top-dirs.json
func cmdBoxStats(cfg *config.Config, args []string) int {
	if len(args) == 0 {
		return fail(errors.New("usage: spool box-stats put --json <file|-> | list [--box <b>] [--since 20h] | sample | du-cache"))
	}
	switch args[0] {
	case "sample":
		return boxStatsSample(cfg, args[1:])
	case "du-cache":
		return boxStatsDuCache(args[1:])
	}
	if cfg.HubURL == "" {
		return fail(errors.New("box stats need hub mode ($SPOOL_HUB_URL is not set)"))
	}
	switch args[0] {
	case "put":
		return boxStatsPut(cfg, args[1:])
	case "list":
		return boxStatsList(cfg, args[1:])
	}
	return fail(fmt.Errorf("box-stats: unknown sub-verb %q (put | list | sample | du-cache)", args[0]))
}

func boxStatsPut(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("box-stats put", flag.ContinueOnError)
	src := fs.String("json", "", "the sample object: a file, or - for stdin")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if *src == "" {
		return fail(errors.New("box-stats put: --json <file|-> is required"))
	}
	var raw []byte
	var err error
	if *src == "-" {
		raw, err = io.ReadAll(io.LimitReader(os.Stdin, 64<<10))
	} else {
		raw, err = os.ReadFile(*src)
	}
	if err != nil {
		return fail(err)
	}
	var b boxStatsSampleJSON
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&b); err != nil {
		return fail(fmt.Errorf("box-stats put: not one sample object: %w", err))
	}
	if why := store.CheckBoxStat(b.BoxStat); why != "" {
		return fail(fmt.Errorf("box-stats put: %s", why))
	}
	if b.Snapshot != nil {
		if why := store.CheckBoxSnapshot(*b.Snapshot); why != "" {
			return fail(fmt.Errorf("box-stats put: snapshot: %s", why))
		}
	}
	ctx, stop := interruptible()
	defer stop()
	out, err := hubclient.New(cfg).Lane(ctx, "box_stats_put", "", json.RawMessage(raw))
	if err != nil {
		return fail(err)
	}
	fmt.Println(string(out))
	return 0
}

func boxStatsList(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("box-stats list", flag.ContinueOnError)
	box := fs.String("box", "", "one box (omit for every box)")
	since := fs.String("since", "24h", "the window: a duration back (20h), days (7d) or an RFC 3339 time")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if *box != "" && !store.FleetNameRe.MatchString(*box) {
		return fail(errors.New("box-stats list: --box must be a box id ([a-z0-9-], up to 32)"))
	}
	q, err := json.Marshal(map[string]string{"box": *box, "since": *since})
	if err != nil {
		return fail(err)
	}
	ctx, stop := interruptible()
	defer stop()
	out, err := hubclient.New(cfg).Lane(ctx, "box_stats_list", "", q)
	if err != nil {
		return fail(err)
	}
	fmt.Println(string(out))
	return 0
}

// boxStatsSampleJSON is the sample `sample` prints and `put` sends: the
// box_stats row, from a row T11 collector its snapshot (spec 8.6.1), and what
// each lane used (spec 199 row B3): nil = not measured, [] = no lane runs.
type boxStatsSampleJSON struct {
	store.BoxStat
	Snapshot  *store.BoxSnapshot       `json:"snapshot,omitempty"`
	LaneUsage *[]hubclient.BoxLaneTick `json:"lane_usage,omitempty"`
}

// boxStatsDir is $SPL_VAR_APP_DIR/box-stats/<name>, "" when it is unset.
func boxStatsDir(name string) string {
	d := os.Getenv("SPL_VAR_APP_DIR")
	if d == "" {
		return ""
	}
	return filepath.Join(d, "box-stats", name)
}

// boxStatsSample collects one sample on this box (BoxSampler.Collect) with
// the du cache attached, and prints it as `put` takes it. With --cpu-state
// (the box-stats cron passes $SPL_BOX_CPU_STATE) cpu_pct is the delta since
// the previous sample (SPL-8700); the line saying where cpu_pct came from
// goes to stderr. With --panes and --lane-state the sample carries lane_usage
// (BoxSampler.LaneTicks). The action passes these paths as variables, not as
// flags: a binary from before one would refuse the flag and lose the sample.
func boxStatsSample(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("box-stats sample", flag.ContinueOnError)
	box := fs.String("box", cfg.BoxID, "the sample's box (the hub rewrites it from the session)")
	top := fs.String("top-dirs", boxStatsDir("top-dirs.json"), "the du cache (missing or broken: no top dirs)")
	agents := fs.Int("agents-live", 0, "the live agents the caller counted")
	state := fs.String("cpu-state", os.Getenv("SPL_BOX_CPU_STATE"),
		"the previous sample's /proc/stat read: cpu_pct is the delta since it (\"\" = a 250 ms window)")
	panes := fs.String("panes", os.Getenv("SPL_BOX_LANE_PANES"), "a file of \"<pane pid> <window name>\" lines (\"\" = no lane_usage)")
	lanes := fs.String("lane-state", os.Getenv("SPL_BOX_LANE_STATE"), "the previous sample of the lanes' processes (\"\" = no lane_usage)")
	proc := fs.String("lane-proc", os.Getenv("SPL_BOX_LANE_PROC"), "replaces /proc for the lanes (tests)")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	ctx, stop := interruptible()
	defer stop()
	log := func(line string) { fmt.Fprintln(os.Stderr, line) }
	s, err := hubclient.BoxSampler{Box: *box, CPUState: *state, Log: log}.Collect(ctx)
	if err != nil {
		return fail(err)
	}
	s.Stat.AgentsLive = max(*agents, 0)
	if t, err := hubclient.ReadBoxTopDirs(*top); err == nil && s.Snapshot != nil {
		t.Attach(s.Snapshot)
	}
	out := boxStatsSampleJSON{BoxStat: s.Stat, Snapshot: s.Snapshot}
	if *panes != "" && *lanes != "" {
		l := hubclient.BoxSampler{Log: log}
		if *proc != "" {
			l.Proc, l.Stat = *proc, filepath.Join(*proc, "stat")
		}
		out.LaneUsage = l.LaneTicks(*panes, *lanes)
	}
	raw, err := json.Marshal(out)
	if err != nil {
		return fail(err)
	}
	fmt.Println(string(raw))
	return 0
}

// boxMounts is a repeatable --mount.
type boxMounts []string

func (m *boxMounts) String() string     { return strings.Join(*m, ",") }
func (m *boxMounts) Set(v string) error { *m = append(*m, v); return nil }

// boxStatsDuCache runs one du-cache (hubclient.BoxDuCache) and prints what
// it did: walked, fresh, locked or reused.
func boxStatsDuCache(args []string) int {
	fs := flag.NewFlagSet("box-stats du-cache", flag.ContinueOnError)
	c := hubclient.BoxDuCache{}
	fs.StringVar(&c.Out, "out", boxStatsDir("top-dirs.json"), "top-dirs.json")
	fs.StringVar(&c.Cursor, "cursor", boxStatsDir("du-cursor.json"), "du-cursor.json (\"\" = none)")
	fs.StringVar(&c.Lock, "lock", boxStatsDir("du.lock"), "du.lock (\"\" = none)")
	fs.DurationVar(&c.MaxAge, "max-age", 0, "a top-dirs.json younger than this is fresh (0 = never)")
	fs.BoolVar(&c.Force, "force", false, "walk whatever the age (a Refresh click)")
	fs.BoolVar(&c.NonBlock, "lock-nonblock", false, "a held du.lock: return at once")
	fs.DurationVar(&c.Walker.Timeout, "timeout", hubclient.BoxDuTimeout, "the whole run's cap, the lock wait included")
	fs.DurationVar(&c.Walker.BucketTimeout, "bucket-timeout", hubclient.BoxDuBucketTimeout, "one bucket's cap")
	var mounts boxMounts
	fs.Var(&mounts, "mount", "a root to walk (repeatable; default: the sample's mounts of 256 MiB or more)")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if c.Out == "" {
		return fail(errors.New("box-stats du-cache: --out is required ($SPL_VAR_APP_DIR is not set)"))
	}
	c.Walker.Mounts = []string(mounts)
	c.Mounts = hubclient.BoxDuLiveMounts
	ctx, stop := interruptible()
	defer stop()
	got, err := c.Run(ctx)
	if err != nil {
		return fail(err)
	}
	fmt.Println(string(got))
	return 0
}
