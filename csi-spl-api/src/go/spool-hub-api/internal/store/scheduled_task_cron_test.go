package store

import (
	"errors"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/taskcron"
)

// TestScheduledTaskCron (spec 187 4.2.1, row S12b): a cron task whose
// expression taskcron.Parse reads saves and reads back on both stores; one
// it refuses is ErrBadTask naming the reason ("fields", "range",
// "syntax") and is never stored. The floor and never-fires checks are the
// hub's save validator (internal/hub/scheduled_task_cron_test.go).
func TestScheduledTaskCron(t *testing.T) {
	if TaskCronMax != taskcron.MaxLen {
		t.Fatalf("TaskCronMax %d, taskcron.MaxLen %d: rdb's limit and the parser's differ", TaskCronMax, taskcron.MaxLen)
	}
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newTaskFix(t, s)
			cron := func(expr string) ScheduledTask {
				x := f.task()
				x.TriggerKind, x.Trigger = "cron", TaskTriggerSpec{Cron: expr}
				return x
			}
			got := f.create(cron("*/15 * * * *"))
			back, err := f.ts.GetTask(f.ctx, f.tn, got.TaskID)
			if err != nil || back.TriggerKind != "cron" || back.Trigger.Cron != "*/15 * * * *" {
				t.Fatalf("read back %+v, %v", back, err)
			}
			for expr, reason := range map[string]string{
				"0 */15 * * * *":                       "fields",
				"0 9 * *":                              "fields",
				"60 * * * *":                           "range",
				"0 9 * * MON":                          "syntax",
				"@hourly":                              "syntax",
				"0  9 * * *":                           "syntax",
				strings.Repeat("1,", 32) + "1 * * * *": "syntax",
			} {
				_, err := f.ts.CreateTask(f.ctx, cron(expr))
				if !errors.Is(err, ErrBadTask) || !strings.HasSuffix(err.Error(), "cron: "+reason) {
					t.Errorf("%q: %v, want ErrBadTask cron: %s", expr, err, reason)
				}
			}
			if ls, _ := f.ts.ListTasks(f.ctx, f.tn); len(ls) != 1 {
				t.Fatalf("%d tasks stored, want only the */15 one", len(ls))
			}
		})
	}
}
