package hub

import (
	"context"
	"slices"
	"strconv"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The pipeline's last two stages (spec 153 3.32, SPL-6827; owner HUM-10, t1
// e3ea5f2a, msg 97314c6b: "visually it should be a single line which shows
// how the ideas and discussoins are assigned to topics and issues and get
// done and result into features"): a lane that ended within the window
// stays a row of the operator route, after the queued ones, newest end
// first, at its furthest stage:
//
//   - feature: its landed commit is in a release (`release`, the first v-tag
//     that carries it, spec 065 4.2);
//   - done: its landed commit is on master, in no tag yet (`landed_sha`);
//   - ended: no commit closes its issue (dropped, superseded, or not landed).
//
// The ended lane is its lane row with state done (exit-clean's lane-map.sh
// done; kept store.LaneDoneTTL). The landed commit is the newest release
// note citing the lane's own issue key that closes it by the subject rule
// (store.ClosesIssue): workflow 26 ingests every master push, so the row is
// there minutes after the land. Its release is that same note's version, so
// a lane whose newest landing is not tagged yet shows done, never an older
// commit's tag.
//
//	GET /v1/operator/fleet-lanes?ended=<hours, 0..168, default 24>
//
// ended=0 sends no ended row. Only the operator workspace's own lane rows
// end here; another workspace's own lanes (3.17) and the workspace route
// (3.6) stay live only.

const (
	laneStateEnded   = "ended"
	laneStateDone    = "done"
	laneStateFeature = "feature"
	// lanesEndedDefault is the window when the query names none, in hours.
	lanesEndedDefault = 24
	// laneLandedLookback is how long before the window a landing commit may
	// be committed: a lane lands before it ends, and no ended row is older
	// than store.LaneDoneTTL.
	laneLandedLookback = store.LaneDoneTTL
)

// lanesEndedMax is the widest window, in hours: no ended row outlives the TTL.
var lanesEndedMax = int(store.LaneDoneTTL / time.Hour)

// lanesEndedWindow is the query's ended window; ok false = not 0..168.
func lanesEndedWindow(q string) (time.Duration, bool) {
	if q == "" {
		return lanesEndedDefault * time.Hour, true
	}
	h, err := strconv.Atoi(q)
	if err != nil || h < 0 || h > lanesEndedMax {
		return 0, false
	}
	return time.Duration(h) * time.Hour, true
}

// endedFleetLanes is tenant's lanes of fleet that ended within window,
// newest end first, their dispatch-<topic8> topics resolved as a live
// lane's; none for a zero window.
func (s *Server) endedFleetLanes(ctx context.Context, tenant, fleet string, window time.Duration) ([]store.FleetLane, error) {
	if window <= 0 {
		return []store.FleetLane{}, nil
	}
	now := s.o.Now()
	ls, err := s.o.Store.ListFleetLanes(ctx, tenant, fleet, now)
	if err != nil {
		return nil, err
	}
	ended := slices.DeleteFunc(ls, func(l store.FleetLane) bool {
		return l.State != "done" || !laneIDRe.MatchString(l.AgentID) || l.Age > window
	})
	slices.SortStableFunc(ended, func(a, b store.FleetLane) int { return b.UpdatedAt.Compare(a.UpdatedAt) })
	if err := s.laneTopicsFromIssues(ctx, tenant, ended); err != nil {
		return nil, err
	}
	return ended, s.laneDispatchTopics(ctx, tenant, ended)
}

// laneLandings is, per issue key of the ended lanes, the newest release note
// of tenant that closes it (store.ClosesIssue); a store without the read
// lands nothing.
func (s *Server) laneLandings(ctx context.Context, tenant string, ended []store.FleetLane, window time.Duration) (map[string]store.ReleaseNote, error) {
	out := map[string]store.ReleaseNote{}
	ln, ok := s.o.Store.(store.LandedNotes)
	keys := []string{}
	for _, l := range ended {
		if _, own := store.ParseIssueRef(l.IssueKey); own && !slices.Contains(keys, l.IssueKey) {
			keys = append(keys, l.IssueKey)
		}
	}
	if !ok || len(keys) == 0 {
		return out, nil
	}
	notes, err := ln.LandedNotes(ctx, tenant, keys, s.o.Now().Add(-window-laneLandedLookback))
	if err != nil {
		return nil, err
	}
	for _, n := range notes { // newest commit first: the first that closes a key wins
		for _, k := range keys {
			if _, seen := out[k]; !seen && store.ClosesIssue(n, k) {
				out[k] = n
			}
		}
	}
	return out, nil
}

// endedLaneRow is one ended lane's row before its links: its furthest stage,
// its landed commit and the release that carries it.
func endedLaneRow(l store.FleetLane, burn map[[2]string]store.FleetTokenBucket, landed map[string]store.ReleaseNote) fleetLaneViewJSON {
	v := fleetLaneRow(l, burn)
	v.State = laneStateEnded
	if n, ok := landed[l.IssueKey]; ok {
		v.State, v.LandedSHA = laneStateDone, n.SHA
		if n.Version != "" {
			v.State, v.Release = laneStateFeature, n.Version
		}
	}
	return v
}
