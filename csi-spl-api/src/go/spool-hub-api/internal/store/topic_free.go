package store

import (
	"context"
	"errors"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

// Free up resources and Close lane on a discussion (spec 186 section 7.1.9,
// rdb 0351, SPL-7064). The owner (HUM-10, t1 9eef3919, msg 2f513dab):
// "free-up resources ... whatever there is an opened agent it will be
// prompted to stop and save the discussion, but exit immediately and if he
// is not within a reasonable time - killed".
//
// One topic_free_requests row per topic: the last request, its scope, who
// and when. A new request overwrites it. Unlike a pause, it keeps no state
// a later read must honour: the hub answers a request only while it is
// young (hub/topic_free.go), the box frees the lanes (do_spl_paused_seats_
// free), and no issue is touched here.

// The scopes of a free-up request.
const (
	TopicFreeAll   = "all"   // every lane and single-topic seat of the topic
	TopicFreeLanes = "lanes" // the task lanes only (Close lane)
)

// ErrBadTopicFree refuses a request with no actor, one longer than rdb
// 0351's requested_by column, or an unknown scope.
var ErrBadTopicFree = errors.New("store: a free-up request needs who (1..64 characters) and a scope (all or lanes)")

// TopicFree is one topic_free_requests row. A zero RequestedAt is "none".
type TopicFree struct {
	TenantID    string
	TaskID      string
	Scope       string
	RequestedBy string
	RequestedAt time.Time
}

// TopicFreeStore is implemented by Memory and Postgres, in the workspace's
// own scope.
type TopicFreeStore interface {
	// SetTopicFree stores a free-up request for taskID (scope all or
	// lanes) by by at at, overwriting the last one. ErrBadTopicTask /
	// ErrBadTopicFree before any write; ErrNotFound: no such workspace.
	SetTopicFree(ctx context.Context, tenant, taskID, scope, by string, at time.Time) (TopicFree, error)
	// TopicFreeRequest answers taskID's last request: one primary key
	// probe; false when there is none or taskID is no uuid.
	TopicFreeRequest(ctx context.Context, tenant, taskID string) (TopicFree, bool, error)
}

var (
	_ TopicFreeStore = (*Memory)(nil)
	_ TopicFreeStore = (*Postgres)(nil)
)

// checkTopicFree validates a request before any write; it answers the task
// id as rdb 0351 stores it (lower case).
func checkTopicFree(tenant, taskID, scope, by string) (string, error) {
	if err := checkTenant(tenant); err != nil {
		return "", err
	}
	if !isUUID(taskID) {
		return "", ErrBadTopicTask
	}
	if by == "" || len(by) > 64 || (scope != TopicFreeAll && scope != TopicFreeLanes) {
		return "", ErrBadTopicFree
	}
	return strings.ToLower(taskID), nil
}

// memTopicFrees is each Memory store's rows, (tenant, task) -> row, under s.mu.
var memTopicFrees = map[*Memory]map[[2]string]TopicFree{}

// SetTopicFree implements TopicFreeStore.
func (s *Memory) SetTopicFree(_ context.Context, tenant, taskID, scope, by string, at time.Time) (TopicFree, error) {
	key, err := checkTopicFree(tenant, taskID, scope, by)
	if err != nil {
		return TopicFree{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[tenant]; !ok {
		return TopicFree{}, ErrNotFound
	}
	if memTopicFrees[s] == nil {
		memTopicFrees[s] = map[[2]string]TopicFree{}
	}
	f := TopicFree{TenantID: tenant, TaskID: key, Scope: scope, RequestedBy: by, RequestedAt: followAt(at)}
	memTopicFrees[s][[2]string{tenant, key}] = f
	return f, nil
}

// TopicFreeRequest implements TopicFreeStore.
func (s *Memory) TopicFreeRequest(_ context.Context, tenant, taskID string) (TopicFree, bool, error) {
	if err := checkTenant(tenant); err != nil {
		return TopicFree{}, false, err
	}
	if !isUUID(taskID) {
		return TopicFree{}, false, nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	f, ok := memTopicFrees[s][[2]string{tenant, strings.ToLower(taskID)}]
	return f, ok, nil
}

// SetTopicFree implements TopicFreeStore: one upsert in the workspace's scope.
func (s *Postgres) SetTopicFree(ctx context.Context, tenant, taskID, scope, by string, at time.Time) (TopicFree, error) {
	key, err := checkTopicFree(tenant, taskID, scope, by)
	if err != nil {
		return TopicFree{}, err
	}
	f := TopicFree{TenantID: tenant}
	err = s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, `INSERT INTO topic_free_requests (tenant_id, task_id, scope, requested_by, requested_at)
			VALUES ($1, $2, $3, $4, $5) ON CONFLICT (tenant_id, task_id) DO UPDATE
			SET scope = EXCLUDED.scope, requested_by = EXCLUDED.requested_by, requested_at = EXCLUDED.requested_at
			RETURNING task_id::text, scope, requested_by, requested_at`,
			tenant, key, scope, by, followAt(at)).Scan(&f.TaskID, &f.Scope, &f.RequestedBy, &f.RequestedAt)
	})
	if err != nil {
		return TopicFree{}, mapFK(err)
	}
	f.RequestedAt = f.RequestedAt.UTC()
	return f, nil
}

// TopicFreeRequest implements TopicFreeStore: one probe of the primary key.
func (s *Postgres) TopicFreeRequest(ctx context.Context, tenant, taskID string) (TopicFree, bool, error) {
	if err := checkTenant(tenant); err != nil {
		return TopicFree{}, false, err
	}
	if !isUUID(taskID) {
		return TopicFree{}, false, nil
	}
	f := TopicFree{TenantID: tenant}
	err := s.queryRowTenant(ctx, tenant, `SELECT task_id::text, scope, requested_by, requested_at FROM topic_free_requests
		WHERE tenant_id = $1 AND task_id = $2::uuid`,
		[]any{tenant, strings.ToLower(taskID)}, &f.TaskID, &f.Scope, &f.RequestedBy, &f.RequestedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return TopicFree{}, false, nil
	}
	if err != nil {
		return TopicFree{}, false, err
	}
	f.RequestedAt = f.RequestedAt.UTC()
	return f, true, nil
}
