package hub

import (
	"context"
	"errors"
	"fmt"
	"slices"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/search"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/taskcron"
)

// The runner of scheduled tasks (spec 187 v0.7 sections 4.2, 4.4 and 8.2,
// row S3, SPL-6784). One 60 s ticker, runScheduledTasks, started beside the
// topic loop timer (RunSweeper), claims the due schedule tasks of every
// workspace and of the instance with one statement that also moves their
// next due time on (store ClaimDueTasks), so two hub instances never run
// one due time twice and a missed tick runs once, never as a burst. Each
// claimed task then runs through runTask (scheduled_task_run.go).
//
// The two seams every task write goes through (plan 2.4 N4 f) live here
// too: validateTaskSave, the validators run before a save (S3 seeds the
// scope, action and interval checks; S12b adds the cron floor walk), and
// afterTaskWrite, the hooks run after a create, an update or a delete (S4
// registers its "has event tasks" refresh). The routes (S7, S6) call both;
// each row registers from its own file. The tick also ends the agent runs
// that waited past tasks.agent_run_timeout_min (row S5).

// scheduledTaskEvery is the runner's tick (the gcalSyncEvery shape).
const scheduledTaskEvery = 60 * time.Second

// scheduledTaskBatch bounds how many due tasks one tick claims.
const scheduledTaskBatch = 100

// scheduledTaskHorizon bounds the days clockNextDue walks.
const scheduledTaskHorizon = 400

// cronFloorHorizon is how far the save's cron floor walk looks (4.2.1).
const cronFloorHorizon = 366 * 24 * time.Hour

// taskStore is the store's scheduled tasks, nil when it has none.
func (s *Server) taskStore() store.ScheduledTaskStore {
	ts, _ := s.o.Store.(store.ScheduledTaskStore)
	return ts
}

// runScheduledTasks runs the due tasks every scheduledTaskEvery until ctx
// ends (8.2, the runGcalSync pattern).
func (s *Server) runScheduledTasks(ctx context.Context) {
	t := time.NewTicker(scheduledTaskEvery)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			s.ScheduledTaskTickOnce(ctx)
		}
	}
}

// ScheduledTaskTickOnce claims the due schedule tasks and runs each once
// for its due time; it answers how many it claimed. The claim computes each
// task's next due time from now, so a task whose due times were missed
// while no hub ran runs once (4.2 "Missed runs").
func (s *Server) ScheduledTaskTickOnce(ctx context.Context) int {
	ts := s.taskStore()
	if ts == nil {
		return 0
	}
	now := s.o.Now().UTC()
	s.taskAgentTimeouts(ctx, now) // row S5: agent runs with no answer in time end no_answer
	due, err := ts.ClaimDueTasks(ctx, now, func(t store.ScheduledTask) time.Time { return taskNextDue(t, now) }, scheduledTaskBatch)
	if err != nil {
		if !stopped(ctx, &s.o.Log, "scheduled task: claim", "", "", err) { // SPL-8721
			s.o.Log.Warn().Err(err).Msg("scheduled task: claim")
		}
		return 0
	}
	for _, t := range due {
		cause := t.NextDueAt.UTC().Format(time.RFC3339)
		for _, tenant := range s.taskTenants(ctx, t) {
			s.runTask(ctx, t, tenant, cause, nil, nil)
		}
		if t.TriggerKind == "once" {
			s.pauseTask(ctx, t, "done")
		}
	}
	return len(due)
}

// taskTenants are the workspaces one run of t covers: its own, or for an
// instance task the listed ones (D4). An instance task that lists none runs
// in every live workspace (row S6): the store's workspace list, suspended
// and archived ones left out; a store with no list runs it nowhere.
func (s *Server) taskTenants(ctx context.Context, t store.ScheduledTask) []string {
	if t.TenantID != "" {
		return []string{t.TenantID}
	}
	if len(t.InstanceTenants) > 0 {
		return t.InstanceTenants
	}
	ws, ok := s.o.Store.(store.OperatorWorkspaces)
	if !ok {
		return nil
	}
	list, err := ws.ListWorkspaces(ctx)
	if err != nil {
		s.o.Log.Warn().Err(err).Str("task", t.TaskID).Msg("scheduled task: the workspaces of an instance task")
		return nil
	}
	var out []string
	for _, w := range list {
		if w.SuspendedAt.IsZero() && w.ArchivedAt.IsZero() {
			out = append(out, w.ID)
		}
	}
	return out
}

// pauseTask pauses t with reason (4.4); a failure is logged, the run stands.
func (s *Server) pauseTask(ctx context.Context, t store.ScheduledTask, reason string) {
	ts := s.taskStore()
	if ts == nil {
		return
	}
	err := ts.SetTaskState(ctx, t.TenantID, t.TaskID, store.TaskPaused, reason, s.o.Now().UTC())
	if err != nil {
		if !errors.Is(err, store.ErrNotFound) {
			s.o.Log.Warn().Err(err).Str("task", t.TaskID).Str("reason", reason).Msg("scheduled task: pause")
		}
		return
	}
	s.afterTaskWrite(ctx, t.TenantID)
}

