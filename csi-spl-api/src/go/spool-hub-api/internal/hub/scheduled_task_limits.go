package hub

import (
	"context"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The effective limits of spec 187 5.3 (row S3: the instance defaults of
// 5.1 and the run cap; row S6 extends this file with the instance's
// hub_settings, its per-workspace overrides and the workspace level of
// 5.2, plan 2.4 N4 a). The token cap is row S5's: only an agent run spends
// tokens (N4 b).

// taskLimits are the settings of 5.3 in force for one workspace.
type taskLimits struct {
	Enabled          bool
	MembersMayCreate bool
	RunsPerDay       int
	TokensPerMonth   int64
	Actions          map[string]bool
	MinIntervalMin   int
	MaxChainDepth    int
}

// taskMinIntervalDefault is tasks.min_interval_min (5.1).
const taskMinIntervalDefault = 15

// taskEffective answers the effective settings of 5.3 for tenant ("" = the
// instance's own, D16). Until row S6 they are the 5.1 defaults everywhere.
func (s *Server) taskEffective(_ context.Context, _ string) (taskLimits, error) {
	actions := make(map[string]bool, len(store.TaskActions))
	for _, a := range store.TaskActions {
		actions[a] = true
	}
	return taskLimits{Enabled: true, MembersMayCreate: true, RunsPerDay: store.TaskRunsPerDayDefault,
		TokensPerMonth: store.TaskTokensPerMonthDefault, Actions: actions,
		MinIntervalMin: taskMinIntervalDefault, MaxChainDepth: store.TaskChainMax}, nil
}

// taskRunRefusal is why a run of t in tenant may not act (5.3 items 1, 3
// and 4): "disabled", "action_off", "cap", or "" when it may. The run cap
// counts the runs since midnight UTC: the workspace's own for a workspace
// task, the instance's over every workspace for an instance task (D16).
func (s *Server) taskRunRefusal(ctx context.Context, t store.ScheduledTask, tenant string, now time.Time) (string, error) {
	scope, level := tenant, store.TaskLevelWorkspace
	if t.Level == store.TaskLevelInstance {
		scope, level = "", store.TaskLevelInstance
	}
	lim, err := s.taskEffective(ctx, scope)
	if err != nil {
		return "", err
	}
	switch {
	case !lim.Enabled:
		return "disabled", nil
	case !lim.Actions[t.ActionKind]:
		return "action_off", nil
	}
	n, err := s.taskStore().RunsSince(ctx, scope, level, now.UTC().Truncate(24*time.Hour))
	if err != nil {
		return "", err
	}
	if n >= lim.RunsPerDay {
		return "cap", nil
	}
	if t.ActionKind == "agent" {
		return s.taskTokenRefusal(ctx, t, tenant, scope, level, lim, now) // row S5, scheduled_task_agent.go
	}
	return "", nil
}
