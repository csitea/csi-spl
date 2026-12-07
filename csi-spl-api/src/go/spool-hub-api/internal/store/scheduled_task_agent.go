package store

import (
	"context"
	"encoding/json"
	"slices"
	"sort"
	"time"

	"github.com/jackc/pgx/v5"
)

// The store half of a scheduled task's agent run (spec 187 v0.7 sections
// 4.3 "Agent", 4.6 and 5.3 item 4, row S5). An agent run outlives the tick
// that started it: the hub writes the run's matched and acted counts and
// its agent while the run stays `running` (RunDispatched), the agent's
// answer or the timeout closes it once (CloseAgentRun), the ticker reads
// the runs still waiting (RunningAgentRuns), and the D7 token cap is the
// sum of the runs' tokens this month (TaskTokensSince), each run's tokens
// copied from the usage ledger (rdb 0171) of the turn its answer closed.
//
// Optional, as the hub's taskPurger is: a store without it runs no agent
// action (the hub ends such a run `failed`). Both stores implement it
// here, over the rows and the shared rules of scheduled_task.go.

// TaskAgentRuns keeps an agent run between its dispatch and its answer.
type TaskAgentRuns interface {
	// RunDispatched writes Matched, Acted and AgentID of the running run
	// (TenantID, RunID); the run stays running with no end time.
	// ErrNotFound when the run is gone or no longer running.
	RunDispatched(ctx context.Context, r TaskRun) error
	// CloseAgentRun is FinishRun for a run that is still running: false,
	// nil when the run is gone or another caller closed it first, so the
	// answer and the timeout close it once.
	CloseAgentRun(ctx context.Context, r TaskRun) (bool, error)
	// RunningAgentRuns are the running runs with an agent that started
	// before before, of every workspace (the operator scope, as the
	// ticker's claim), oldest first, at most limit (100 when <= 0).
	RunningAgentRuns(ctx context.Context, before time.Time, limit int) ([]TaskRun, error)
	// TaskTokensSince sums the tokens of the runs of one level since
	// since, as RunsSince counts them: a workspace's own, or the
	// instance's over every workspace (D16).
	TaskTokensSince(ctx context.Context, tenant, level string, since time.Time) (int64, error)
}

var (
	_ TaskAgentRuns = (*Memory)(nil)
	_ TaskAgentRuns = (*Postgres)(nil)
)

// dispatchedRun is r as RunDispatched writes it, or ErrBadTask.
func dispatchedRun(r TaskRun) (TaskRun, error) {
	r.Outcome = "running"
	if err := checkTenant(r.TenantID); err != nil {
		return TaskRun{}, err
	}
	if !isUUID(r.RunID) || r.AgentID == "" || !checkRunResult(r) {
		return TaskRun{}, ErrBadTask
	}
	return r, nil
}

// closedRun is r as CloseAgentRun writes it: finishedRun's row, never
// still running.
func closedRun(r TaskRun) (TaskRun, error) {
	if r.Outcome == "running" {
		return TaskRun{}, ErrBadTask
	}
	return finishedRun(r)
}

// ---- Memory ------------------------------------------------------------------

// RunDispatched implements TaskAgentRuns.
func (s *Memory) RunDispatched(_ context.Context, r TaskRun) error {
	row, err := dispatchedRun(r)
	if err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	rl := s.taskRunsLocked()
	k := [2]string{row.TenantID, row.RunID}
	old, ok := rl[k]
	if !ok || old.Outcome != "running" {
		return ErrNotFound
	}
	old.Matched, old.Acted, old.AgentID = row.Matched, row.Acted, row.AgentID
	rl[k] = runCopy(old)
	return nil
}

