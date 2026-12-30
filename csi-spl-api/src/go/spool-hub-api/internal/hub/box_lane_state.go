package hub

import (
	"context"
	"time"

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
//     (putLane), so a re-put never undoes the pause.
// The lane's close still writes done. On the box wire a paused row reads
// state live and lane_state paused (laneRow).
//
// A Pause or Resume that lands between a put's pause read and its write
// (SPL-7272) cannot leave the row in the other state: putLane writes, then
// reads the pause again, and writes once more until the two agree. Each
// read is a fresh statement and the pause writes its topic_pauses row
// before it moves the lanes (pauseTopic), so either the put's last read
// sees the change, or the change's lane move runs after the put's last
// write and moves that row. One store transaction would not do it: the
// pause may be another workspace's (laneTopicPause), out of the put's
// tenant scope, and under read committed the move's UPDATE does not see a
// row a concurrent put has not committed yet.

// lanePutTries bounds putLane's writes: a pause that flips on every read
// keeps the last one, logged.
const lanePutTries = 3

// putLane stores l with the state its topic's pause asks (lanePutState),
// verified after the write (above), and the workspace it works for.
func (s *Server) putLane(ctx context.Context, tenant string, l store.FleetLane, box string, now time.Time) (store.FleetLane, error) {
	sent := l.State
	l.WorkTenant = s.laneWorkTenant(ctx, tenant, l.Topic)
	l.State, _ = s.lanePutState(ctx, tenant, l)
	for try := 1; ; try++ {
		if s.lanePutRace != nil {
			s.lanePutRace()
		}
		got, err := s.o.Store.PutFleetLane(ctx, tenant, l, box, now)
		if err != nil {
			return got, err
		}
		again := l
		again.State = sent
		st, ok := s.lanePutState(ctx, tenant, again)
		if !ok || st == l.State {
			return got, nil
		}
		if try >= lanePutTries {
			s.o.Log.Warn().Str("tenant", tenant).Str("fleet", l.Fleet).Str("box", box).Str("agent", l.AgentID).
				Str("topic", l.Topic).Str("stored", l.State).Str("pause_asks", st).
				Msg("fleet lane put: the topic pause kept changing")
			return got, nil
		}
		l.State = st
	}
}

// laneWorkTenant is the workspace a lane put in tenant on topic works for
// (rdb 0450, spec 199 2.4), by the token stamp's lookup (topicWorkspace):
// "" unless tenant is the operator workspace, for its own topic, for a topic
// no workspace holds and for a failed lookup (PutFleetLane's keep rule).
func (s *Server) laneWorkTenant(ctx context.Context, tenant, topic string) string {
	op, err := s.operatorTenant(ctx)
	if err != nil || op == "" || op != tenant || !uuidRe.MatchString(topic) {
		return ""
	}
	if ws := s.topicWorkspace(ctx, op, topic); store.ValidWorkTenant(ws) {
		return ws
	}
	return ""
}

// lanePutState is the state a put of l stores: paused for a live put whose
// topic is paused, l's own otherwise. ok is false when it read no pause:
// a read that failed keeps l's.
func (s *Server) lanePutState(ctx context.Context, tenant string, l store.FleetLane) (string, bool) {
	if l.State != store.LaneLive || !uuidRe.MatchString(l.Topic) {
		return l.State, false
	}
	lp, err := s.laneTopicPause(ctx, &laneScope{s: s, tenant: tenant, fleet: l.Fleet}, l.Topic)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("agent", l.AgentID).Msg("fleet lane put: topic pause read")
		return l.State, false
	}
	if lp.p.Paused() {
		return store.LanePaused, true
	}
	return l.State, true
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
