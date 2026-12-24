package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

// Postgres side of topic_priority.go (rdb 0214, spec 150 row B1). Every read
// and write runs in the workspace's own scope (rdb 0214's tenant_scope
// policy); the change_stamp trigger moves the tenant's stamp on a set.

// SetTopicPriority implements TopicPriorityStore: one upsert, its row back.
func (s *Postgres) SetTopicPriority(ctx context.Context, tenant, taskID string, prio int, by string, at time.Time) (TopicPriority, error) {
	key, err := checkTopicPriority(tenant, taskID, prio)
	if err != nil {
		return TopicPriority{}, err
	}
	p := TopicPriority{TenantID: tenant}
	err = s.queryRowTenantRetry(ctx, tenant, `INSERT INTO topic_priorities (tenant_id, task_id, priority, set_by, set_at)
		VALUES ($1, $2, $3, $4, $5)
		ON CONFLICT (tenant_id, task_id) DO UPDATE SET priority = EXCLUDED.priority,
			set_by = EXCLUDED.set_by, set_at = EXCLUDED.set_at
		RETURNING task_id::text, priority, set_by, set_at`,
		[]any{tenant, key, prio, by, at.UTC()}, &p.TaskID, &p.Priority, &p.SetBy, &p.SetAt)
	if err != nil {
		return TopicPriority{}, mapFK(err)
	}
	p.SetAt = p.SetAt.UTC()
	return p, nil
}

// InheritTopicPriority implements TopicPriorityStore: one statement, so a
// priority set meanwhile on the target is kept (DO NOTHING, no row back).
func (s *Postgres) InheritTopicPriority(ctx context.Context, tenant, source, target, by string, at time.Time) (TopicPriority, bool, error) {
	from, err := checkTopicPriority(tenant, source, TopicPriorityMin)
	if err != nil {
		return TopicPriority{}, false, err
	}
	to, err := checkTopicPriority(tenant, target, TopicPriorityMin)
	if err != nil {
		return TopicPriority{}, false, err
	}
	p := TopicPriority{TenantID: tenant}
	err = s.queryRowTenantRetry(ctx, tenant, `INSERT INTO topic_priorities (tenant_id, task_id, priority, set_by, set_at)
		SELECT tenant_id, $3::uuid, priority, $4, $5 FROM topic_priorities WHERE tenant_id = $1 AND task_id = $2::uuid
		ON CONFLICT (tenant_id, task_id) DO NOTHING
		RETURNING task_id::text, priority, set_by, set_at`,
		[]any{tenant, from, to, by, at.UTC()}, &p.TaskID, &p.Priority, &p.SetBy, &p.SetAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return TopicPriority{}, false, nil
	}
	if err != nil {
		return TopicPriority{}, false, mapFK(err)
	}
	p.SetAt = p.SetAt.UTC()
	return p, true, nil
}

// TopicPriorities implements TopicPriorityStore: one probe of the primary
// key for the asked ids, none when no asked id is a uuid.
func (s *Postgres) TopicPriorities(ctx context.Context, tenant string, taskIDs []string) (map[string]int, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	out, keys := defaultTopicPriorities(taskIDs)
	stored, err := s.storedTopicPriorities(ctx, tenant, keys)
	if err != nil {
		return nil, err
	}
	return foldTopicPriorities(out, stored), nil
}

// SetTopicPriorities implements TopicPriorityStore: the same one probe,
// only the rows found.
func (s *Postgres) SetTopicPriorities(ctx context.Context, tenant string, taskIDs []string) (map[string]int, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	_, keys := defaultTopicPriorities(taskIDs)
	stored, err := s.storedTopicPriorities(ctx, tenant, keys)
	if err != nil {
		return nil, err
	}
	return setOnly(taskIDs, stored), nil
}

// storedTopicPriorities is key -> priority for the keys with a row; no
// query when there is no key.
func (s *Postgres) storedTopicPriorities(ctx context.Context, tenant string, keys []string) (map[string]int, error) {
	stored := map[string]int{}
	if len(keys) == 0 {
		return stored, nil
	}
	err := s.queryTenant(ctx, tenant, `SELECT task_id::text, priority FROM topic_priorities
		WHERE tenant_id = $1 AND task_id = ANY ($2::uuid[])`, []any{tenant, keys},
		func(r pgx.Rows) error {
			var k string
			var p int
			err := r.Scan(&k, &p)
			stored[k] = p
			return err
		})
	if err != nil {
		return nil, err
	}
	return stored, nil
}

// SetTopicPriorityRows implements TopicPriorityStore: the same one probe,
// the whole rows.
func (s *Postgres) SetTopicPriorityRows(ctx context.Context, tenant string, taskIDs []string) (map[string]TopicPriority, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	_, keys := defaultTopicPriorities(taskIDs)
	out := map[string]TopicPriority{}
	if len(keys) == 0 {
		return out, nil
	}
	err := s.queryTenant(ctx, tenant, `SELECT task_id::text, priority, set_by, set_at FROM topic_priorities
		WHERE tenant_id = $1 AND task_id = ANY ($2::uuid[])`, []any{tenant, keys},
		func(r pgx.Rows) error {
			p := TopicPriority{TenantID: tenant}
			err := r.Scan(&p.TaskID, &p.Priority, &p.SetBy, &p.SetAt)
			p.SetAt = p.SetAt.UTC()
			out[p.TaskID] = p
			return err
		})
	if err != nil {
		return nil, err
	}
	return out, nil
}
