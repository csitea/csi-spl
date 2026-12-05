package hub

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 187 4.2.1, row S12b (SPL-7343): a cron task's next due time is
// taskcron.Next in its zone, and the save refuses an expression under the
// floor or one that never fires.

// The done test of row S12: `*/30 8-18 * * 1-5` in Europe/Helsinki gives
// the right next times across both DST changes of 2026 (29 March,
// 25 October).
func TestScheduledTaskCronNextDueAcrossDST(t *testing.T) {
	at := func(s string) time.Time {
		v, err := time.Parse(time.RFC3339, s)
		if err != nil {
			t.Fatal(err)
		}
		return v
	}
	mk := func(expr, tz string) store.ScheduledTask {
		return store.ScheduledTask{TriggerKind: "cron", Trigger: store.TaskTriggerSpec{Cron: expr}, TZ: tz}
	}
	office := mk("*/30 8-18 * * 1-5", "Europe/Helsinki")
	cases := []struct {
		name  string
		t     store.ScheduledTask
		after string
		want  string
	}{
		{"Friday 18:00 EET -> 18:30", office, "2026-03-27T16:00:00Z", "2026-03-27T16:30:00Z"},
		{"Friday 18:30 EET -> Monday 08:00 EEST", office, "2026-03-27T16:30:00Z", "2026-03-30T05:00:00Z"},
		{"Monday 08:00 EEST -> 08:30", office, "2026-03-30T05:00:00Z", "2026-03-30T05:30:00Z"},
		{"Friday 08:10 EEST -> 08:30", office, "2026-10-23T05:10:00Z", "2026-10-23T05:30:00Z"},
		{"Friday 18:30 EEST -> Monday 08:00 EET", office, "2026-10-23T15:30:00Z", "2026-10-26T06:00:00Z"},
		{"the skipped 03:30 runs at 04:00", mk("30 3 * * *", "Europe/Helsinki"), "2026-03-28T23:00:00Z", "2026-03-29T01:00:00Z"},
		{"the repeated 03:30 runs once", mk("30 3 * * *", "Europe/Helsinki"), "2026-10-25T00:30:00Z", "2026-10-26T01:30:00Z"},
		{"no zone is UTC", mk("0 12 * * *", ""), "2026-01-01T12:00:00Z", "2026-01-02T12:00:00Z"},
		{"unparsable", mk("@hourly", ""), "2026-01-01T12:00:00Z", ""},
		{"never fires", mk("0 0 30 2 *", ""), "2026-01-01T12:00:00Z", ""},
	}
	for _, c := range cases {
		got := taskNextDue(c.t, at(c.after))
		want := time.Time{}
		if c.want != "" {
			want = at(c.want)
		}
		if !got.Equal(want) {
			t.Errorf("%s: next after %s = %s, want %s", c.name, c.after, got.Format(time.RFC3339), want.Format(time.RFC3339))
		}
	}
}

// The save of a cron task (4.2.1): `*/15 * * * *` passes the 15-minute
// floor; `*/5 * * * *` and `0,10 * * * *` are refused `floor`, `0 0 30 2 *`
// `never`, `MON` and `@hourly` `syntax`, 6 fields `fields`, minute 60
// `range`, each on the field `cron`. Red control: drop the floor walk
// (cronFloorWalk's MinGap) and the `*/5 * * * *` case saves.
func TestScheduledTaskCronSave(t *testing.T) {
	r := newTaskRig(t)
	base := store.ScheduledTask{TenantID: r.tid, ScopeObject: "topic", TriggerKind: "cron", ActionKind: "archive"}
	cases := []struct{ expr, tz, reason string }{
		{"*/15 * * * *", "", ""},
		{"*/30 8-18 * * 1-5", "Europe/Helsinki", ""},
		{"0 9 * * 1", "Europe/Helsinki", ""},
		{"*/5 * * * *", "", "floor"},
		{"0,10 * * * *", "", "floor"},
		{"0 0 30 2 *", "", "never"},
		{"0 9 * * MON", "", "syntax"},
		{"@hourly", "", "syntax"},
		{"0 */15 * * * *", "", "fields"},
		{"60 * * * *", "", "range"},
	}
	for _, c := range cases {
		tk := base
		tk.Trigger, tk.TZ = store.TaskTriggerSpec{Cron: c.expr}, c.tz
		err := r.s.validateTaskSave(context.Background(), tk)
		var se *taskSaveError
		switch {
		case c.reason == "" && err != nil:
			t.Errorf("%q: %v, want saved", c.expr, err)
		case c.reason != "" && (!errors.Is(err, store.ErrBadTask) || !errors.As(err, &se) || se.Field != "cron" || se.Reason != c.reason):
			t.Errorf("%q: %v, want ErrBadTask cron %s", c.expr, err, c.reason)
		}
	}
}
