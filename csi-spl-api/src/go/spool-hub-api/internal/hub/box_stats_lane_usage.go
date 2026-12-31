package hub

import (
	"context"
	"encoding/json"
	"errors"

	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// What each lane of a machine uses (spec 199 section 2.3, row B3, SPL-7152):
// box_stats_put may carry lane_usage: [{agent_id, cpu_cores, rss_kb,
// swap_kb}]. The hub names each lane's workspace, never the box, and stores
// the tick at the at of its box_stats row.
//
// box_lane_usage is read across all workspaces, so only a machine of the
// shared cluster (spec 199 2.1) writes it, and only its own lanes: a session
// of the operator workspace whose pin there is not dedicated (a join is
// always dedicated, joinBoxCheck). The box's own sample never depends on
// lane_usage: what is refused is left out, logged and named in the answer.

// boxStatLanesIn is the box_stats_put lane. LaneUsage stays raw, so that a
// malformed one does not refuse the sample.
type boxStatLanesIn struct {
	boxStatIn
	LaneUsage json.RawMessage `json:"lane_usage"`
}

func (in boxStatLanesIn) sentLanes() bool {
	return len(in.LaneUsage) > 0 && string(in.LaneUsage) != "null"
}

// laneUsageAnswer is what became of a sent lane_usage: the lanes stored, or
// why none was.
type laneUsageAnswer struct {
	Stored  int    `json:"stored"`
	Refused string `json:"refused,omitempty"`
}

// putBoxLaneUsage stamps and stores the lanes of b, which is stored already.
func (s *Server) putBoxLaneUsage(ctx context.Context, tenant string, b store.BoxStat, raw json.RawMessage) laneUsageAnswer {
	refuse := func(err error, why string) laneUsageAnswer {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Str("box", b.Box).Str("writer_box", b.WriterBox).
			Str("why", why).Msg("box lane usage left out")
		return laneUsageAnswer{Refused: why}
	}
	us, ok := s.o.Store.(store.BoxLaneUsageStore)
	if !ok {
		return refuse(nil, "this hub's store keeps no lane usage")
	}
	op, err := s.operatorTenant(ctx)
	if err != nil {
		return refuse(err, "the operator workspace was not read")
	}
	if why, err := s.laneUsageWriter(ctx, op, tenant, b); why != "" {
		return refuse(err, why)
	}
	var in []struct {
		AgentID  string  `json:"agent_id"`
		CPUCores float32 `json:"cpu_cores"`
		RSSKB    int64   `json:"rss_kb"`
		SwapKB   int64   `json:"swap_kb"`
	}
	if err := decodeKnownFields(raw, &in); err != nil {
		return refuse(err, "lane_usage must be a list of {agent_id, cpu_cores, rss_kb, swap_kb}")
	}
	lanes := make([]store.BoxLaneUsage, len(in))
	for i, l := range in {
		lanes[i] = store.BoxLaneUsage{AgentID: l.AgentID, CPUCores: l.CPUCores, RSSKB: l.RSSKB, SwapKB: l.SwapKB}
	}
	s.stampLaneUsage(ctx, op, b.Box, lanes)
	err = us.PutBoxLaneUsage(ctx, b.Box, b.WriterBox, b.At, lanes)
	switch {
	case errors.Is(err, store.ErrBadBoxLaneUsage):
		return refuse(err, err.Error())
	case err != nil:
		return refuse(err, "lane usage not stored")
	}
	return laneUsageAnswer{Stored: len(lanes)}
}

// laneUsageWriter says why b's writer, in a session of tenant, may not write
// b.Box's lanes ("" = it may).
func (s *Server) laneUsageWriter(ctx context.Context, op, tenant string, b store.BoxStat) (string, error) {
	const notShared = "only a machine of the shared cluster sends lane_usage"
	pm, ok := s.o.Store.(store.BoxJoinSwitch)
	switch {
	case !ok || op == "" || tenant != op:
		return notShared, nil
	case b.Box != b.WriterBox:
		return "a machine sends the lane_usage of its own lanes only", nil
	}
	mode, err := pm.PinBoxMode(ctx, op, b.WriterBox)
	switch {
	case err != nil:
		return "the machine's pin was not read", err
	case mode == store.BoxModeDedicated:
		return notShared, nil
	}
	return "", nil
}

// stampLaneUsage sets each lane's WorkTenant: the workspace of its fleet
// lane's topic (as stampWorkTenants), and for an agent with no such topic the
// workspace whose own desk seats it (deskWorkspaces). A role seat serves every
// workspace and gets none. A failed lookup is logged and leaves "": the usage
// is stored all the same.
func (s *Server) stampLaneUsage(ctx context.Context, op, box string, lanes []store.BoxLaneUsage) {
	topic, err := s.boxLaneTopics(ctx, op, box)
	if err != nil {
		s.o.Log.Error().Err(err).Str("box", box).Msg("box lane usage work tenant: lane map")
		return
	}
	var noTopic []int
	for i, l := range lanes {
		switch {
		case agentid.IsRoleSeat(l.AgentID):
		case topic[l.AgentID] == "":
			noTopic = append(noTopic, i)
		default:
			lanes[i].WorkTenant = s.laneTopicWorkspace(ctx, op, topic[l.AgentID])
		}
	}
	if len(noTopic) == 0 {
		return // no read of the roster
	}
	desk, err := s.deskWorkspaces(ctx, op, box)
	if err != nil {
		s.o.Log.Error().Err(err).Str("box", box).Msg("box lane usage work tenant: desk seats")
		return
	}
	for _, i := range noTopic {
		switch ws := desk[lanes[i].AgentID]; len(ws) {
		case 0:
		case 1:
			lanes[i].WorkTenant = ws[0]
		default:
			s.o.Log.Warn().Str("box", box).Str("agent", lanes[i].AgentID).Int("workspaces", len(ws)).
				Msg("box lane usage work tenant left out: several workspaces seat the agent")
		}
	}
}

// deskWorkspaces is, by agent, the workspaces other than op whose live desk on
// box seats it (spec 199 2.3), from one read of box's roster. Only one names
// the agent's work. A seat in op too changes nothing: 2.4 counts a roster row
// of W for W unless a fleet lane has the agent.
func (s *Server) deskWorkspaces(ctx context.Context, op, box string) (map[string][]string, error) {
	bs, ok := s.o.Store.(store.BoxSeats)
	if !ok {
		return nil, nil
	}
	seats, err := bs.SeatsOfBox(ctx, box, s.o.Now().Add(-store.CapPresenceTTL))
	out := map[string][]string{}
	for _, x := range seats {
		if x.Tenant != op && store.ValidWorkTenant(x.Tenant) {
			out[x.AgentID] = append(out[x.AgentID], x.Tenant)
		}
	}
	return out, err
}

// sweepBoxLaneUsage is the lane samples' retention, that of their box_stats rows.
func (s *Server) sweepBoxLaneUsage(ctx context.Context) {
	us, ok := s.o.Store.(store.BoxLaneUsageStore)
	if !ok {
		return
	}
	n, err := us.PruneBoxLaneUsage(ctx, s.o.Now().Add(-store.BoxLaneUsageRetention))
	if err != nil {
		s.o.Log.Error().Err(err).Msg("box_lane_usage retention sweep")
		return
	}
	if n > 0 {
		s.o.Log.Info().Int("pruned", n).Msg("box_lane_usage retention sweep")
	}
}
