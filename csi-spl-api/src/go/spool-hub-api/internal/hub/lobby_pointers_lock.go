package hub

import (
	"context"
	"encoding/json"
	"slices"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// lobbyRow sets the count, kinds and participants of the lobby's row in out
// to those of the lines its page gives the reader of sq: one read, and only
// when the page of the list holds that row.
func (s *Server) lobbyRow(ctx context.Context, tenant string, lv lockView, sq store.TopicQuery, out []viewTopic) error {
	i := slices.IndexFunc(out, func(t viewTopic) bool { return t.TaskID == s.o.LobbyTaskID })
	if !lv.any() || i < 0 {
		return nil
	}
	sq.TaskIDs, sq.SkipBoxes, sq.BeforeAt = []string{out[i].TaskID}, lv.boxes(), time.Time{}
	rows, err := s.o.Store.ViewTopics(ctx, tenant, sq)
	if err != nil {
		return err
	}
	v := topicView(store.TopicRow{})
	if len(rows) > 0 {
		v = topicView(rows[0])
	}
	out[i].Count, out[i].Kinds, out[i].Participants = v.Count, v.Kinds, v.Participants
	return nil
}

// pointersThatOpen is rows without the lines whose topic page does not open
// for lv's reader, or leaves the line out.
func (s *Server) pointersThatOpen(ctx context.Context, tenant string, lv lockView, rows []store.ViewMsg) ([]store.ViewMsg, error) {
	rows = lv.keepMsgs(rows)
	topics := make([]store.TopicRow, len(rows))
	for i, m := range rows {
		topics[i].TaskID = pointerTask(m)
	}
	lr, err := s.readListRules(ctx, tenant, lv, modView{}, topics)
	if err != nil {
		return nil, err
	}
	return slices.DeleteFunc(rows, func(m store.ViewMsg) bool {
		_, _, keep := lr.row(pointerTask(m), "")
		return !keep
	}), nil
}

// pointerTask is the topic m is in now: where it was moved, else its
// envelope's.
func pointerTask(m store.ViewMsg) string {
	if m.Move.Moved() {
		return strings.ToLower(m.Move.TaskID)
	}
	var env struct {
		Msg struct {
			TaskID string `json:"task_id"`
		} `json:"msg"`
	}
	json.Unmarshal(m.Env, &env) //nolint:errcheck // no task: lockView.keepMsgs left the row out
	return strings.ToLower(env.Msg.TaskID)
}
