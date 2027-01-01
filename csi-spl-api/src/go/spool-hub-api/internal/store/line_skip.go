package store

import (
	"context"
	"slices"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

// LineSkip names the lines a count leaves out: those of Tasks, and those
// from or to one of Boxes. The caller decides which (hub listRules); the
// zero value leaves out none and changes no statement.
type LineSkip struct{ Tasks, Boxes []string }

func (k LineSkip) skips(m *Message) bool {
	return slices.Contains(k.Boxes, m.FromBox) || slices.Contains(k.Boxes, m.ToBox) || slices.Contains(k.Tasks, strings.ToLower(m.TaskID))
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

// ChannelStatsSkipper is the channel list for a reader a box owner lock
// applies to: BoxTopics is every topic with a live line from or to one of
// boxes (All holds those of boxes it touches), from which the hub decides
// Skip for ViewChannelStatsSkip. Each is one round trip.
type ChannelStatsSkipper interface {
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

// ViewChannelStatsSkip implements ChannelStatsSkipper on the Memory store.
func (s *Memory) ViewChannelStatsSkip(_ context.Context, tenant string, q ChannelStatsQuery) ([]ChannelStat, error) {
	return s.viewChannelStats(tenant, q, true), nil
}

// ViewChannelStatsSkip implements ChannelStatsSkipper on the Postgres store.
func (s *Postgres) ViewChannelStatsSkip(ctx context.Context, tenant string, q ChannelStatsQuery) ([]ChannelStat, error) {
	return s.viewChannelStats(ctx, tenant, q, true)
}
