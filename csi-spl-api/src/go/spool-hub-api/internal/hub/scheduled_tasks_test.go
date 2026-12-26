package hub

import (
	"context"
	"crypto/ed25519"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Spec 187 row S3 (SPL-6784): the runner, the fixed actions and the run
// cap, over store.Memory (S1's ScheduledTaskStore). The cells of the
// build table (9, row S3) each have a test below.
//
// RED CONTROL (D17 at run, 4.5): in scheduled_task_run.go taskAct, drop
// the `if !rc.actor.owns(*o)` block, and TestScheduledTaskMemberActsOnlyOnOwn
// fails: the member's task archives HUM-3's topic.

// taskRig: workspace t1 with HUM-1 (admin), HUM-2 and HUM-3 (developers),
// the private channel #ops (all three are members), #dev and a fixed clock.
type taskRig struct {
	s   *Server
	st  store.Store
	ts  store.ScheduledTaskStore
	tid string
	now atomic.Pointer[time.Time]
	n   int
}

// taskTestStore is store.Memory, or with SPOOL_TEST_PG_DSN the migrated
// Postgres store (PRE_PUSH_TIER=full), as hub_helpers_test.go newStore.
func taskTestStore(t *testing.T) store.Store {
	t.Helper()
	dsn := os.Getenv("SPOOL_TEST_PG_DSN")
	if dsn == "" {
		return store.NewMemory()
	}
	ctx := context.Background()
	pg, err := store.OpenPostgres(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	dir := os.Getenv("SPOOL_TEST_SQL_DIR")
	if dir == "" {
		dir = filepath.Join("..", "..", "..", "..", "..", "..", "csi-spl-rdb", "src", "sql", "postgres", "spool-hub")
	}
	if _, err := store.Migrate(ctx, pg.Pool(), dir); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pg.Close)
	return pg
}

func newTaskRig(t *testing.T) *taskRig {
	t.Helper()
	ctx := context.Background()
	st := taskTestStore(t)
	ts, ok := st.(store.ScheduledTaskStore)
	if !ok {
		t.Fatal("the store keeps no scheduled tasks")
	}
	r := &taskRig{st: st, ts: ts, tid: "s3" + uid.Hex(5)}           // one workspace per test: Postgres is shared
	start := time.Now().UTC().Truncate(time.Minute).Add(-time.Hour) // the fixtureAt() shape: a retention write needs a live clock
	r.now.Store(&start)
	_, key, _ := ed25519.GenerateKey(nil)
	s, err := New(Options{Store: r.st, Blob: blob.Dir{Root: t.TempDir()}, TenantHostPattern: "{tenant}.example.test",
		Log: zerolog.Nop(), WUIKey: key, RetentionChannels: 30 * 24 * time.Hour, Now: func() time.Time { return *r.now.Load() },
		Authorizer: fakeAuthz{"HUM-1": rbac.Admin, "HUM-2": rbac.Developer, "HUM-3": rbac.Developer}})
	if err != nil {
		t.Fatal(err)
	}
	r.s = s
	pub, _, _ := ed25519.GenerateKey(nil)
	if err := r.st.CreateTenant(ctx, store.Tenant{ID: r.tid, RootPubKey: pub}); err != nil {
		t.Fatal(err)
	}
	for _, ch := range []string{"ops", "dev", "old"} {
		if err := r.st.CreateChannel(ctx, store.Channel{TenantID: r.tid, ChannelID: ch, Name: ch, CreatedBy: "HUM-1", CreatedAt: start}); err != nil {
			t.Fatal(err)
		}
		if err := r.st.(store.ChannelHumans).AddChannelHumans(ctx, r.tid, ch, []string{"HUM-1", "HUM-2", "HUM-3"}, "HUM-1", start); err != nil {
			t.Fatal(err)
		}
	}
	return r
}

func (r *taskRig) clock() time.Time { return *r.now.Load() }

func (r *taskRig) advance(d time.Duration) {
	n := r.clock().Add(d)
	r.now.Store(&n)
}

// post stores one member post in channel and answers its msg id; a post
// with task "" opens a new topic (its card) and the id is also the task id.
func (r *taskRig) post(t *testing.T, channel, task, from, body string) string {
	t.Helper()
	r.n++
	id := uid.FromSeed(fmt.Sprintf("task-rig:%d", r.n))
	parent := 0
	if task == "" {
		task, parent = id, 1
	}
	ts := r.clock().Add(time.Duration(r.n) * time.Second).UTC().Truncate(time.Second)
	m := &msg.Message{V: 1, MsgID: id, TaskID: task, TS: ts.Format(time.RFC3339), From: from, To: BroadcastID,
		Kind: "note", Body: body, Files: []msg.Attachment{}}
	env, err := wire.NewEnvelopeIn(r.s.o.WUIKey, WUIBox, WUIBox, channel, "", m)
	if err != nil {
		t.Fatal(err)
	}
	canon, _ := env.Marshal()
	row := store.Message{TenantID: r.tid, MsgID: id, TaskID: task, TS: ts, FromBox: WUIBox, FromID: from,
		ToBox: WUIBox, ToID: BroadcastID, Kind: "note", Body: body, Files: []byte("[]"), Msg: env.Msg, EnvSig: env.Sig,
		Env: canon, Channel: channel, ReceivedAt: ts, ExpiresAt: ts.Add(24 * time.Hour), IsParent: parent}
	if _, err := r.st.InsertMessage(context.Background(), row); err != nil {
		t.Fatal(err)
	}
	return id
}

// task saves a workspace task due now with the given scope and action.
func (r *taskRig) task(t *testing.T, owner, object string, where []string, query, action string, spec store.TaskActionSpec) store.ScheduledTask {
	t.Helper()
	tk := store.ScheduledTask{TenantID: r.tid, Level: store.TaskLevelWorkspace, Name: "task " + action, OwnerID: owner,
		ScopeObject: object, ScopeWhere: where, ScopeQuery: query, TriggerKind: "every_n_minutes",
		Trigger: store.TaskTriggerSpec{IntervalMin: 15}, ActionKind: action, Action: spec, CreatedBy: owner,
		CreatedAt: r.clock(), NextDueAt: r.clock()}
	if err := r.s.validateTaskSave(context.Background(), tk); err != nil {
		t.Fatalf("validateTaskSave: %v", err)
	}
	out, err := r.ts.CreateTask(context.Background(), tk)
	if err != nil {
		t.Fatal(err)
	}
	return out
}

// run runs tk once for a fresh cause.
func (r *taskRig) run(tk store.ScheduledTask) store.TaskRun {
	r.n++
	return r.s.runTask(context.Background(), tk, r.tid, fmt.Sprintf("cause-%d", r.n), nil, nil)
}

// card is the stored card state of msgID.
func (r *taskRig) card(t *testing.T, msgID string) (store.EditableMessage, store.CardState) {
	t.Helper()
	m, err := r.st.GetEditable(context.Background(), r.tid, msgID, r.clock())
	if err != nil {
		t.Fatal(err)
	}
	st, err := r.st.CardState(context.Background(), r.tid, msgID, r.clock())
	if err != nil {
		t.Fatal(err)
	}
	return m, st
}

// replies are the rows of tk's topic in #scheduled-runs, oldest first.
func (r *taskRig) replies(t *testing.T, tk store.ScheduledTask) []store.EditableMessage {
	t.Helper()
	rows, err := r.st.ViewTopic(context.Background(), r.tid, store.TopicMsgQuery{TaskID: taskRunsTopic(tk.TaskID), Limit: 100, Now: r.clock()})
	if err != nil {
		t.Fatal(err)
	}
	out := make([]store.EditableMessage, len(rows))
	for i, v := range rows {
		out[i], _ = r.card(t, v.MsgID)
	}
	return out
}

// reply is the row msgID of tk's topic.
func (r *taskRig) reply(t *testing.T, tk store.ScheduledTask, msgID string) store.EditableMessage {
	t.Helper()
	for _, m := range r.replies(t, tk) {
		if m.MsgID == msgID {
			return m
		}
	}
	t.Fatalf("no row %s in the task's topic", msgID)
	return store.EditableMessage{}
}

// issue files one issue as reporter, assigned to assignee.
func (r *taskRig) issue(t *testing.T, reporter, assignee, title string) store.Issue {
	t.Helper()
	is := r.st.(store.Issues)
	i, err := is.CreateIssue(context.Background(), store.Issue{TenantID: r.tid, Title: title, Status: "todo",
		Priority: 3, Assignee: assignee, CreatedBy: reporter, Level: 2, TaskID: uid.New(), Discussions: []string{uid.New()}}, r.clock())
	if err != nil {
		t.Fatal(err)
	}
	return i
}

// Each schedule kind's next local time, across both DST changes of
// Europe/Helsinki in 2026 (spring 03-29 03:00 -> 04:00, autumn 10-25
// 04:00 -> 03:00). A time the spring jump skips runs at the first minute
// after it; one the autumn fold repeats runs once.
func TestScheduledTaskNextDueAcrossDST(t *testing.T) {
	at := func(s string) time.Time {
		v, err := time.Parse(time.RFC3339, s)
		if err != nil {
			t.Fatal(err)
		}
		return v
	}
	mk := func(kind string, sp store.TaskTriggerSpec) store.ScheduledTask {
		return store.ScheduledTask{TriggerKind: kind, Trigger: sp, TZ: "Europe/Helsinki"}
	}
	daily := func(hm string) store.ScheduledTask { return mk("daily", store.TaskTriggerSpec{AtTime: hm}) }
	cases := []struct {
		name  string
		t     store.ScheduledTask
		after string
		want  string
	}{
		{"daily, the offset changes", daily("09:00"), "2026-03-28T08:00:00Z", "2026-03-29T06:00:00Z"},
		{"daily, the skipped 03:30 runs at 04:00", daily("03:30"), "2026-03-28T23:00:00Z", "2026-03-29T01:00:00Z"},
		{"daily, the repeated 03:30: first", daily("03:30"), "2026-10-24T22:00:00Z", "2026-10-25T00:30:00Z"},
		{"daily, the repeated 03:30: once", daily("03:30"), "2026-10-25T00:30:00Z", "2026-10-26T01:30:00Z"},
		{"weekly Monday", mk("weekly", store.TaskTriggerSpec{AtTime: "09:00", Weekdays: []int{1}}), "2026-03-28T12:00:00Z", "2026-03-30T06:00:00Z"},
		{"weekly Mon+Sun", mk("weekly", store.TaskTriggerSpec{AtTime: "09:00", Weekdays: []int{1, 7}}), "2026-03-28T12:00:00Z", "2026-03-29T06:00:00Z"},
		{"monthly last day", mk("monthly", store.TaskTriggerSpec{AtTime: "09:00"}), "2026-02-10T00:00:00Z", "2026-02-28T07:00:00Z"},
		{"monthly 15th, past DST", mk("monthly", store.TaskTriggerSpec{AtTime: "09:00", MonthDay: 15}), "2026-03-20T00:00:00Z", "2026-04-15T06:00:00Z"},
		{"every 30 min", mk("every_n_minutes", store.TaskTriggerSpec{IntervalMin: 30}), "2026-03-29T00:45:00Z", "2026-03-29T01:15:00Z"},
		{"once, ahead", mk("once", store.TaskTriggerSpec{At: at("2026-03-29T01:00:00Z")}), "2026-03-28T00:00:00Z", "2026-03-29T01:00:00Z"},
		{"once, passed", mk("once", store.TaskTriggerSpec{At: at("2026-03-29T01:00:00Z")}), "2026-03-29T01:00:00Z", ""},
		{"event", mk("event", store.TaskTriggerSpec{On: "message_new"}), "2026-03-29T01:00:00Z", ""},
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

// A task missed for three hours runs once at the next tick, never as a
// burst, and its next due time is the interval from now.
func TestScheduledTaskMissedTickRunsOnce(t *testing.T) {
	r := newTaskRig(t)
	r.post(t, "ops", "", "HUM-1", "a topic")
	tk := r.task(t, "HUM-1", "topic", []string{"ops"}, "", "notify", store.TaskActionSpec{Mention: []string{"HUM-2"}})
	r.advance(3 * time.Hour)
	if n := r.s.ScheduledTaskTickOnce(context.Background()); n != 1 {
		t.Fatalf("first tick claimed %d, want 1", n)
	}
	if n := r.s.ScheduledTaskTickOnce(context.Background()); n != 0 {
		t.Fatalf("second tick claimed %d, want 0", n)
	}
	runs, _ := r.ts.ListRuns(context.Background(), r.tid, tk.TaskID, 0)
	if len(runs) != 1 || runs[0].Outcome != "ok" || runs[0].Cause != tk.NextDueAt.UTC().Format(time.RFC3339) {
		t.Fatalf("runs %+v, want one ok run for the missed due time", runs)
	}
	got, _ := r.ts.GetTask(context.Background(), r.tid, tk.TaskID)
	if want := r.clock().Add(15 * time.Minute); !got.NextDueAt.Equal(want) {
		t.Fatalf("next due %s, want %s", got.NextDueAt, want)
	}
}

// Spec 182 v0.15 (owner msg f7fdb13e): a scheduled task's archive pauses
// the topic's loops and keeps them, as the WUI's and a box's do. Control:
// drop pauseTopicLoops from taskArchiveCard and the loop stays on.
func TestScheduledTaskArchivePausesTopicLoops(t *testing.T) {
	ctx := context.Background()
	r := newTaskRig(t)
	topic := r.post(t, "ops", "", "HUM-1", "archive me")
	ls := r.st.(store.TopicLoopStore)
	l, err := ls.AddTopicLoop(ctx, r.tid, store.TopicLoop{TaskID: topic, Prompt: "status?", Triggers: []string{store.LoopEveryHour},
		SetBy: "HUM-1", SetAt: r.clock()})
	if err != nil {
		t.Fatal(err)
	}
	r.run(r.task(t, "HUM-1", "topic", []string{"ops"}, "archive", "archive", store.TaskActionSpec{}))
	if _, st := r.card(t, topic); st.ArchivedAt.IsZero() {
		t.Fatal("archive: the topic is not archived")
	}
	got, err := ls.TopicLoops(ctx, r.tid, topic)
	if err != nil || len(got) != 1 || got[0].LoopID != l.LoopID || got[0].State != store.TopicLoopPaused || got[0].Prompt != "status?" {
		t.Fatalf("loops after a task's archive: %+v %v, want the one loop paused", got, err)
	}
}

// Spec 179 5.2 row 9 (SPL-7183): a scheduled task's archive takes the
// topic's queued spawn asks out of the queue, as the WUI's archive does
// (taskArchiveCard shares archiveTopicAsks). An ask of another topic stays
// queued. RED CONTROL: drop archiveTopicAsks from taskArchiveCard and the
// archived topic's ask stays queued.
func TestScheduledTaskArchiveTakesAsksOutOfQueue(t *testing.T) {
	ctx := context.Background()
	r := newTaskRig(t)
	r.s.o.OperatorTenant = r.tid // the asks live in the operator workspace
	topic := r.post(t, "ops", "", "HUM-1", "archive me")
	other := r.post(t, "ops", "", "HUM-1", "keep me")
	queue := func(disc string) string {
		t.Helper()
		id, at := uid.New(), r.clock()
		if _, _, err := r.st.PutFleetAsk(ctx, r.tid, store.FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task",
			From: "c-002@box-b", Topic: disc, Discussion: disc, Summary: "ask of " + disc[:8]}, "box-b", at); err != nil {
			t.Fatal(err)
		}
		if _, err := r.st.UpdateFleetAsk(ctx, r.tid, store.AskUpdate{Fleet: "main", AskID: id, Op: store.AskQueue,
			By: "c-001@box-b", Placement: "claude:c002-lane-" + id[:8], Class: "feature", IssueKey: "SPL-1"}, "box-b", at); err != nil {
			t.Fatal(err)
		}
		return id
	}
	archived, kept := queue(topic), queue(other)
	r.run(r.task(t, "HUM-1", "topic", []string{"ops"}, "archive", "archive", store.TaskActionSpec{}))
	if _, st := r.card(t, topic); st.ArchivedAt.IsZero() {
		t.Fatal("archive: the topic is not archived")
	}
	as, err := r.st.ListFleetAsks(ctx, r.tid, "main", "orch", false, r.clock())
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]store.FleetAsk{}
	for _, a := range as {
		got[a.AskID] = a
	}
	if a := got[archived]; a.State != "paused" || a.Position != 0 {
		t.Fatalf("the archived topic's ask = (%s, pos %d), want (paused, pos 0)", a.State, a.Position)
	}
	if a := got[kept]; a.State != "queued" || a.Position != 1 {
		t.Fatalf("CONTROL: the live topic's ask = (%s, pos %d), want (queued, pos 1)", a.State, a.Position)
	}
}

// Each fixed action changes its object through its route's store path.
func TestScheduledTaskFixedActionsChangeTheirObjects(t *testing.T) {
	ctx := context.Background()
	r := newTaskRig(t)
	topic := r.post(t, "ops", "", "HUM-1", "archive me")
	r.run(r.task(t, "HUM-1", "topic", []string{"ops"}, "archive", "archive", store.TaskActionSpec{}))
	if _, st := r.card(t, topic); st.ArchivedAt.IsZero() {
		t.Fatal("archive: the topic is not archived")
	}

	moved := r.post(t, "ops", "", "HUM-1", "move me")
	r.run(r.task(t, "HUM-1", "message", []string{"ops"}, "move", "move", store.TaskActionSpec{Channel: "dev"}))
	if m, _ := r.card(t, moved); m.Channel != "dev" {
		t.Fatalf("move: the card is in #%s, want #dev", m.Channel)
	}

	prio := r.post(t, "ops", "", "HUM-1", "rank me")
	r.run(r.task(t, "HUM-1", "topic", []string{"ops"}, "rank", "set_priority", store.TaskActionSpec{Priority: 1}))
	if p, _ := r.st.(store.TopicPriorityStore).TopicPriorities(ctx, r.tid, []string{prio}); p[prio] != 1 {
		t.Fatalf("set_priority topic: %v, want 1", p)
	}

	if _, err := r.st.(store.Issues).CreateIssueLabel(ctx, store.IssueLabel{TenantID: r.tid, LabelID: "urgent", Name: "urgent", CreatedBy: "HUM-1"}, r.clock()); err != nil {
		t.Fatal(err)
	}
	i := r.issue(t, "HUM-1", "HUM-2", "fix the login")
	r.run(r.task(t, "HUM-1", "issue", nil, "login", "label", store.TaskActionSpec{Label: "urgent"}))
	r.run(r.task(t, "HUM-1", "issue", nil, "login", "set_priority", store.TaskActionSpec{Priority: 1}))
	got, err := r.st.(store.Issues).GetIssue(ctx, r.tid, i.Number)
	if err != nil || len(got.Labels) != 1 || got.Labels[0] != "urgent" || got.Priority != 1 {
		t.Fatalf("label + set_priority issue: %+v %v", got, err)
	}
	r.run(r.task(t, "HUM-1", "issue", nil, "login", "archive", store.TaskActionSpec{}))
	if got, err := r.st.(store.Issues).GetIssueAnyState(ctx, r.tid, i.Number); err != nil || !got.Archived {
		t.Fatalf("archive issue: %+v %v", got, err)
	}

	r.run(r.task(t, "HUM-1", "channel", []string{"old"}, "", "archive", store.TaskActionSpec{}))
	if _, err := r.st.Channel(ctx, r.tid, "old"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("archive channel: #old still answers (%v)", err)
	}
}

// D17: a member's task acts only on the member's own objects - a topic it
// started, a message it sent, an issue assigned to or reported by it - and
// lists the others as not done. RED CONTROL: see the file comment.
func TestScheduledTaskMemberActsOnlyOnOwn(t *testing.T) {
	ctx := context.Background()
	r := newTaskRig(t)
	mine := r.post(t, "ops", "", "HUM-2", "stale one")
	theirs := r.post(t, "ops", "", "HUM-3", "stale two")
	run := r.run(r.task(t, "HUM-2", "topic", []string{"ops"}, "stale", "archive", store.TaskActionSpec{}))
	if _, st := r.card(t, mine); st.ArchivedAt.IsZero() {
		t.Fatal("the member's own topic is not archived")
	}
	if _, st := r.card(t, theirs); !st.ArchivedAt.IsZero() {
		t.Fatal("the member's task archived HUM-3's topic (D17)")
	}
	if run.Outcome != "partial" || run.Acted != 1 || len(run.Failures) != 1 || run.Failures[0].Reason != "not_own" {
		t.Fatalf("run %+v, want partial, 1 acted, 1 not_own", run)
	}

	if _, err := r.st.(store.Issues).CreateIssueLabel(ctx, store.IssueLabel{TenantID: r.tid, LabelID: "later", Name: "later", CreatedBy: "HUM-1"}, r.clock()); err != nil {
		t.Fatal(err)
	}
	assigned := r.issue(t, "HUM-1", "HUM-2", "bug alpha")
	reported := r.issue(t, "HUM-2", "HUM-3", "bug beta")
	other := r.issue(t, "HUM-1", "HUM-3", "bug gamma")
	r.run(r.task(t, "HUM-2", "issue", nil, "bug", "label", store.TaskActionSpec{Label: "later"}))
	for _, c := range []struct {
		i    store.Issue
		want int
	}{{assigned, 1}, {reported, 1}, {other, 0}} {
		got, _ := r.st.(store.Issues).GetIssue(ctx, r.tid, c.i.Number)
		if len(got.Labels) != c.want {
			t.Fatalf("issue %q labels %v, want %d", c.i.Title, got.Labels, c.want)
		}
	}
}

// An owner who left the workspace skips the run and pauses the task.
func TestScheduledTaskOwnerLeftPauses(t *testing.T) {
	r := newTaskRig(t)
	r.post(t, "ops", "", "HUM-1", "a topic")
	tk := r.task(t, "HUM-1", "topic", []string{"ops"}, "", "notify", store.TaskActionSpec{Mention: []string{"HUM-1"}})
	tk.OwnerID = "HUM-9" // not a member
	run := r.run(tk)
	got, _ := r.ts.GetTask(context.Background(), r.tid, tk.TaskID)
	if run.Outcome != "skipped" || run.Error != "owner_left" || got.State != store.TaskPaused || got.PausedReason != "owner_left" {
		t.Fatalf("run %+v task %s/%s, want skipped owner_left and paused owner_left", run, got.State, got.PausedReason)
	}
	if len(r.replies(t, tk)) != 0 {
		t.Fatal("a skipped run posted")
	}
}

// 5 failed runs in a row pause the task `failing`; 4 do not.
func TestScheduledTaskFiveFailuresPause(t *testing.T) {
	r := newTaskRig(t)
	tk := r.task(t, "HUM-1", "channel", []string{"alerts"}, "", "archive", store.TaskActionSpec{}) // a default channel: channel_public
	for i := 1; i <= taskFailingAfter; i++ {
		run := r.run(tk)
		got, _ := r.ts.GetTask(context.Background(), r.tid, tk.TaskID)
		if run.Outcome != "failed" || got.FailStreak != i {
			t.Fatalf("run %d: %+v streak %d", i, run, got.FailStreak)
		}
		if paused := got.State == store.TaskPaused; paused != (i == taskFailingAfter) {
			t.Fatalf("after %d failures: state %s/%s", i, got.State, got.PausedReason)
		}
		if i == taskFailingAfter && got.PausedReason != "failing" {
			t.Fatalf("paused %q, want failing", got.PausedReason)
		}
	}
}

// Each run is one HUB-0 reply in the task's one topic in #scheduled-runs,
// opened by a card titled with the task's name; a second claim of a cause
// writes and posts nothing; a run that matches nothing posts nothing.
func TestScheduledTaskReplyInItsOneTopic(t *testing.T) {
	r := newTaskRig(t)
	r.post(t, "ops", "", "HUM-1", "a topic")
	tk := r.task(t, "HUM-1", "topic", []string{"ops"}, "", "notify", store.TaskActionSpec{Mention: []string{"HUM-2"}})
	first := r.run(tk)
	r.run(tk)
	if again := r.s.runTask(context.Background(), tk, r.tid, first.Cause, nil, nil); again.RunID != "" {
		t.Fatalf("a second claim of %s ran: %+v", first.Cause, again)
	}
	rows := r.replies(t, tk)
	if len(rows) != 3 {
		t.Fatalf("%d rows in the task's topic, want the card and 2 replies", len(rows))
	}
	for i, v := range rows {
		if v.Channel != store.ChannelScheduledRuns || v.FromID != PublicNoticeFrom || v.TaskID != taskRunsTopic(tk.TaskID) {
			t.Fatalf("row %d: #%s from %s task %s", i, v.Channel, v.FromID, v.TaskID)
		}
	}
	card, cst := r.card(t, taskRunsTopic(tk.TaskID))
	if !strings.HasPrefix(card.Body, tk.Name+"\n") || cst.IsParent != 1 || !cst.FirstOfTask {
		t.Fatalf("card %q %+v, want the task's name first, the topic's opening card", card.Body, cst)
	}
	if rep, rst := r.card(t, first.ResultMsgID); !strings.Contains(rep.Body, "@HUM-2") || rst.IsParent != 0 {
		t.Fatalf("first reply %q %+v, want a reply with the mention", rep.Body, rst)
	}
	quiet := r.task(t, "HUM-1", "topic", []string{"ops"}, "nothing-matches-this", "notify", store.TaskActionSpec{Mention: []string{"HUM-2"}})
	if run := r.run(quiet); run.Outcome != "ok" || run.Matched != 0 || len(r.replies(t, quiet)) != 0 {
		t.Fatalf("a quiet run %+v posted %d rows", run, len(r.replies(t, quiet)))
	}
}

// D14: the result names a topic of a private channel by its id only, and
// shows the title of one in a channel every member reads.
func TestScheduledTaskResultNamesUnreadableByID(t *testing.T) {
	r := newTaskRig(t)
	private := r.post(t, "ops", "", "HUM-1", "secret plan zebra")
	open := r.post(t, store.ChannelFeedback, "", "HUM-1", "open idea zebra")
	tk := r.task(t, "HUM-1", "topic", nil, "zebra", "notify", store.TaskActionSpec{Mention: []string{"HUM-2"}})
	run := r.run(tk)
	body := r.reply(t, tk, run.ResultMsgID).Body
	if run.Matched != 2 || strings.Contains(body, "secret plan") || !strings.Contains(body, "[topic "+private+"](/t/"+private+")") {
		t.Fatalf("matched %d; the private topic is not named by id only:\n%s", run.Matched, body)
	}
	if !strings.Contains(body, "open idea zebra](/t/"+open+")") {
		t.Fatalf("the #feedback topic's title is missing:\n%s", body)
	}
}

// The result post fires nothing: it is stored with insertRow, so an event
// task on new messages has no run after it (S4's hooks sit on the send
// paths, which the post never takes).
func TestScheduledTaskResultPostFiresNothing(t *testing.T) {
	r := newTaskRig(t)
	r.post(t, "ops", "", "HUM-1", "a topic")
	ev, err := r.ts.CreateTask(context.Background(), store.ScheduledTask{TenantID: r.tid, Level: store.TaskLevelWorkspace,
		Name: "on any message", OwnerID: "HUM-1", ScopeObject: "message", TriggerKind: "event",
		Trigger: store.TaskTriggerSpec{On: "message_new"}, ActionKind: "notify",
		Action: store.TaskActionSpec{Mention: []string{"HUM-1"}}, CreatedBy: "HUM-1", CreatedAt: r.clock()})
	if err != nil {
		t.Fatal(err)
	}
	tk := r.task(t, "HUM-1", "topic", []string{"ops"}, "", "notify", store.TaskActionSpec{Mention: []string{"HUM-2"}})
	if run := r.run(tk); run.ResultMsgID == "" {
		t.Fatalf("no result post: %+v", run)
	}
	if runs, _ := r.ts.ListRuns(context.Background(), r.tid, ev.TaskID, 0); len(runs) != 0 {
		t.Fatalf("the result post fired the event task: %+v", runs)
	}
}

// notify with mention_assignee (D22): each acted object's assignee once,
// beside the listed members; an unassigned issue is named so and mentions
// no one.
func TestScheduledTaskNotifyMentionsAssignees(t *testing.T) {
	r := newTaskRig(t)
	r.issue(t, "HUM-1", "HUM-2", "wip one")
	r.issue(t, "HUM-1", "HUM-2", "wip two")
	r.issue(t, "hub", "", "wip three") // rdb 0395 (SPL-7967): only a 'hub' reporter's issue stays unassigned
	tk := r.task(t, "HUM-1", "issue", nil, "wip", "notify", store.TaskActionSpec{Mention: []string{"HUM-3"}, MentionAssignee: true})
	body := r.reply(t, tk, r.run(tk).ResultMsgID).Body
	if strings.Count(body, "@HUM-2") != 1 || strings.Count(body, "@HUM-3") != 1 || strings.Count(body, "(unassigned)") != 1 {
		t.Fatalf("mentions in:\n%s", body)
	}
}

// At the run cap (50 a day, D18) the next run is skipped `cap`.
func TestScheduledTaskRunCap(t *testing.T) {
	r := newTaskRig(t)
	tk := r.task(t, "HUM-1", "topic", []string{"ops"}, "", "notify", store.TaskActionSpec{Mention: []string{"HUM-2"}})
	for i := 0; i < store.TaskRunsPerDayDefault; i++ {
		if run := r.run(tk); run.Outcome != "ok" {
			t.Fatalf("run %d: %+v", i+1, run)
		}
	}
	if run := r.run(tk); run.Outcome != "skipped" || run.Error != "cap" {
		t.Fatalf("run 51: %+v, want skipped cap", run)
	}
	r.advance(24 * time.Hour)
	if run := r.run(tk); run.Outcome != "ok" {
		t.Fatalf("the next day: %+v, want ok", run)
	}
}

// The save seam refuses what 4.1-4.3 refuse, naming the field; the write
// seam runs every hook registered on it.
func TestScheduledTaskSeams(t *testing.T) {
	r := newTaskRig(t)
	base := store.ScheduledTask{TenantID: r.tid, ScopeObject: "topic", TriggerKind: "every_n_minutes",
		Trigger: store.TaskTriggerSpec{IntervalMin: 15}, ActionKind: "archive"}
	cases := []struct {
		name, field string
		mut         func(*store.ScheduledTask)
	}{
		{"ok", "", func(*store.ScheduledTask) {}},
		{"mention_assignee on a channel", "mention_assignee", func(t *store.ScheduledTask) {
			t.ScopeObject, t.ActionKind, t.Action = "channel", "notify", store.TaskActionSpec{MentionAssignee: true}
		}},
		{"a second type:", "scope_query", func(t *store.ScheduledTask) { t.ScopeQuery = "type:message foo" }},
		{"move on a topic", "action_kind", func(t *store.ScheduledTask) { t.ActionKind = "move" }},
		{"label on a topic (S11, built)", "", func(t *store.ScheduledTask) { t.ActionKind, t.Action.Label = "label", "bug" }},
		{"label on a channel", "action_kind", func(t *store.ScheduledTask) {
			t.ActionKind, t.Action.Label, t.ScopeObject = "label", "bug", "channel"
		}},
		{"agent (S5, built)", "", func(t *store.ScheduledTask) { t.ActionKind, t.Action.Prompt = "agent", "sum up" }},
		{"an issue in one channel", "scope_where", func(t *store.ScheduledTask) { t.ScopeObject, t.ScopeWhere = "issue", []string{"ops"} }},
		{"under the floor", "interval_min", func(t *store.ScheduledTask) { t.Trigger.IntervalMin = 5 }},
	}
	for _, c := range cases {
		tk := base
		c.mut(&tk)
		err := r.s.validateTaskSave(context.Background(), tk)
		var se *taskSaveError
		switch {
		case c.field == "" && err != nil:
			t.Fatalf("%s: %v", c.name, err)
		case c.field != "" && (!errors.Is(err, store.ErrBadTask) || !errors.As(err, &se) || se.Field != c.field):
			t.Fatalf("%s: %v, want ErrBadTask on %s", c.name, err, c.field)
		}
	}
	var got []string
	saved := taskWriteHooks
	t.Cleanup(func() { taskWriteHooks = saved })
	taskWriteHooks = append(taskWriteHooks, func(_ context.Context, _ *Server, tenant string) { got = append(got, tenant) })
	r.s.afterTaskWrite(context.Background(), r.tid)
	r.s.afterTaskWrite(context.Background(), "")
	if len(got) != 2 || got[0] != r.tid || got[1] != "" {
		t.Fatalf("write hooks saw %v", got)
	}
}
