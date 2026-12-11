package store

import (
	"context"
	"database/sql"
	"errors"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

// Postgres side of topic_loop_runs.go (rdb 0368, spec 182 v0.18, SPL-7654).

const topicLoopRunCols = `tenant_id, run_id::text, loop_id::text, task_id::text, agent_id,
	coalesce(prompt_msg_id::text, ''), coalesce(reply_msg_id::text, ''), started_at, finished_at, outcome, shown, prompt_text, reply_text`

func scanTopicLoopRun(row pgx.Row) (TopicLoopRun, error) {
	var r TopicLoopRun
	var fin *time.Time
	if err := row.Scan(&r.TenantID, &r.RunID, &r.LoopID, &r.TaskID, &r.AgentID,
		&r.PromptMsgID, &r.ReplyMsgID, &r.StartedAt, &fin, &r.Outcome, &r.Shown, &r.PromptText, &r.ReplyText); err != nil {
		return TopicLoopRun{}, err
	}
	r.StartedAt = r.StartedAt.UTC()
	r.FinishedAt = utcOrZero(fin)
	return r, nil
}

// AddTopicLoopRun implements TopicLoopRunStore (idempotent on run_id).
func (s *Postgres) AddTopicLoopRun(ctx context.Context, tenant string, r TopicLoopRun) (TopicLoopRun, error) {
	row, err := normTopicLoopRun(tenant, r)
	if err != nil {
		return TopicLoopRun{}, err
	}
	var out TopicLoopRun
	err = s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO topic_loop_runs
				(tenant_id, run_id, loop_id, task_id, agent_id, prompt_msg_id, reply_msg_id,
				 started_at, finished_at, outcome, shown, prompt_text, reply_text)
			VALUES ($1, $2, $3, $4, $5, $6::uuid, $7::uuid, $8, $9, $10, $11, $12, $13)
			ON CONFLICT (tenant_id, run_id) DO NOTHING`,
			tenant, row.RunID, row.LoopID, row.TaskID, row.AgentID, nullText(row.PromptMsgID), nullText(row.ReplyMsgID),
			row.StartedAt, nullTime(row.FinishedAt), row.Outcome, row.Shown, row.PromptText, row.ReplyText)
		if err != nil {
			return err
		}
		out, err = scanTopicLoopRun(tx.QueryRow(ctx, `SELECT `+topicLoopRunCols+` FROM topic_loop_runs
			WHERE tenant_id = $1 AND run_id = $2`, tenant, row.RunID))
		return err
	})
	if err != nil {
		return TopicLoopRun{}, mapFK(err)
	}
	return out, nil
}

// FindRunningTopicLoopRun implements TopicLoopRunStore.
func (s *Postgres) FindRunningTopicLoopRun(ctx context.Context, tenant, taskID, promptMsgID, agentID string) (TopicLoopRun, bool, error) {
	if err := checkTenant(tenant); err != nil {
		return TopicLoopRun{}, false, err
	}
	if !isUUID(taskID) || !isUUID(promptMsgID) || agentID == "" {
		return TopicLoopRun{}, false, nil
	}
	var out TopicLoopRun
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		var err error
		out, err = scanTopicLoopRun(tx.QueryRow(ctx, `SELECT r.tenant_id, r.run_id::text, r.loop_id::text, r.task_id::text, r.agent_id,
				coalesce(r.prompt_msg_id::text, ''), coalesce(r.reply_msg_id::text, ''), r.started_at, r.finished_at,
				r.outcome, r.shown, r.prompt_text, r.reply_text
			FROM topic_loop_runs r
			JOIN topic_loops l ON l.tenant_id = r.tenant_id AND l.loop_id = r.loop_id
			WHERE r.tenant_id = $1 AND r.run_id = $2::uuid AND r.task_id = $3::uuid
			  AND r.prompt_msg_id = $2::uuid AND r.agent_id = $4 AND r.outcome = 'running' AND l.silent = true
			  AND NOT EXISTS (
			      SELECT 1 FROM topic_loop_runs newer
			      WHERE newer.tenant_id = r.tenant_id AND newer.loop_id = r.loop_id AND newer.outcome = 'running'
			        AND (newer.started_at, newer.run_id) > (r.started_at, r.run_id)
			  )`,
			tenant, strings.ToLower(promptMsgID), strings.ToLower(taskID), agentID))
		return err
	})
	if errors.Is(err, pgx.ErrNoRows) {
		return TopicLoopRun{}, false, nil
	}
	if err != nil {
		return TopicLoopRun{}, false, err
	}
	return out, true, nil
}

// FinishTopicLoopRun implements TopicLoopRunStore.
func (s *Postgres) FinishTopicLoopRun(ctx context.Context, tenant string, f TopicLoopRunFinish) (TopicLoopRun, bool, error) {
	nf, err := normTopicLoopRunFinish(tenant, f)
	if err != nil {
		return TopicLoopRun{}, false, err
	}
	var out TopicLoopRun
	err = s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		out, err = scanTopicLoopRun(tx.QueryRow(ctx, `WITH target AS (
				SELECT tenant_id, run_id FROM topic_loop_runs
				WHERE tenant_id = $1 AND loop_id = $2 AND agent_id = $3 AND outcome = 'running'
				  AND ($9::uuid IS NULL OR run_id = $9::uuid)
				ORDER BY started_at DESC, run_id DESC LIMIT 1 FOR UPDATE
			)
			UPDATE topic_loop_runs r SET
				outcome = $4, shown = $5, reply_msg_id = $6::uuid, reply_text = $7, finished_at = $8
			FROM target t WHERE r.tenant_id = t.tenant_id AND r.run_id = t.run_id
			RETURNING r.tenant_id, r.run_id::text, r.loop_id::text, r.task_id::text, r.agent_id,
				coalesce(r.prompt_msg_id::text, ''), coalesce(r.reply_msg_id::text, ''), r.started_at, r.finished_at,
				r.outcome, r.shown, r.prompt_text, r.reply_text`,
			tenant, nf.LoopID, nf.AgentID, nf.Outcome, nf.Shown, nullText(nf.ReplyMsgID), nf.ReplyText, nf.At, nullText(nf.RunID)))
		return err
	})
	if errors.Is(err, pgx.ErrNoRows) {
		return TopicLoopRun{}, false, nil
	}
	if err != nil {
		return TopicLoopRun{}, false, err
	}
	return out, true, nil
}

// ListTopicLoopRuns implements TopicLoopRunStore.
func (s *Postgres) ListTopicLoopRuns(ctx context.Context, tenant, taskID, loopID string, limit int) ([]TopicLoopRun, error) {
	task, err := checkTopicLoopTask(tenant, taskID)
	if err != nil {
		return nil, err
	}
	if !isUUID(loopID) {
		return nil, ErrNotFound
	}
	var out []TopicLoopRun
	err = s.queryTenant(ctx, tenant, `SELECT `+topicLoopRunCols+` FROM topic_loop_runs
		WHERE tenant_id = $1 AND task_id = $2 AND loop_id = $3
		ORDER BY started_at DESC, run_id DESC LIMIT $4`,
		[]any{tenant, task, strings.ToLower(loopID), normLoopRunLimit(limit)},
		func(rows pgx.Rows) error {
			r, err := scanTopicLoopRun(rows)
			out = append(out, r)
			return err
		})
	return out, err
}

// RevealTopicLoopMessage implements TopicLoopRunStore: clears messages.loop_id
// so the failed silent prompt becomes visible, triggers topic_head_mark_upd,
// and notifies spool_wui for multi-instance hub fan-out.
func (s *Postgres) RevealTopicLoopMessage(ctx context.Context, tenant, msgID string) (Message, bool, error) {
	if err := checkTenant(tenant); err != nil {
		return Message{}, false, err
	}
	if !isUUID(msgID) {
		return Message{}, false, nil
	}
	id := strings.ToLower(msgID)
	m := Message{TenantID: tenant, MsgID: id}
	var channel, typedBy sql.NullString
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, `WITH up AS (
				UPDATE messages SET loop_id = NULL
				WHERE tenant_id = $1 AND msg_id = $2 AND loop_id IS NOT NULL
				RETURNING task_id::text, channel, from_box, from_id, to_box, to_id,
				          received_at, env, is_parent, typed_by
			),
			nfy AS (SELECT pg_notify('`+WUIWakeChannel+`', $1 || '|' || $2::text) FROM up)
			SELECT u.task_id, u.channel, u.from_box, u.from_id, u.to_box, u.to_id,
			       u.received_at, u.env, u.is_parent, u.typed_by
			FROM up u LEFT JOIN nfy ON true`, tenant, id).
			Scan(&m.TaskID, &channel, &m.FromBox, &m.FromID, &m.ToBox, &m.ToID,
				&m.ReceivedAt, &m.Env, &m.IsParent, &typedBy)
	})
	if errors.Is(err, pgx.ErrNoRows) {
		return Message{}, false, nil
	}
	if err != nil {
		return Message{}, false, err
	}
	m.Channel, m.TypedBy = channel.String, typedBy.String
	return m, true, nil
}
