package hub

import (
	"context"
	"errors"
	"maps"
	"slices"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

var errNoStatsSkipper = errors.New("channels: the store cannot leave lines out of its counts")

// boxes are the boxes v hides, sorted.
func (v lockView) boxes() []string { return slices.Sorted(maps.Keys(v.locks)) }

// listedChannelStats is viewChannelStats for a reader whose lists lv or mod
// leaves something out of: a topic the rules do not list in a channel counts
// not in it, and of the lobby the lines its page leaves out.
func (s *Server) listedChannelStats(ctx context.Context, tenant string, lv lockView, mod modView, q store.ChannelStatsQuery) ([]store.ChannelStat, error) {
	st, ok := s.o.Store.(store.ChannelStatsSkipper)
	if !ok {
		return nil, errNoStatsSkipper
	}
	lr := listRules{lv: lv, lobby: s.o.LobbyTaskID}
	if lv.any() {
		var err error
		if lr.boxes, err = st.BoxTopics(ctx, tenant, lv.boxes(), q.Now); err != nil {
			return nil, err
		}
		for task := range lr.boxes {
			if _, _, keep := lr.row(task, ""); !keep {
				q.Skip.Tasks = append(q.Skip.Tasks, task)
			}
		}
		q.Skip.Boxes = lv.boxes()
	}
	lr.mod = mod // asked below, of each topic's own title
	if err := s.skipModerated(ctx, tenant, st, lr, &q); err != nil {
		return nil, err
	}
	return st.ViewChannelStatsSkip(ctx, tenant, q)
}

// skipModerated adds to q.Skip what lr.mod leaves out: of the lobby each
// line, of the rest the topics lr does not list, per channel, as a channel's
// list titles a topic by its first line there.
func (s *Server) skipModerated(ctx context.Context, tenant string, st store.ChannelStatsSkipper, lr listRules, q *store.ChannelStatsQuery) error {
	var tasks []string
	for id, h := range lr.mod.hidden {
		switch {
		case !lr.mod.drops(id):
		case h.TaskID == lr.lobby:
			q.Skip.Msgs = append(q.Skip.Msgs, id)
		case !slices.Contains(tasks, h.TaskID):
			tasks = append(tasks, h.TaskID)
		}
	}
	if len(tasks) == 0 {
		return nil
	}
	rows, err := st.FirstLines(ctx, tenant, tasks, q.Now)
	if err != nil {
		return err
	}
	for _, r := range rows {
		task := strings.ToLower(r.TaskID)
		if _, touched := lr.boxes[task]; lr.lv.any() && !touched {
			lr.boxes[task] = store.TopicBoxes{} // on no box of lv
		}
		if _, _, keep := lr.row(r.TaskID, topicView(r).Subject); !keep {
			q.Skip.Topics = append(q.Skip.Topics, [2]string{task, r.Channel})
		}
	}
	return nil
}
