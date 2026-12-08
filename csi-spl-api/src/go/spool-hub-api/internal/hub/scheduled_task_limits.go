package hub

import (
	"context"
	"slices"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The effective limits of spec 187 5.3 (row S3: the run cap; row S6,
// SPL-7515: the instance's hub_settings, its per-workspace overrides and
// the workspace level of 5.2, scheduled_task_settings.go). The token cap is
// row S5's: only an agent run spends tokens (plan 2.4 N4 b).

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
// instance's own, D16): instance off beats everything (item 1), a cap is
// the lower of the instance's (its override, else its default) and the
// workspace's own (item 2; the workspace's 0 = the instance's), an action
// is allowed only where both levels allow it (item 3).
func (s *Server) taskEffective(ctx context.Context, tenant string) (taskLimits, error) {
	iv, err := s.taskInstance(ctx)
	if err != nil {
		return taskLimits{}, err
	}
	lim := taskLimits{Enabled: iv.flag(taskKeyEnabled), MembersMayCreate: true, Actions: map[string]bool{},
		MinIntervalMin: int(iv.num(taskKeyMinInterval)), MaxChainDepth: int(iv.num(taskKeyMaxChain))}
	for _, a := range iv.actions() {
		lim.Actions[a] = true
	}
	if tenant == "" {
		lim.RunsPerDay, lim.TokensPerMonth = int(iv.num(taskKeyInstRuns)), iv.num(taskKeyInstQuota)
		return lim, nil
	}
	ws, err := s.taskWorkspaceSettings(ctx, tenant)
	if err != nil {
		return taskLimits{}, err
	}
	runs, tokens := iv.caps(tenant)
	if n := int64(ws.Int(taskWSKeyRuns)); n > 0 && n < runs {
		runs = n
	}
	if n := int64(ws.Int(taskWSKeyQuota)); n > 0 && n < tokens {
		tokens = n
	}
	lim.Enabled = lim.Enabled && ws.Bool(taskWSKeyEnabled)
	lim.MembersMayCreate = ws.Bool(taskWSKeyMembers)
	lim.RunsPerDay, lim.TokensPerMonth = int(runs), tokens
	if own, _ := taskActionList(ws.String(taskWSKeyActions)); own != nil {
		for a := range lim.Actions {
			lim.Actions[a] = slices.Contains(own, a)
		}
	}
	return lim, nil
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
