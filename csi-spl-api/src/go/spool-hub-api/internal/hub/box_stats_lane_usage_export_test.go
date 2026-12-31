package hub

import "context"

// SweepBoxStats is a test hook: the retention sweep of box_stats and
// box_lane_usage.
func (s *Server) SweepBoxStats(ctx context.Context) { s.sweepBoxStats(ctx) }
