package store

import (
	"context"
	"sort"
	"time"

	"github.com/jackc/pgx/v5"
)

// TopicVisits keeps a member's topic opens of the last 24 hours (rdb 0363,
// SPL-7385), for the left panel's Recent tab. Owner HUM-10, t1 4aebdaf5:
// "the last 24 hours' most visited topics" of "that particular user".
type TopicVisits interface {
	// RecordTopicVisit stores one open of taskID by the member at now and
	// drops that member's opens older than TopicVisitWindow. The caller
	// validated taskID (a uuid).
	RecordTopicVisit(ctx context.Context, tenant, humanID, taskID string, now time.Time) error
	// RecentTopics is the member's topics opened since now - TopicVisitWindow,
	// most opens first, then the latest open first, at most limit.
	RecentTopics(ctx context.Context, tenant, humanID string, now time.Time, limit int) ([]TopicVisitCount, error)
}

var (
	_ TopicVisits = (*Memory)(nil)
	_ TopicVisits = (*Postgres)(nil)
)

// TopicVisitWindow is how far back Recent counts (the owner's 24 hours).
const TopicVisitWindow = 24 * time.Hour

// TopicVisit is one open of a topic.
type TopicVisit struct {
	TaskID string
	At     time.Time
}

// TopicVisitCount is one Recent row: a topic, how often it was opened in the
// window, and its latest open.
type TopicVisitCount struct {
	TaskID string
	Visits int
	LastAt time.Time
}

// rankVisits orders Recent: most opens first, then the latest open, then the
// task id (a stable order for equal rows).
func rankVisits(rows []TopicVisitCount) {
	sort.Slice(rows, func(i, j int) bool {
		a, b := rows[i], rows[j]
		if a.Visits != b.Visits {
			return a.Visits > b.Visits
		}
		if !a.LastAt.Equal(b.LastAt) {
			return a.LastAt.After(b.LastAt)
		}
		return a.TaskID < b.TaskID
	})
}

// RecordTopicVisit records one open of a topic by a member and drops that
// member's opens older than TopicVisitWindow.
func (s *Memory) RecordTopicVisit(_ context.Context, tenant, humanID, taskID string, now time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.topicVisits == nil {
		s.topicVisits = map[[2]string][]TopicVisit{}
	}
	k := [2]string{tenant, humanID}
	kept := []TopicVisit{}
	for _, v := range s.topicVisits[k] {
		if !v.At.Before(now.Add(-TopicVisitWindow)) {
			kept = append(kept, v)
		}
	}
	s.topicVisits[k] = append(kept, TopicVisit{TaskID: taskID, At: now})
	return nil
}

// RecentTopics returns the member's topics opened within TopicVisitWindow
// before now, ranked by rankVisits; limit > 0 caps the rows.
func (s *Memory) RecentTopics(_ context.Context, tenant, humanID string, now time.Time, limit int) ([]TopicVisitCount, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	by := map[string]*TopicVisitCount{}
	for _, v := range s.topicVisits[[2]string{tenant, humanID}] {
		if v.At.Before(now.Add(-TopicVisitWindow)) {
			continue
		}
		c := by[v.TaskID]
		if c == nil {
			c = &TopicVisitCount{TaskID: v.TaskID}
			by[v.TaskID] = c
		}
		c.Visits++
		if v.At.After(c.LastAt) {
			c.LastAt = v.At
		}
	}
	out := make([]TopicVisitCount, 0, len(by))
	for _, c := range by {
		out = append(out, *c)
	}
	rankVisits(out)
	if limit > 0 && len(out) > limit {
		out = out[:limit]
	}
	return out, nil
}

// RecordTopicVisit records one open of a topic by a member and drops that
// member's opens older than TopicVisitWindow.
func (s *Postgres) RecordTopicVisit(ctx context.Context, tenant, humanID, taskID string, now time.Time) error {
	// One round trip: the prune of the member's stale opens and the insert
	// run as one implicit transaction in the tenant scope.
	_, err := s.execTenant(ctx, tenant, `WITH gone AS (DELETE FROM topic_visits
			WHERE tenant_id = $1 AND member_id = $2 AND at < $5)
		INSERT INTO topic_visits (tenant_id, member_id, task_id, at) VALUES ($1, $2, $3, $4)`,
		tenant, humanID, taskID, now, now.Add(-TopicVisitWindow))
	return err
}

// RecentTopics returns the member's topics opened within TopicVisitWindow
// before now, in rankVisits' order, at most limit rows (SQL LIMIT).
func (s *Postgres) RecentTopics(ctx context.Context, tenant, humanID string, now time.Time, limit int) ([]TopicVisitCount, error) {
	out := []TopicVisitCount{}
	err := s.queryTenant(ctx, tenant, `SELECT task_id, count(*)::int, max(at) FROM topic_visits
		WHERE tenant_id = $1 AND member_id = $2 AND at >= $3
		GROUP BY task_id ORDER BY count(*) DESC, max(at) DESC, task_id LIMIT $4`,
		[]any{tenant, humanID, now.Add(-TopicVisitWindow), limit}, func(r pgx.Rows) error {
			var c TopicVisitCount
			if err := r.Scan(&c.TaskID, &c.Visits, &c.LastAt); err != nil {
				return err
			}
			out = append(out, c)
			return nil
		})
	return out, err
}