// taskNextDue is t's first due time strictly after after, in t's zone (4.2):
// zero for an event task and a once task whose time has passed. A cron
// task's is taskcron.Next in its zone (row S12b), with the DST rule of 4.2.
func taskNextDue(t store.ScheduledTask, after time.Time) time.Time {
	sp := t.Trigger
	switch t.TriggerKind {
	case "once":
		if sp.At.After(after) {
			return sp.At.UTC()
		}
		return time.Time{}
	case "every_n_minutes":
		return after.Add(time.Duration(sp.IntervalMin) * time.Minute).UTC().Truncate(time.Second)
	case "daily", "weekly", "monthly":
		return clockNextDue(t, after)
	case "cron":
		return cronNextDue(t, after)
	}
	return time.Time{}
}

// cronNextDue is the first fire time of t's cron expression strictly after
// after, in t's zone; zero when it does not parse or never fires.
func cronNextDue(t store.ScheduledTask, after time.Time) time.Time {
	sch, err := taskcron.Parse(t.Trigger.Cron)
	loc, lerr := time.LoadLocation(taskZone(t.TZ))
	if err != nil || lerr != nil {
		return time.Time{}
	}
	return sch.Next(after, loc).UTC()
}

// clockNextDue walks the local days from after's and answers the first
// day the trigger names whose at_time is after after.
func clockNextDue(t store.ScheduledTask, after time.Time) time.Time {
	loc, err := time.LoadLocation(taskZone(t.TZ))
	hm, perr := time.Parse("15:04", t.Trigger.AtTime)
	if err != nil || perr != nil {
		return time.Time{}
	}
	local := after.In(loc)
	for i := range scheduledTaskHorizon {
		day := time.Date(local.Year(), local.Month(), local.Day()+i, 12, 0, 0, 0, loc)
		if !taskDayMatches(t, day) {
			continue
		}
		if at := localClock(day, hm.Hour(), hm.Minute(), loc); at.After(after) {
			return at.UTC()
		}
	}
	return time.Time{}
}

// taskZone is tz as stored ("" is UTC).
func taskZone(tz string) string {
	if tz == "" {
		return "UTC"
	}
	return tz
}

// taskDayMatches reports whether day is one the trigger fires on.
func taskDayMatches(t store.ScheduledTask, day time.Time) bool {
	switch t.TriggerKind {
	case "weekly":
		iso := (int(day.Weekday())+6)%7 + 1 // 1..7 = Mon..Sun
		return slices.Contains(t.Trigger.Weekdays, iso)
	case "monthly":
		if t.Trigger.MonthDay == 0 {
			return day.AddDate(0, 0, 1).Month() != day.Month() // the last day
		}
		return day.Day() == t.Trigger.MonthDay
	}
	return true
}

// localClock is hh:mm on day's date in loc, with the DST rule of 4.2: a
// time that does not exist (the clocks jump over it) is the first minute
// after the jump; a time that occurs twice is its first occurrence, and the
// next due time is strictly after it, so it runs once.
func localClock(day time.Time, hh, mm int, loc *time.Location) time.Time {
	at := time.Date(day.Year(), day.Month(), day.Day(), hh, mm, 0, 0, loc)
	if at.Hour() != hh || at.Minute() != mm {
		start, _ := at.ZoneBounds() // the gap: at sits past the jump, in the new zone
		return start
	}
	if earlier := at.Add(-time.Hour); earlier.Hour() == hh && earlier.Minute() == mm {
		return earlier
	}
	return at
}

// ---- the two seams (plan 2.4 N4 f) -------------------------------------------

// taskSaveError is a save a validator refused: it names the field and the
// reason (spec 9.1.5 `400 bad_task`) and is store.ErrBadTask.
type taskSaveError struct{ Field, Reason string }

func (e *taskSaveError) Error() string {
	return fmt.Sprintf("%s: %s: %s", store.ErrBadTask, e.Field, e.Reason)
}

func (e *taskSaveError) Unwrap() error { return store.ErrBadTask }

// badTask is a taskSaveError.
func badTask(field, reason string) error { return &taskSaveError{Field: field, Reason: reason} }

// taskSaveValidator checks one aspect of a task before it is saved.
type taskSaveValidator func(ctx context.Context, s *Server, t store.ScheduledTask, lim taskLimits) error

// taskSaveValidators run in order before every task save; a row adds its
// own from its own file (an init func), never by editing this list.
var taskSaveValidators = []taskSaveValidator{validateTaskScope, validateTaskAction, validateTaskTrigger}

// taskWriteHooks run after every task create, update and delete; a row
// adds its own from its own file.
var taskWriteHooks []func(ctx context.Context, s *Server, tenant string)

