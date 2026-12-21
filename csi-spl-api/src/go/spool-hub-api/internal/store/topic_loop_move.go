package store

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"
)

// Re-incarnate a discussion (spec 034, SPL-8900; owner HUM-10, t1 35d083a3,
// poll 75fe30e5 answer 3 "B - Move them"): the old topic's loops move to
// the new topic with its open issues. Every loop of the old topic, on or
// paused, takes the new task id and goes after the new topic's own loops
// (its position plus the new topic's highest + 1, the order among the moved
// ones kept). What only makes sense in the old topic is dropped: an armed
// idle wait (idle_due_at, idle_post: a human post of the old topic) and the
// agent whose reply it awaited. The time keys (next, daily) are kept, so a
// loop fires on its own clock in the new topic.

// TopicLoopMover is the store side of the loop move.
type TopicLoopMover interface {
	// MoveTopicLoops moves tenant's loops of topic from to topic to and
	// answers how many moved. Two moves at once move each loop once.
	MoveTopicLoops(ctx context.Context, tenant, from, to string) (int, error)
}

var (
	_ TopicLoopMover = (*Memory)(nil)
	_ TopicLoopMover = (*Postgres)(nil)
)

// MoveTopicLoops moves the loops of topic from to topic to (on the Memory store).
func (s *Memory) MoveTopicLoops(_ context.Context, tenant, from, to string) (int, error) {
	src, err := checkTopicLoopTask(tenant, from)
	if err != nil {
		return 0, err
	}
	dst, err := checkTopicLoopTask(tenant, to)
	if err != nil {
		return 0, err
	}
	if src == dst {
		return 0, ErrBadTopicTask
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	tl := s.topicLoopsLocked()
	base := 0
	for k, l := range tl {
		if k[0] == tenant && l.TaskID == dst && l.Position+1 > base {
			base = l.Position + 1
		}
	}
	n := 0
	for k, l := range tl {
		if k[0] != tenant || l.TaskID != src {
			continue
		}
		l.TaskID, l.Position = dst, l.Position+base
		l.IdleDueAt, l.IdlePost = time.Time{}, ""
		l.Awaiting, l.AwaitUntil = "", time.Time{}
		tl[k] = l
		n++
	}
	return n, nil
}

// moveTopicLoopsSQL: $1 tenant, $2 from, $3 to. The offset is read in the
// same statement; the rows of from are locked by the UPDATE, so a second
// move at once finds none left (READ COMMITTED re-check of task_id).
const moveTopicLoopsSQL = `UPDATE topic_loops SET task_id = $3,
		position = position + COALESCE((SELECT max(d.position) + 1 FROM topic_loops d WHERE d.tenant_id = $1 AND d.task_id = $3), 0),
		idle_due_at = NULL, idle_post = NULL, awaiting = '', awaiting_until = NULL
	WHERE tenant_id = $1 AND task_id = $2`

// MoveTopicLoops moves the loops of topic from to topic to (on Postgres).
func (s *Postgres) MoveTopicLoops(ctx context.Context, tenant, from, to string) (int, error) {
	src, err := checkTopicLoopTask(tenant, from)
	if err != nil {
		return 0, err
	}
	dst, err := checkTopicLoopTask(tenant, to)
	if err != nil {
		return 0, err
	}
	if src == dst {
		return 0, ErrBadTopicTask
	}
	n := 0
	err = s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx, moveTopicLoopsSQL, tenant, src, dst)
		n = int(tag.RowsAffected())
		return err
	})
	return n, err
}