// CloseAgentRun implements TaskAgentRuns.
func (s *Memory) CloseAgentRun(_ context.Context, r TaskRun) (bool, error) {
	row, err := closedRun(r)
	if err != nil {
		return false, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	rl := s.taskRunsLocked()
	k := [2]string{row.TenantID, row.RunID}
	old, ok := rl[k]
	if !ok || old.Outcome != "running" {
		return false, nil
	}
	old.EndedAt, old.Outcome, old.Matched, old.Acted = row.EndedAt, row.Outcome, row.Matched, row.Acted
	old.Failures, old.Error, old.Tokens, old.AgentID, old.ResultMsgID = row.Failures, row.Error, row.Tokens, row.AgentID, row.ResultMsgID
	rl[k] = runCopy(old)
	return true, nil
}

// RunningAgentRuns implements TaskAgentRuns.
func (s *Memory) RunningAgentRuns(_ context.Context, before time.Time, limit int) ([]TaskRun, error) {
	if limit <= 0 {
		limit = taskListDefault
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []TaskRun
	for _, r := range s.taskRunsLocked() {
		if r.Outcome == "running" && r.AgentID != "" && r.StartedAt.Before(before) {
			out = append(out, runCopy(r))
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if !out[i].StartedAt.Equal(out[j].StartedAt) {
			return out[i].StartedAt.Before(out[j].StartedAt)
		}
		return out[i].RunID < out[j].RunID
	})
	return out[:min(len(out), limit)], nil
}

// TaskTokensSince implements TaskAgentRuns.
func (s *Memory) TaskTokensSince(_ context.Context, tenant, level string, since time.Time) (int64, error) {
	if err := checkRunsSince(tenant, level); err != nil {
		return 0, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	var n int64
	for k, r := range s.taskRunsLocked() {
		if (tenant == "" || k[0] == tenant) && r.Level == level && !r.StartedAt.Before(since) {
			n += r.Tokens
		}
	}
	return n, nil
}

// ---- Postgres ----------------------------------------------------------------

// RunDispatched implements TaskAgentRuns.
func (s *Postgres) RunDispatched(ctx context.Context, r TaskRun) error {
	row, err := dispatchedRun(r)
	if err != nil {
		return err
	}
	tag, err := s.execTenant(ctx, row.TenantID, `UPDATE scheduled_task_runs SET matched = $3, acted = $4, agent_id = $5
		WHERE tenant_id = $1 AND run_id = $2 AND outcome = 'running'`, row.TenantID, row.RunID, row.Matched, row.Acted, row.AgentID)
	if err == nil && tag.RowsAffected() == 0 {
		return ErrNotFound
	}
	return err
}

// CloseAgentRun implements TaskAgentRuns: FinishRun's UPDATE, only while
// the row is running, so of two closers one writes.
func (s *Postgres) CloseAgentRun(ctx context.Context, r TaskRun) (bool, error) {
	row, err := closedRun(r)
	if err != nil {
		return false, err
	}
	fails, err := json.Marshal(row.Failures)
	if err != nil {
		return false, err
	}
	tag, err := s.execTenant(ctx, row.TenantID, `UPDATE scheduled_task_runs SET ended_at = $3, outcome = $4, matched = $5,
			acted = $6, failures = $7::jsonb, error = $8, tokens = $9, agent_id = $10, result_msg_id = NULLIF($11, '')::uuid
		WHERE tenant_id = $1 AND run_id = $2 AND outcome = 'running'`, row.TenantID, row.RunID, row.EndedAt, row.Outcome,
		row.Matched, row.Acted, string(fails), row.Error, row.Tokens, row.AgentID, row.ResultMsgID)
	if err != nil {
		return false, err
	}
	return tag.RowsAffected() == 1, nil
}

// RunningAgentRuns implements TaskAgentRuns, in the operator scope.
func (s *Postgres) RunningAgentRuns(ctx context.Context, before time.Time, limit int) ([]TaskRun, error) {
	if limit <= 0 {
		limit = taskListDefault
	}
	var out []TaskRun
	err := s.asOperatorQuery(ctx, `SELECT `+runCols+` FROM scheduled_task_runs
		WHERE outcome = 'running' AND agent_id <> '' AND started_at < $1
		ORDER BY started_at, run_id LIMIT $2`, []any{before.UTC(), limit}, func(rows pgx.Rows) error {
		r, err := scanRun(rows)
		out = append(out, r)
		return err
	})
	return slices.Clip(out), err
}

// TaskTokensSince implements TaskAgentRuns: a workspace's sum in its own
// scope, the instance's over every workspace in the operator scope.
func (s *Postgres) TaskTokensSince(ctx context.Context, tenant, level string, since time.Time) (int64, error) {
	if err := checkRunsSince(tenant, level); err != nil {
		return 0, err
	}
	var n int64
	err := s.taskScope(ctx, tenant, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, `SELECT coalesce(sum(tokens), 0)::bigint FROM scheduled_task_runs
			WHERE ($1::text IS NULL OR tenant_id = $1) AND level = $3 AND started_at >= $2`,
			nullText(tenant), since.UTC(), level).Scan(&n)
	})
	return n, err
}