// validateTaskSave runs every validator against t with the effective
// limits of t's workspace (the instance's for an instance task); the first
// refusal is the answer, a *taskSaveError (errors.Is store.ErrBadTask).
func (s *Server) validateTaskSave(ctx context.Context, t store.ScheduledTask) error {
	lim, err := s.taskEffective(ctx, t.TenantID)
	if err != nil {
		return err
	}
	for _, v := range taskSaveValidators {
		if err := v(ctx, s, t, lim); err != nil {
			return err
		}
	}
	return nil
}

// afterTaskWrite runs every write hook for tenant ("" = the instance).
func (s *Server) afterTaskWrite(ctx context.Context, tenant string) {
	for _, h := range taskWriteHooks {
		h(ctx, s, tenant)
	}
}

// validateTaskScope: the query parses as a search of the task's object
// type (4.1: what the grammar refuses, and an operator that does not apply
// to the type); an issue task reads all channels only.
func validateTaskScope(_ context.Context, s *Server, t store.ScheduledTask, _ taskLimits) error {
	if _, err := taskQuery(t, s.o.Now()); err != nil {
		var pe *search.Error
		if errors.As(err, &pe) {
			return badTask("scope_query", pe.Detail)
		}
		return badTask("scope_query", err.Error())
	}
	if t.ScopeObject == "issue" && len(t.ScopeWhere) > 0 {
		return badTask("scope_where", "an issue task reads every channel")
	}
	return nil
}

// validateTaskAction: the action is built (taskActions), allowed by the
// limits and applies to the task's object, and notify's mention_assignee
// is not set on a channel task (4.3, D22).
func validateTaskAction(_ context.Context, _ *Server, t store.ScheduledTask, lim taskLimits) error {
	a, ok := taskActions[t.ActionKind]
	switch {
	case !ok:
		return badTask("action_kind", "no such action")
	case !lim.Actions[t.ActionKind]:
		return badTask("action_kind", "switched off")
	case t.ActionKind == "notify" && t.Action.MentionAssignee && t.ScopeObject == "channel":
		return badTask("mention_assignee", "a channel has no assignee")
	case !slices.Contains(a.objects, t.ScopeObject):
		return badTask("action_kind", t.ActionKind+" does not apply to "+t.ScopeObject)
	}
	return nil
}

// validateTaskTrigger: every_n_minutes is at least the floor (4.2); a
// cron expression parses and passes the floor walk (4.2.1).
func validateTaskTrigger(_ context.Context, s *Server, t store.ScheduledTask, lim taskLimits) error {
	switch t.TriggerKind {
	case "every_n_minutes":
		if t.Trigger.IntervalMin < lim.MinIntervalMin {
			return badTask("interval_min", fmt.Sprintf("at least %d minutes", lim.MinIntervalMin))
		}
	case "cron":
		if reason := cronFloorWalk(t, s.o.Now(), lim.MinIntervalMin); reason != "" {
			return badTask("cron", reason)
		}
	}
	return nil
}

// cronFloorWalk answers why t's cron expression is refused at save, or ""
// (4.2.1): taskcron's "fields", "range" or "syntax"; "never" when it has no
// fire time in the next 366 days from now in t's zone; "floor" when two
// consecutive fire times in that walk are closer than floorMin minutes.
func cronFloorWalk(t store.ScheduledTask, now time.Time, floorMin int) string {
	sch, err := taskcron.Parse(t.Trigger.Cron)
	if err != nil {
		var ce taskcron.ErrCron
		if errors.As(err, &ce) {
			return ce.Reason
		}
		return taskcron.ReasonSyntax
	}
	loc, err := time.LoadLocation(taskZone(t.TZ))
	if err != nil {
		return "tz"
	}
	gap, ok := sch.MinGap(now, loc, cronFloorHorizon)
	switch {
	case !ok:
		return "never"
	case gap < time.Duration(floorMin)*time.Minute:
		return "floor"
	}
	return ""
}

// ---- the 30-day delete chore (4.4) -------------------------------------------

// taskPurgeAfter is how long a deleted task and its runs are kept (4.4).
const taskPurgeAfter = 30 * 24 * time.Hour

// taskPurger is the store's purge of deleted tasks: every task deleted
// before before, with its runs. Optional: a store without it keeps them.
type taskPurger interface {
	PurgeDeletedTasks(ctx context.Context, before time.Time) (int, error)
}

// SweepScheduledTasks removes the tasks deleted more than 30 days ago and
// their runs (RunSweeper's chore); it answers how many it removed.
func (s *Server) SweepScheduledTasks(ctx context.Context) int {
	p, ok := s.o.Store.(taskPurger)
	if !ok {
		return 0
	}
	n, err := p.PurgeDeletedTasks(ctx, s.o.Now().UTC().Add(-taskPurgeAfter))
	if err != nil {
		s.o.Log.Error().Err(err).Msg("scheduled task: purge")
		return 0
	}
	if n > 0 {
		s.o.Log.Info().Int("purged", n).Msg("scheduled task: purge")
	}
	return n
}
