package store

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"
	"unicode/utf8"
)

// What the lanes of each box use (spec 199 row B1a, SPL-7152, rdb 0450
// box_lane_usage): one row per lane and box tick, stamped with its workspace
// by the hub (2.3). The operator scope alone reads and writes them. No caller
// yet: row B3 writes and prunes, rows B1b and B4 read.

// BoxLaneUsageRetention is how long a sample lives: as its box_stats row (4.3).
const BoxLaneUsageRetention = BoxStatsRetention

// ErrBadBoxLaneUsage refuses a tick the table may not hold; nothing was written.
var ErrBadBoxLaneUsage = errors.New("bad box lane usage")

// BoxLaneUsage is what one lane used in one tick of its box. CPUCores is a
// real in the table: a float32 reads back as it was written.
type BoxLaneUsage struct {
	Box        string
	At         time.Time
	AgentID    string
	WorkTenant string // "" = the operator's own work (NULL in the row)
	CPUCores   float32
	RSSKB      int64
	SwapKB     int64
}

// BoxLaneUsageStore is implemented by Memory and Postgres.
type BoxLaneUsageStore interface {
	// PutBoxLaneUsage writes box's tick at at, the at of its box_stats row,
	// whole: it sets Box and At of each lane, and the same box and at again
	// replaces the tick, so one sent twice counts once. No lanes leaves no
	// row, and neither does a Refresh of the page (box_refresh.go): a
	// box_stats row newer than the box's samples does not say nothing ran.
	PutBoxLaneUsage(ctx context.Context, box, writerBox string, at time.Time, lanes []BoxLaneUsage) error
	// LatestBoxLaneUsage is the lanes of each box's newest tick from since to
	// now (a tick ahead of now is left out), by box, then agent id. A
	// work_tenant may name a workspace deleted since: it has no foreign key.
	LatestBoxLaneUsage(ctx context.Context, since, now time.Time) ([]BoxLaneUsage, error)
	// PruneBoxLaneUsage deletes the samples older than before and returns how
	// many (the retention sweep: now - BoxLaneUsageRetention).
	PruneBoxLaneUsage(ctx context.Context, before time.Time) (int, error)
}

var (
	_ BoxLaneUsageStore = (*Memory)(nil)
	_ BoxLaneUsageStore = (*Postgres)(nil)
)

// boxLaneTick is the rows of one tick, at cut to the table's microseconds. It
// is the Go side of rdb 0450's CHECKs, so both drivers give the same error,
// plus one row per lane.
func boxLaneTick(box, writerBox string, at time.Time, lanes []BoxLaneUsage) ([]BoxLaneUsage, error) {
	if !FleetNameRe.MatchString(box) || !FleetNameRe.MatchString(writerBox) {
		return nil, fmt.Errorf("%w: box and writer_box must be a desk id", ErrBadBoxLaneUsage)
	}
	seen := map[string]bool{}
	out := make([]BoxLaneUsage, 0, len(lanes))
	for _, l := range lanes {
		n := utf8.RuneCountInString(l.AgentID)
		switch {
		case n < 1 || n > 100 || !utf8.ValidString(l.AgentID) || strings.ContainsRune(l.AgentID, 0) || seen[l.AgentID]:
			return nil, fmt.Errorf("%w: agent_id must be 1..100 characters, once per tick", ErrBadBoxLaneUsage)
		case l.WorkTenant != "" && !FleetNameRe.MatchString(l.WorkTenant):
			return nil, fmt.Errorf("%w: work_tenant must be a workspace id", ErrBadBoxLaneUsage)
		case !(l.CPUCores >= 0 && l.CPUCores <= 100000) || l.RSSKB < 0 || l.SwapKB < 0: // NaN too
			return nil, fmt.Errorf("%w: cpu_cores must be 0..100000, rss_kb and swap_kb >= 0", ErrBadBoxLaneUsage)
		}
		seen[l.AgentID] = true
		l.Box, l.At = box, at.UTC().Truncate(time.Microsecond)
		out = append(out, l)
	}
	return out, nil
}
