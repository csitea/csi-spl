package hubclient

import (
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// What each lane of this box uses (spec 199 section 2.3, row B3, SPL-7152):
// one walk over <Proc>/<pid>/{stat,status}, each process counted for the agent
// whose tmux pane is its nearest ancestor. It is the algorithm of
// csi-spl-utl's box-proc-sample.func.sh without its forks. No caller yet: row
// B3 part 2 sends it.

// boxLaneMaxHops ends a parent chain that loops.
const boxLaneMaxHops = 64

// boxWindowTagRe is the "<tag>" of a "<tag>: <id>" window name, as
// spool_id_of_window_var (spool-env.inc.sh) reads it.
var boxWindowTagRe = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._-]*$`)

// boxProc is one process.
type boxProc struct {
	ppid         int
	rssKB, swpKB int64
}

// LaneUsage is the memory of each lane, by agent id. panes is each tmux pane's
// pid and its window's name. Processes with no pane above them and the role
// seats are left out. CPUCores is not measured yet; Box, At and WorkTenant are
// empty: the hub sets them.
func (s BoxSampler) LaneUsage(panes map[int]string) ([]store.BoxLaneUsage, error) {
	procs, err := readBoxProcs(orDefault(s.Proc, "/proc"))
	if err != nil {
		return nil, err
	}
	lanes := map[string]store.BoxLaneUsage{}
	for pid, p := range procs {
		id := boxLaneOf(pid, procs, panes)
		if id == "" || agentid.IsRoleSeat(id) {
			continue
		}
		l := lanes[id]
		l.AgentID = id
		l.RSSKB += p.rssKB
		l.SwapKB += p.swpKB
		lanes[id] = l
	}
	out := make([]store.BoxLaneUsage, 0, len(lanes))
	for _, l := range lanes {
		out = append(out, l)
	}
	slices.SortFunc(out, func(a, b store.BoxLaneUsage) int { return strings.Compare(a.AgentID, b.AgentID) })
	return out, nil
}

// boxLaneOf is the agent of the nearest pane at or above pid; "" when there is
// no pane, or its window names no agent.
func boxLaneOf(pid int, procs map[int]boxProc, panes map[int]string) string {
	for hop := 0; hop < boxLaneMaxHops && pid > 0; hop++ {
		if name, ok := panes[pid]; ok {
			return boxWindowAgent(name)
		}
		pid = procs[pid].ppid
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
	ppid, err1 := strconv.Atoi(f[1])
	rss, err2 := strconv.ParseInt(f[21], 10, 64)
	if err1 != nil || err2 != nil {
		return boxProc{}, false
	}
	return boxProc{ppid: ppid, rssKB: rss * int64(os.Getpagesize()) / 1024}, true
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
