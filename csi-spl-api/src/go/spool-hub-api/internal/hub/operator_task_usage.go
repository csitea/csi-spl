package hub

import (
	"context"
	"net/http"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The instance view's usage read (spec 187 6.2 "Instance": per workspace
// its task count, runs today and tokens this month against its caps;
// SPL-7560), behind the two doors of the 5.1 routes (instanceTaskCaller):
//
//	GET /v1/operator/task-usage
//
// 200 {"day_start", "month_start", "instance": {...}, "workspaces": [...]}.
// A row is {"tenant", "enabled", "tasks", "max_tasks", "runs_today",
// "runs_per_day", "tokens_month", "tokens_per_month"}: the counts the
// runner checks at claim (5.3 item 4: RunsSince from midnight UTC,
// TaskTokensSince from the month's start, both of the row's own level)
// next to the effective limits of 5.3 (taskEffective: the instance's
// override or default, lowered by the workspace's own). "instance" is the
// instance tasks' own (D16, tenant ""). The workspaces are the live ones,
// the list an instance task runs in (taskTenants); tokens_month is 0 on a
// store that keeps no agent runs.

// taskUsage is one row of the usage read.
type taskUsage struct {
	Tenant         string `json:"tenant,omitempty"`
	Enabled        bool   `json:"enabled"`
	Tasks          int    `json:"tasks"`
	MaxTasks       int64  `json:"max_tasks"`
	RunsToday      int    `json:"runs_today"`
	RunsPerDay     int    `json:"runs_per_day"`
	TokensMonth    int64  `json:"tokens_month"`
	TokensPerMonth int64  `json:"tokens_per_month"`
}

// GET /v1/operator/task-usage: the instance's and each live workspace's.
func (s *Server) handleInstanceTaskUsage(w http.ResponseWriter, r *http.Request) {
	_, ts, ok := s.instanceTaskCaller(w, r)
	if !ok {
		return
	}
	ctx := r.Context()
	day, month := store.BudgetWindows(s.o.Now().UTC())
	inst, err := s.taskUsageOf(ctx, ts, "", day, month)
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "the instance's task usage was not read", err)
		return
	}
	rows := []taskUsage{}
	for _, tenant := range s.taskTenants(ctx, store.ScheduledTask{}) {
		u, err := s.taskUsageOf(ctx, ts, tenant, day, month)
		if err != nil {
			writeErrCause(w, http.StatusInternalServerError, "internal", "a workspace's task usage was not read", err)
			return
		}
		rows = append(rows, u)
	}
	writeJSON(w, http.StatusOK, map[string]any{"day_start": day, "month_start": month, "instance": inst, "workspaces": rows})
}

// taskUsageOf is tenant's row ("" = the instance's own, D16).
func (s *Server) taskUsageOf(ctx context.Context, ts store.ScheduledTaskStore, tenant string, day, month time.Time) (taskUsage, error) {
	level := store.TaskLevelWorkspace
	if tenant == "" {
		level = store.TaskLevelInstance
	}
	lim, err := s.taskEffective(ctx, tenant)
	if err != nil {
		return taskUsage{}, err
	}
	iv, err := s.taskInstance(ctx)
	if err != nil {
		return taskUsage{}, err
	}
	u := taskUsage{Tenant: tenant, Enabled: lim.Enabled, MaxTasks: iv.num(taskKeyMaxPerWS),
		RunsPerDay: lim.RunsPerDay, TokensPerMonth: lim.TokensPerMonth}
	tasks, err := ts.ListTasks(ctx, tenant) // deleted ones are left out
	if err != nil {
		return taskUsage{}, err
	}
	u.Tasks = len(tasks)
	if u.RunsToday, err = ts.RunsSince(ctx, tenant, level, day); err != nil {
		return taskUsage{}, err
	}
	if ar, ok := s.o.Store.(store.TaskAgentRuns); ok {
		if u.TokensMonth, err = ar.TaskTokensSince(ctx, tenant, level, month); err != nil {
			return taskUsage{}, err
		}
	}
	return u, nil
}
