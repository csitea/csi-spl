package store

import (
	"errors"
	"testing"
	"time"
)

// Spec 187 row S5 (SPL-7446): the store half of an agent run, on Memory
// and, with SPOOL_TEST_PG_DSN, on Postgres with the same assertions.

// TestTaskAgentRuns: a dispatched run stays running with its counts and
// agent and no end; the timeout read finds it once it is old enough; of
// two closers one writes; the token sum counts the run's level only.
func TestTaskAgentRuns(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newTaskFix(t, s)
			ar := s.(TaskAgentRuns)
			task := f.create(f.task())
			start := func(cause, level string, at time.Time) string {
				t.Helper()
				r := TaskRun{TenantID: f.tn, TaskID: task.TaskID, Cause: cause, Level: level, StartedAt: at}
				if ok, err := f.ts.StartRun(f.ctx, r); !ok || err != nil {
					t.Fatalf("start %s: %v %v", cause, ok, err)
				}
				return TaskRunID(task.TaskID, cause)
			}
			id := start("a", TaskLevelWorkspace, f.t0)
			if err := ar.RunDispatched(f.ctx, TaskRun{TenantID: f.tn, RunID: id, Matched: 4, Acted: 4, AgentID: "c-007"}); err != nil {
				t.Fatal(err)
			}
			if err := ar.RunDispatched(f.ctx, TaskRun{TenantID: f.tn, RunID: id, Matched: 1}); !errors.Is(err, ErrBadTask) {
				t.Fatalf("dispatch with no agent: %v, want ErrBadTask", err)
			}
			mine := func(before time.Time) []TaskRun {
				t.Helper()
				all, err := ar.RunningAgentRuns(f.ctx, before, 1000)
				if err != nil {
					t.Fatal(err)
				}
				var out []TaskRun
				for _, r := range all {
					if r.TenantID == f.tn {
						out = append(out, r)
					}
				}
				return out
			}
			if got := mine(f.t0); len(got) != 0 {
				t.Fatalf("a run not yet old enough is listed: %+v", got)
			}
			got := mine(f.t0.Add(time.Second))
			if len(got) != 1 || got[0].RunID != id || got[0].Outcome != "running" || got[0].Matched != 4 ||
				got[0].AgentID != "c-007" || !got[0].EndedAt.IsZero() {
				t.Fatalf("running agent runs %+v", got)
			}
			start("fixed", TaskLevelWorkspace, f.t0) // no agent: never listed
			if n := len(mine(f.t0.Add(time.Hour))); n != 1 {
				t.Fatalf("listed %d runs, want the agent run only", n)
			}
			if _, err := ar.CloseAgentRun(f.ctx, TaskRun{TenantID: f.tn, RunID: id, Outcome: "running"}); !errors.Is(err, ErrBadTask) {
				t.Fatalf("close as running: %v", err)
			}
			done := TaskRun{TenantID: f.tn, RunID: id, Outcome: "ok", Matched: 4, Acted: 4, AgentID: "c-007", Tokens: 1200, EndedAt: f.t0.Add(time.Minute)}
			if ok, err := ar.CloseAgentRun(f.ctx, done); !ok || err != nil {
				t.Fatalf("first close: %v %v", ok, err)
			}
			late := done
			late.Outcome, late.Error, late.Tokens = "failed", "no_answer", 0
			if ok, err := ar.CloseAgentRun(f.ctx, late); ok || err != nil {
				t.Fatalf("second close: %v %v, want false, nil", ok, err)
			}
			if err := ar.RunDispatched(f.ctx, TaskRun{TenantID: f.tn, RunID: id, AgentID: "c-007"}); !errors.Is(err, ErrNotFound) {
				t.Fatalf("dispatch of a closed run: %v, want ErrNotFound", err)
			}
			if n := len(mine(f.t0.Add(time.Hour))); n != 0 {
				t.Fatalf("a closed run is still listed")
			}
			runs, _ := f.ts.ListRuns(f.ctx, f.tn, task.TaskID, 10)
			for _, r := range runs {
				if r.RunID == id && (r.Outcome != "ok" || r.Tokens != 1200) {
					t.Fatalf("closed run %+v", r)
				}
			}
			inst := start("i", TaskLevelInstance, f.t0)
			ar.RunDispatched(f.ctx, TaskRun{TenantID: f.tn, RunID: inst, AgentID: "c-008"})                            //nolint:errcheck
			ar.CloseAgentRun(f.ctx, TaskRun{TenantID: f.tn, RunID: inst, Outcome: "ok", AgentID: "c-008", Tokens: 50}) //nolint:errcheck
			if n, err := ar.TaskTokensSince(f.ctx, f.tn, TaskLevelWorkspace, f.t0); err != nil || n != 1200 {
				t.Fatalf("workspace tokens %d %v, want 1200", n, err)
			}
			if n, _ := ar.TaskTokensSince(f.ctx, f.tn, TaskLevelWorkspace, f.t0.Add(time.Second)); n != 0 {
				t.Fatalf("tokens from a later start %d, want 0", n)
			}
			if n, err := ar.TaskTokensSince(f.ctx, "", TaskLevelInstance, f.t0); err != nil || n < 50 {
				t.Fatalf("instance tokens %d %v", n, err)
			}
			if _, err := ar.TaskTokensSince(f.ctx, "", TaskLevelWorkspace, f.t0); !errors.Is(err, ErrNoTenant) {
				t.Fatalf("workspace sum with no workspace: %v", err)
			}
		})
	}
}
