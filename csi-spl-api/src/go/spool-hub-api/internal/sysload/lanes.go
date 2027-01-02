// SPDX-License-Identifier: AGPL-3.0-only

package sysload

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"syscall"
)

// laneScopes is where lane-mem-scope.sh (csi-spl-orc) starts the lanes: one
// scope spl-lane-<ID>-<pid> each, in the agent user's spl-lanes.slice.
const laneScopes = "user.slice/user-*.slice/user@*.service/spl.slice/spl-lanes.slice/spl-lane-*.scope"

// laneNearHigh is the share of memory.high from which a lane counts as at its
// limit: the kernel reclaims it back to just under the limit again and again.
const laneNearHigh = 0.95

var (
	laneID   = regexp.MustCompile(`^spl-lane-(.+)-[0-9]+\.scope$`)
	psiAvg10 = regexp.MustCompile(`^some avg10=([0-9]+\.[0-9]+) `)
)

// LaneMem is one lane scope's own memory state.
type LaneMem struct {
	ID          string
	AtLimit     bool    // memory.current stands at the scope's own memory.high
	PSIMemAvg10 float64 // "some avg10" of the scope's own memory.pressure
}

// lanes reads every lane scope. A scope that ended during the read is left
// out; any other unreadable or malformed file is an error, so that the caller
// does not excuse a stall on half a picture.
func (c *Collector) lanes() ([]LaneMem, error) {
	dirs, err := filepath.Glob(filepath.Join(c.cgRoot, laneScopes))
	if err != nil {
		return nil, fmt.Errorf("sysload: lane scopes: %w", err)
	}
	var out []LaneMem
	for _, dir := range dirs {
		m := laneID.FindStringSubmatch(filepath.Base(dir))
		if m == nil {
			continue
		}
		l, err := readLane(dir)
		if errors.Is(err, os.ErrNotExist) || errors.Is(err, syscall.ENODEV) {
			continue
		} else if err != nil {
			return nil, fmt.Errorf("lane scope: %w", err)
		}
		l.ID = m[1]
		out = append(out, l)
	}
	return out, nil
}

func readLane(dir string) (LaneMem, error) {
	var l LaneMem
	current, err := readUint(filepath.Join(dir, "memory.current"))
	if err != nil {
		return l, err
	}
	b, err := os.ReadFile(filepath.Join(dir, "memory.high"))
	if err != nil {
		return l, err
	}
	if v := strings.TrimSpace(string(b)); v != "max" {
		high, err := strconv.ParseUint(v, 10, 64)
		if err != nil {
			return l, fmt.Errorf("sysload: %s/memory.high: bad value %q", dir, v)
		}
		l.AtLimit = float64(current) >= laneNearHigh*float64(high)
	}
	if b, err = os.ReadFile(filepath.Join(dir, "memory.pressure")); err != nil {
		return l, err
	}
	m := psiAvg10.FindSubmatch(b)
	if m == nil {
		return l, fmt.Errorf("sysload: %s/memory.pressure has no \"some avg10\"", dir)
	}
	l.PSIMemAvg10, err = strconv.ParseFloat(string(m[1]), 64)
	return l, err
}

// ownLimitLanes names the lanes whose own memory.high explains the box's
// memory pressure, or nil when it stays a stall of the box. All must hold:
//
//   - the pressure is over the mark and the box has MemSpareKB available;
//   - every lane that stalls over the mark stands at its own limit;
//   - what those lanes' own stalls leave of the box's pressure is under the
//     mark (the kernel weighs a stall by busy CPUs, so the box never reads
//     more of a lane's stall than the lane itself does).
func (cfg Config) ownLimitLanes(r Reading) []string {
	if r.PSIMemAvg10 <= cfg.PSIMemMax || r.MemAvailableKB < cfg.MemSpareKB {
		return nil
	}
	var ids []string
	explained := 0.0
	for _, l := range r.Lanes {
		if l.PSIMemAvg10 <= cfg.PSIMemMax {
			continue
		}
		if !l.AtLimit {
			return nil
		}
		ids = append(ids, l.ID)
		explained += l.PSIMemAvg10
	}
	if r.PSIMemAvg10-explained > cfg.PSIMemMax {
		return nil
	}
	return ids
}
