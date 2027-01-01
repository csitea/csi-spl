package hub

import (
	"context"
	"errors"
	"maps"
	"slices"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

var errNoStatsSkipper = errors.New("channels: the store cannot count under a box lock")

// boxes are the boxes v hides, sorted.
func (v lockView) boxes() []string { return slices.Sorted(maps.Keys(v.locks)) }

// lockedChannelStats is viewChannelStats for a reader lv applies to: a topic
// the rules do not list counts in no channel, and of the lobby the lines its
// page leaves out.
func (s *Server) lockedChannelStats(ctx context.Context, tenant string, lv lockView, q store.ChannelStatsQuery) ([]store.ChannelStat, error) {
	st, ok := s.o.Store.(store.ChannelStatsSkipper)
	if !ok {
		return nil, errNoStatsSkipper
	}
	touched, err := st.BoxTopics(ctx, tenant, lv.boxes(), q.Now)
	if err != nil {
		return nil, err
	}
	lr := listRules{lv: lv, lobby: s.o.LobbyTaskID, boxes: touched}
	for task := range touched {
		if _, _, keep := lr.row(task, ""); !keep {
			q.Skip.Tasks = append(q.Skip.Tasks, task)
		}
	}
	q.Skip.Boxes = lv.boxes()
	return st.ViewChannelStatsSkip(ctx, tenant, q)
}
