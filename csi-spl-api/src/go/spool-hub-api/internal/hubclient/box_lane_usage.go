package hubclient

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// What each lane of this box uses (spec 199 section 2.3, row B3, SPL-7152):
// one walk over <Proc>/<pid>/{stat,status}, each process counted for the agent
// whose tmux pane is its nearest ancestor. It is the algorithm of
// csi-spl-utl's box-proc-sample.func.sh without its forks. No caller yet: row
// B3 part 2 sends it.

const (
	// boxClkTck is USER_HZ, the unit of the /proc/<pid>/stat times: 100 on
	// every Linux Go runs on.
	boxClkTck = 100
	// boxLaneMaxHops ends a parent chain that loops.
	boxLaneMaxHops = 64
)

// boxWindowTagRe is the "<tag>" of a "<tag>: <id>" window name, as
// spool_id_of_window_var (spool-env.inc.sh) reads it.
var boxWindowTagRe = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._-]*$`)

// BoxLaneSample is what the lanes use, by agent id. Box, At and WorkTenant of
// a lane are empty: the hub sets them. With CPUKnown false there was no usable
// previous sample: every CPUCores is unset, not a measured 0.
type BoxLaneSample struct {
	Lanes    []store.BoxLaneUsage
	CPUKnown bool
}

// boxProc is one process; the times are clock ticks. Start tells a pid used
// again from the process that had it before.
type boxProc struct {
	PPID  int   `json:"ppid"`
	Start int64 `json:"start"`
	Own   int64 `json:"own"`   // utime + stime
	Child int64 `json:"child"` // cutime + cstime: its children that ended
	rssKB int64
	swpKB int64
}

// boxLaneStateFile is the state file: the previous sample.
type boxLaneStateFile struct {
	At    int64           `json:"at_unix_ms"`
	Btime int64           `json:"btime"`
	Procs map[int]boxProc `json:"procs"`
}

// LaneUsage samples the lanes. panes is each tmux pane's pid and its window's
// name; state is the file that holds the previous sample and is replaced by
// this one. Processes with no pane above them and the role seats are left out.
func (s BoxSampler) LaneUsage(panes map[int]string, state string) (BoxLaneSample, error) {
	stat, err := readBoxCPUStat(orDefault(s.Stat, "/proc/stat")) // for btime
	if err != nil {
		return BoxLaneSample{}, err
	}
	now := s.now()
	procs, err := readBoxProcs(orDefault(s.Proc, "/proc"))
	if err != nil {
		return BoxLaneSample{}, err
	}
	prev, secs, why := boxLanePrev(state, stat.btime, now)
	if why != "" {
		s.logf("box lanes: no CPU figure, %s", why)
	}
	raw, err := json.Marshal(boxLaneStateFile{At: now.UnixMilli(), Btime: stat.btime, Procs: procs})
	if err == nil {
		err = boxWriteAtomic(state, raw)
	}
	if err != nil {
		s.logf("box lanes: WARN the sample was not saved for the next one: %v", err)
	}
	return BoxLaneSample{Lanes: boxLaneSum(procs, prev, panes, secs), CPUKnown: why == ""}, nil
}

// boxLanePrev reads the previous sample and the seconds since it; why says
// what makes it unusable.
func boxLanePrev(path string, btime int64, now time.Time) (procs map[int]boxProc, secs float64, why string) {
	raw, err := os.ReadFile(path) // #nosec G304 -- the box-stats dir's state file
	if err != nil {
		return nil, 0, "no previous sample: " + boxErrWhy(err)
	}
	var f boxLaneStateFile
	if err := json.Unmarshal(raw, &f); err != nil || f.At <= 0 || f.Procs == nil {
		return nil, 0, "unreadable previous sample"
	}
	if f.Btime != btime {
		return nil, 0, "previous sample from another boot"
	}
	ms := now.UnixMilli() - f.At
	if ms <= 0 {
		return nil, 0, "the clock did not move on since the previous sample"
	}
	return f.Procs, float64(ms) / 1000, ""
}

// boxLaneSum adds the processes up per agent; prev nil leaves CPUCores unset.
func boxLaneSum(procs, prev map[int]boxProc, panes map[int]string, secs float64) []store.BoxLaneUsage {
	seen := boxEndedTicks(procs, prev)
	lanes, ticks := map[string]*store.BoxLaneUsage{}, map[string]int64{}
	for pid, p := range procs {
		id := boxLaneOf(pid, procs, panes)
		if id == "" || agentid.IsRoleSeat(id) {
			continue
		}
		l := lanes[id]
		if l == nil {
			l = &store.BoxLaneUsage{AgentID: id}
			lanes[id] = l
		}
		l.RSSKB += p.rssKB
		l.SwapKB += p.swpKB
		own, child := p.Own, p.Child // born since the previous sample: all of it is new
		if old, ok := prev[pid]; ok && old.Start == p.Start {
			own, child = own-old.Own, child-old.Child-seen[pid]
		}
		ticks[id] += max(own, 0) + max(child, 0)
	}
	out := make([]store.BoxLaneUsage, 0, len(lanes))
	for id, l := range lanes {
		if prev != nil {
			l.CPUCores = float32(float64(ticks[id]) / (boxClkTck * secs))
		}
		out = append(out, *l)
	}
	slices.SortFunc(out, func(a, b store.BoxLaneUsage) int { return strings.Compare(a.AgentID, b.AgentID) })
	return out
}

// boxEndedTicks is, per process still there, the ticks the previous sample
// already counted of its descendants that ended since: its cutime now holds
// their whole life, so only the rest is new (SPL-5698 W1). An ended process
// whose parent ended too is charged to the nearest ancestor still there.
func boxEndedTicks(procs, prev map[int]boxProc) map[int]int64 {
	alive := func(pid int) bool {
		p, ok := procs[pid]
		return ok && p.Start == prev[pid].Start
	}
	seen := map[int]int64{}
	for pid, p := range prev {
		if alive(pid) {
			continue
		}
		up := p.PPID
		for hop := 0; hop < boxLaneMaxHops && up > 0 && !alive(up); hop++ {
			up = prev[up].PPID
		}
		seen[up] += p.Own + p.Child
	}
	return seen
}

// boxLaneOf is the agent of the nearest pane at or above pid; "" when there is
// no pane, or its window names no agent.
func boxLaneOf(pid int, procs map[int]boxProc, panes map[int]string) string {
	for hop := 0; hop < boxLaneMaxHops && pid > 0; hop++ {
		if name, ok := panes[pid]; ok {
			return boxWindowAgent(name)
		}
		pid = procs[pid].PPID
	}
	return ""
}

// boxWindowAgent is the agent id a window name carries ("c-100@<box> title",
// or the older "<tag>: c-100 title"), or "".
func boxWindowAgent(name string) string {
	if tag, rest, ok := strings.Cut(name, ": "); ok && boxWindowTagRe.MatchString(tag) {
		name = rest
	}
	name, _, _ = strings.Cut(name, " ")
	id, _ := agentid.SplitAtBox(name)
	if !agentid.IsAgent(id) {
		return ""
	}
	return id
}

// readBoxProcs reads every process under root; one that ends during the walk
// is left out.
func readBoxProcs(root string) (map[int]boxProc, error) {
	ents, err := os.ReadDir(root)
	if err != nil {
		return nil, fmt.Errorf("box lanes: %w", err)
	}
	out := map[int]boxProc{}
	for _, e := range ents {
		pid, err := strconv.Atoi(e.Name())
		if err != nil || pid <= 0 {
			continue
		}
		raw, err := os.ReadFile(filepath.Join(root, e.Name(), "stat")) // #nosec G304 -- /proc or a test fixture
		if err != nil {
			continue
		}
		p, ok := parseBoxProcStat(string(raw))
		if !ok {
			continue
		}
		p.swpKB = readBoxProcSwap(filepath.Join(root, e.Name(), "status"))
		out[pid] = p
	}
	return out, nil
}

// parseBoxProcStat reads one /proc/<pid>/stat. The comm may hold spaces and
// brackets, so the fields start after its last ")": f[0] is the state.
func parseBoxProcStat(raw string) (boxProc, bool) {
	f := strings.Fields(raw[strings.LastIndexByte(raw, ')')+1:])
	if len(f) < 22 {
		return boxProc{}, false
	}
	var v [7]int64
	for i, at := range [...]int{1, 11, 12, 13, 14, 19, 21} {
		n, err := strconv.ParseInt(f[at], 10, 64)
		if err != nil {
			return boxProc{}, false
		}
		v[i] = n
	}
	return boxProc{PPID: int(v[0]), Own: v[1] + v[2], Child: v[3] + v[4], Start: v[5],
		rssKB: v[6] * int64(os.Getpagesize()) / 1024}, true
}

// readBoxProcSwap is VmSwap (kB); 0 when the status has none (a kernel thread,
// a zombie) or is gone.
func readBoxProcSwap(path string) int64 {
	raw, err := os.ReadFile(path) // #nosec G304 -- /proc or a test fixture
	if err != nil {
		return 0
	}
	_, v, _ := strings.Cut(string(raw), "\nVmSwap:")
	f := strings.Fields(v)
	if len(f) == 0 {
		return 0
	}
	n, _ := strconv.ParseInt(f[0], 10, 64)
	return max(n, 0)
}
