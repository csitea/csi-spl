package store

import (
	"context"
	"slices"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

// LineSkip names the lines a count leaves out: those of Tasks, those from or
// to one of Boxes, those of a topic in one channel (Topics: task, channel)
// and single ones (Msgs). The caller decides which (hub listRules); the zero
// value leaves out none and changes no statement.
type LineSkip struct {
	Tasks, Boxes, Msgs []string
	Topics             [][2]string
}

func (k LineSkip) any() bool { return len(k.Tasks)+len(k.Boxes)+len(k.Msgs)+len(k.Topics) > 0 }

// pgScopeTenantCustomPlan is pgScopeTenant plus a custom plan on every run of
// the batch's statements, for the counts that leave lines out. Their lists
// make a custom plan look dearer than the generic one, which Postgres then
// takes from the 6th run on a connection; that plan expects one line of
// messages and reads the archived lines once per line (pg 16, 100k lines,
// 2 500 archived: over 30 s, not 0.5). Local to the batch's transaction.
const pgScopeTenantCustomPlan = `SELECT set_config('app.tenant_id', $1, true), set_config('plan_cache_mode', 'force_custom_plan', true)`

func (k LineSkip) skips(m *Message) bool {
	return slices.Contains(k.Boxes, m.FromBox) || slices.Contains(k.Boxes, m.ToBox) || slices.Contains(k.Tasks, strings.ToLower(m.TaskID)) ||
		slices.Contains(k.Msgs, m.MsgID) || slices.Contains(k.Topics, [2]string{strings.ToLower(m.TaskID), m.Channel})
}

// sql is the filter on alias a, its arguments bound to c. The tasks are a
// subquery, hashed once: a generic plan compares an array line by line.
func (k LineSkip) sql(a string, c *sqlc) string {
	w := ""
	if len(k.Boxes) > 0 {
		bs := c.arg(k.Boxes) + "::text[]"
		w += " AND " + a + ".from_box <> ALL(" + bs + ") AND " + a + ".to_box <> ALL(" + bs + ")"
	}
	if len(k.Tasks) > 0 {
		w += " AND " + a + ".task_id NOT IN (SELECT unnest(" + c.arg(k.Tasks) + "::uuid[]))"
	}
	if len(k.Msgs) > 0 {
		w += " AND " + a + ".msg_id NOT IN (SELECT unnest(" + c.arg(k.Msgs) + "::uuid[]))"
	}
	if len(k.Topics) > 0 {
		tasks, chans := make([]string, len(k.Topics)), make([]string, len(k.Topics))
		for i, t := range k.Topics {
			tasks[i], chans[i] = t[0], t[1]
		}
		w += " AND (" + a + ".task_id, " + a + ".channel) NOT IN (SELECT u.task, u.ch FROM unnest(" + c.arg(tasks) + "::uuid[], " + c.arg(chans) + "::text[]) AS u(task, ch))"
	}
	return w
}

// ChannelStatsQuery is ViewChannelStatsIssues' arguments and the lines its
// counts leave out.
type ChannelStatsQuery struct {
	Now           time.Time
	Reads         map[string]ReadMark
	Reader, Lobby string
	Skip          LineSkip
}

// ChannelStatsSkipper is the channel list for a reader whose topic lists
// leave something out: BoxTopics is every topic with a live line from or to
// one of boxes (All holds those of boxes it touches), FirstLines the first
// line of each of tasks in each of its channels as that channel's topic list
// reads it (TaskID, Channel and FirstMsg set), from which the hub decides
// Skip for ViewChannelStatsSkip. Each is one round trip.
type ChannelStatsSkipper interface {
	FirstLines(ctx context.Context, tenant string, tasks []string, now time.Time) ([]TopicRow, error)
	BoxTopics(ctx context.Context, tenant string, boxes []string, now time.Time) (map[string]TopicBoxes, error)
	ViewChannelStatsSkip(ctx context.Context, tenant string, q ChannelStatsQuery) ([]ChannelStat, error)
}

var (
	_ ChannelStatsSkipper = (*Memory)(nil)
	_ ChannelStatsSkipper = (*Postgres)(nil)
)

// BoxTopics implements ChannelStatsSkipper on the Memory store.
func (s *Memory) BoxTopics(_ context.Context, tenant string, boxes []string, now time.Time) (map[string]TopicBoxes, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := map[string]TopicBoxes{}
	for _, m := range s.liveLocked(tenant, now) {
		for _, b := range []string{m.FromBox, m.ToBox} {
			if slices.Contains(boxes, b) {
				task := strings.ToLower(m.TaskID)
				out[task] = TopicBoxes{All: addBox(out[task].All, b)}
			}
		}
	}
	return out, nil
}

// BoxTopics implements ChannelStatsSkipper on the Postgres store.
func (s *Postgres) BoxTopics(ctx context.Context, tenant string, boxes []string, now time.Time) (map[string]TopicBoxes, error) {
	out := map[string]TopicBoxes{}
	err := s.queryTenant(ctx, tenant, `SELECT task_id::text, from_box FROM messages WHERE tenant_id = $1 AND from_box = ANY($2::text[]) AND expires_at > $3
		UNION SELECT task_id::text, to_box FROM messages WHERE tenant_id = $1 AND to_box = ANY($2::text[]) AND expires_at > $3`,
		[]any{tenant, boxes, now}, func(rows pgx.Rows) error {
			var task, box string
			if err := rows.Scan(&task, &box); err != nil {
				return err
			}
			out[task] = TopicBoxes{All: addBox(out[task].All, box)}
			return nil
		})
	return out, err
}

// FirstLines implements ChannelStatsSkipper on the Memory store.
func (s *Memory) FirstLines(_ context.Context, tenant string, tasks []string, now time.Time) ([]TopicRow, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []TopicRow
	seen := map[[2]string]bool{}
	for _, m := range s.liveLocked(tenant, now) { // oldest first
		k := [2]string{m.TaskID, m.Channel}
		if m.Channel != "" && m.LoopID == "" && !seen[k] && slices.Contains(tasks, m.TaskID) {
			seen[k] = true
			out = append(out, TopicRow{TaskID: m.TaskID, Channel: m.Channel, FirstMsg: m.Msg})
		}
	}
	return out, nil
}

// FirstLines implements ChannelStatsSkipper on the Postgres store.
func (s *Postgres) FirstLines(ctx context.Context, tenant string, tasks []string, now time.Time) ([]TopicRow, error) {
	var out []TopicRow
	err := s.queryTenant(ctx, tenant, `SELECT DISTINCT ON (m.task_id, m.channel) m.task_id::text, m.channel, `+subjectSQL+` FROM messages m
		WHERE m.tenant_id = $1 AND m.task_id = ANY($2::uuid[]) AND m.expires_at > $3 AND m.channel IS NOT NULL AND m.loop_id IS NULL
		ORDER BY m.task_id, m.channel, m.received_at, m.msg_id::text`, []any{tenant, tasks, now}, func(rows pgx.Rows) error {
		var r TopicRow
		if err := rows.Scan(&r.TaskID, &r.Channel, &r.FirstMsg); err != nil {
			return err
		}
		out = append(out, r)
		return nil
	})
	return out, err
}

// ViewChannelStatsSkip implements ChannelStatsSkipper on the Memory store.
func (s *Memory) ViewChannelStatsSkip(_ context.Context, tenant string, q ChannelStatsQuery) ([]ChannelStat, error) {
	return s.viewChannelStats(tenant, q, true), nil
}

// ViewChannelStatsSkip implements ChannelStatsSkipper on the Postgres store.
func (s *Postgres) ViewChannelStatsSkip(ctx context.Context, tenant string, q ChannelStatsQuery) ([]ChannelStat, error) {
	return s.viewChannelStats(ctx, tenant, q, true)
}
