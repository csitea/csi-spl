package hub

import (
	"context"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The paused lane state (spec 179 3.4, rdb 0354, SPL-7196; owner HUM-10,
// t1 8ed88c16: "the status should be paused / on-hold", "queued and paused
// are different statuses"). The hub writes it, never a box: a box puts live
// or done (store.CheckFleetLane), and
//   - the topic's Pause moves its live rows to paused, its Resume (and the
//     resume an archive does first) moves them back to live
//     (pauseTopicLanes), in the topic's workspace and the operator one,
//     where the fleet's lanes are;
//   - a box's live put on a lane whose topic is paused stores paused
//     (lanePutState), so a re-put never undoes the pause and a put that
//     raced the click heals on the next one.
// The lane's close still writes done. On the box wire a paused row reads
// state live and lane_state paused (laneRow).

// lanePutState is the state a put of l stores: paused for a live put whose
// topic is paused, l's own otherwise. A pause read that fails keeps l's.
func (s *Server) lanePutState(ctx context.Context, tenant string, l store.FleetLane) string {
	if l.State != store.LaneLive || !uuidRe.MatchString(l.Topic) {
		return l.State
	}
	lp, err := s.laneTopicPause(ctx, &laneScope{s: s, tenant: tenant, fleet: l.Fleet}, l.Topic)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("agent", l.AgentID).Msg("fleet lane put: topic pause read")
		return l.State
	}
	if lp.p.Paused() {
		return store.LanePaused
	}
	return l.State
}

// laneListKeeps: a list asking state keeps a row in got. live means open
// (a box before rdb 0354 asks live for "not done"), "" every row.
func laneListKeeps(state, got string) bool {
	switch state {
	case "":
		return true
	case store.LaneLive:
		return store.LaneOpen(got)
	}
	return got == state
}

// pauseTopicLanes moves task's lanes to paused (paused) or back to live, in
// tenant and in the operator workspace.
func (s *Server) pauseTopicLanes(ctx context.Context, ps store.TopicPauseStore, tenant, task string, paused bool) {
	tenants := []string{tenant}
	if op, err := s.operatorTenant(ctx); err == nil && op != "" && op != tenant {
		tenants = append(tenants, op)
	}
	for _, t := range tenants {
		n, err := ps.PauseTopicLanes(ctx, t, task, paused)
		if err != nil {
			s.o.Log.Warn().Err(err).Str("tenant", t).Str("task", task).Bool("paused", paused).Msg("topic pause: lanes")
			continue
		}
		if n > 0 {
			s.o.Log.Info().Str("tenant", t).Str("task", task).Bool("paused", paused).Int("lanes", n).Msg("topic pause: lanes")
		}
	}
}
