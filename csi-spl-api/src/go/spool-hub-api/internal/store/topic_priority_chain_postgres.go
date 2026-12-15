package store

import (
	"context"

	"github.com/jackc/pgx/v5"
)

// Postgres side of topic_priority_chain.go. The chain itself is the rdb
// 0390 trigger; these are its two reads for the hub.

// laneIssueTopicsSQL: $1 tenant, $2 the numbers (int[]; NULL: every one).
// The issue key's prefix must be the workspace's, as in the trigger.
const laneIssueTopicsSQL = `SELECT DISTINCT l.issue_number, l.topic_task::text FROM fleet_lanes l
	WHERE l.tenant_id = $1 AND l.state <> 'done' AND l.topic_task IS NOT NULL AND l.issue_number IS NOT NULL
	  AND ($2::int[] IS NULL OR l.issue_number = ANY($2::int[]))
	  AND split_part(l.issue_key, '-', 1) = COALESCE((SELECT prefix FROM issue_counters WHERE tenant_id = $1), 'SPL')
	ORDER BY 1, 2`

// LaneIssueTopics implements LaneTopicLinks.
func (s *Postgres) LaneIssueTopics(ctx context.Context, tenant string, numbers []int) (map[int][]string, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	out := map[int][]string{}
	err := s.queryTenant(ctx, tenant, laneIssueTopicsSQL, []any{tenant, numbers}, func(r pgx.Rows) error {
		var n int
		var topic string
		if err := r.Scan(&n, &topic); err != nil {
			return err
		}
		out[n] = append(out[n], topic)
		return nil
	})
	return out, err
}

// SetTopicsByPrefix implements TopicPriorityPrefixes: one range of the
// primary key.
func (s *Postgres) SetTopicsByPrefix(ctx context.Context, tenant, prefix string, limit int) ([]string, error) {
	out := []string{}
	if err := checkTenant(tenant); err != nil || !TopicPrefixRe.MatchString(prefix) {
		return out, err
	}
	err := s.queryTenant(ctx, tenant, `SELECT task_id::text FROM topic_priorities
		WHERE tenant_id = $1 AND task_id BETWEEN $2::uuid AND $3::uuid ORDER BY 1 LIMIT $4`,
		[]any{tenant, prefix + "-0000-0000-0000-000000000000", prefix + "-ffff-ffff-ffff-ffffffffffff", limit},
		func(r pgx.Rows) error {
			var id string
			if err := r.Scan(&id); err != nil {
				return err
			}
			out = append(out, id)
			return nil
		})
	return out, err
}
