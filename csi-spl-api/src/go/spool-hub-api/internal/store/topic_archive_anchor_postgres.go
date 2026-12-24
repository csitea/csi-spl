package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

// Postgres side of topic_archive_anchor.go (SPL-7775). Every statement runs
// in the tenant scope.

// taskAnchorSQL is TaskAnchor's row ($1 tenant, $2 task, $3 now): the
// task's earliest row in retention, no loop row, while no is_parent=1 row
// of it is in retention (messages_task_received serves both probes).
const taskAnchorSQL = `SELECT m.msg_id::text, m.channel, m.received_at,
			EXISTS (SELECT 1 FROM issues i WHERE i.tenant_id = m.tenant_id AND i.task_id = m.task_id)
		FROM messages m
		WHERE m.tenant_id = $1 AND m.task_id = $2::uuid AND m.expires_at > $3 AND m.loop_id IS NULL
			AND NOT EXISTS (SELECT 1 FROM messages e WHERE e.tenant_id = $1 AND e.task_id = $2::uuid
				AND e.is_parent = 1 AND e.expires_at > $3)
		ORDER BY m.received_at, m.msg_id LIMIT 1`

// TaskAnchor answers the anchor of task (taskAnchorSQL), else ErrNotFound.
func (s *Postgres) TaskAnchor(ctx context.Context, tenant, task string, now time.Time) (TaskCard, error) {
	if !canonUUIDRe.MatchString(task) {
		return TaskCard{}, ErrNotFound
	}
	var c TaskCard
	var channel *string
	err := s.queryRowTenant(ctx, tenant, taskAnchorSQL, []any{tenant, task, now}, &c.MsgID, &channel, &c.ReceivedAt, &c.IssueTopic)
	if errors.Is(err, pgx.ErrNoRows) {
		return TaskCard{}, ErrNotFound
	}
	if err != nil {
		return TaskCard{}, err
	}
	c.Channel = deref(channel)
	return c, nil
}

// clearTopicArchivedSQL is the unarchive by anchor ($1 tenant, $2 task):
// every archived row of the task, the row whose msg_id is the task, and the
// mirrors of those (spec 067 edge 3, as archiveMirrorsTx).
const clearTopicArchivedSQL = `WITH z AS (SELECT msg_id FROM messages
		WHERE tenant_id = $1 AND archived_at IS NOT NULL AND (task_id = $2::uuid OR msg_id = $2::uuid))
	UPDATE messages SET archived_at = NULL, archived_by = NULL
	WHERE tenant_id = $1 AND archived_at IS NOT NULL
		AND (msg_id IN (SELECT msg_id FROM z) OR mirror_of IN (SELECT msg_id FROM z))`

// SetTopicArchived archives task on its anchor row, or unarchives it by
// clearing every archived row of the task (clearTopicArchivedSQL).
func (s *Postgres) SetTopicArchived(ctx context.Context, tenant, task, anchor, by string, at time.Time, archived bool) (CardState, error) {
	if !canonUUIDRe.MatchString(task) || !canonUUIDRe.MatchString(anchor) {
		return CardState{}, ErrNotFound
	}
	if archived {
		return s.SetArchived(ctx, tenant, anchor, by, at, true)
	}
	var c CardState
	err := s.inTenantRetry(ctx, tenant, func(tx pgx.Tx) error {
		if err := scanCard(ctx, tx, tenant, anchor, time.Time{}, &c); err != nil {
			return err
		}
		if c.TaskID != task {
			return ErrNotFound
		}
		if _, err := tx.Exec(ctx, clearTopicArchivedSQL, tenant, task); err != nil {
			return err
		}
		c = CardState{} // scanCard leaves a stamp it does not read: a fresh state after the clear
		if err := scanCard(ctx, tx, tenant, anchor, time.Time{}, &c); err != nil {
			return err
		}
		var err error
		c.Followed, err = followUnarchiveTx(ctx, tx, tenant, []string{task}, by, at)
		return err
	})
	return c, err
}
