package hub

import (
	"bytes"
	"context"
	"errors"
	"slices"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 187 row S4 (SPL-7346): the event triggers and the chains, over the
// S3 rig (store.Memory, or Postgres with SPOOL_TEST_PG_DSN). The cells of
// the build table (9, row S4) each have a test below.
//
// RED CONTROL (4.2.2 depth): in scheduled_task_events.go taskChainRefusal,
// drop the `case len(chain) >= depth:` arm, and TestScheduledTaskChainDepth
// fails: D runs (`ok`) and the issue carries D's label.

// eventTask saves an event task of owner on object for on, then runs the
// write seam (S7's routes do both).
func (r *taskRig) eventTask(t *testing.T, owner, object, on, query, action string, spec store.TaskActionSpec) store.ScheduledTask {
	t.Helper()
	ctx := context.Background()
	tk := store.ScheduledTask{TenantID: r.tid, Level: store.TaskLevelWorkspace, Name: "on " + on + " " + query, OwnerID: owner,
		ScopeObject: object, ScopeQuery: query, TriggerKind: "event", Trigger: store.TaskTriggerSpec{On: on},
		ActionKind: action, Action: spec, CreatedBy: owner, CreatedAt: r.clock()}
	if err := r.s.validateTaskSave(ctx, tk); err != nil {
		t.Fatalf("validateTaskSave: %v", err)
	}
	out, err := r.ts.CreateTask(ctx, tk)
	if err != nil {
		t.Fatal(err)
	}
	r.s.afterTaskWrite(ctx, r.tid)
	return out
}

// hookPost stores a post as r.post does and runs the stored-post hook the
// way wuiAfterStore and onSend do for an inserted row; the msg id.
func (r *taskRig) hookPost(t *testing.T, channel, task, from, body string) string {
	t.Helper()
	id := r.post(t, channel, task, from, body)
	parent := 0
	if task == "" {
		task, parent = id, 1
	}
	r.s.taskEventPost(context.Background(), r.tid, &msg.Message{V: 1, MsgID: id, TaskID: task, From: from, Body: body}, parent)
	r.s.taskEventsWait()
	return id
}

// runsOf are tk's runs, oldest first.
func (r *taskRig) runsOf(t *testing.T, tk store.ScheduledTask) []store.TaskRun {
	t.Helper()
	runs, err := r.ts.ListRuns(context.Background(), r.tid, tk.TaskID, 0)
	if err != nil {
		t.Fatal(err)
	}
	slices.Reverse(runs)
	return runs
}

// labels puts ids in the workspace's label catalogue.
func (r *taskRig) labels(t *testing.T, ids ...string) {
	t.Helper()
	for _, id := range ids {
		if _, err := r.st.(store.Issues).CreateIssueLabel(context.Background(), store.IssueLabel{TenantID: r.tid, LabelID: id, Name: id, CreatedBy: "HUM-1"}, r.clock()); err != nil {
			t.Fatal(err)
		}
	}
}

// fileIssue is createIssueOn as HUM-1 (the hook's path) with labels.
func (r *taskRig) fileIssue(t *testing.T, title string, labels ...string) store.Issue {
	t.Helper()
	topic := r.post(t, "ops", "", "HUM-1", "discussion of "+title)
	ds := []string{topic}
	i, ie := r.s.createIssue(context.Background(), r.tid, "HUM-1", issueRequest{Title: &title, Labels: &labels, Discussions: &ds})
	if ie != nil {
		t.Fatalf("create issue: %+v", ie)
	}
	r.s.taskEventsWait()
	return i
}

// relabel is updateIssue as HUM-1 (a person's change: no chain).
func (r *taskRig) relabel(t *testing.T, i store.Issue, labels ...string) {
	t.Helper()
	if _, ie := r.s.updateIssue(context.Background(), r.tid, "HUM-1", i.Number, issueRequest{Labels: &labels}); ie != nil {
		t.Fatalf("update issue: %+v", ie)
	}
	r.s.taskEventsWait()
}

// outcomes is runs as "outcome error [chain]" lines, sorted (the runs of
// one chain may share a start time on the rig's fixed clock).
func outcomes(runs []store.TaskRun) []string {
	out := make([]string, len(runs))
	for i, run := range runs {
		out[i] = strings.Join(slices.DeleteFunc([]string{run.Outcome, run.Error, "[" + strings.Join(run.Chain, ",") + "]"},
			func(s string) bool { return s == "" }), " ")
	}
	slices.Sort(out)
	return out
}

// A new matching message, topic and issue each run the task once; a reply
// is a new message and no new topic; a replay (the same message again) and
// a change of the issue run nothing more.
func TestScheduledTaskEventsRunOnce(t *testing.T) {
	r := newTaskRig(t)
	r.labels(t, "later")
	note := store.TaskActionSpec{Mention: []string{"HUM-2"}}
	onMsg := r.eventTask(t, "HUM-1", "message", "message_new", "in:#ops", "notify", note)
	onTopic := r.eventTask(t, "HUM-1", "topic", "topic_new", "in:#ops", "notify", note)
	onIssue := r.eventTask(t, "HUM-1", "issue", "issue_new", "", "notify", note)

	topic := r.hookPost(t, "ops", "", "HUM-1", "the build is red")
	reply := r.hookPost(t, "ops", topic, "HUM-1", "on it")
	r.s.taskEventPost(context.Background(), r.tid, &msg.Message{V: 1, MsgID: reply, TaskID: topic, From: "HUM-1", Body: "on it"}, 0)
	r.s.taskEventsWait()
	r.hookPost(t, "dev", "", "HUM-1", "another channel")

	i := r.fileIssue(t, "fix the build")
	r.relabel(t, i, "later")

	for _, c := range []struct {
		name string
		tk   store.ScheduledTask
		want int
	}{{"message_new", onMsg, 2}, {"topic_new", onTopic, 1}, {"issue_new", onIssue, 1}} {
		runs := r.runsOf(t, c.tk)
		if len(runs) != c.want {
			t.Fatalf("%s: %d runs %v, want %d", c.name, len(runs), outcomes(runs), c.want)
		}
		for _, run := range runs {
			if run.Outcome != "ok" || run.Matched != 1 || run.Acted != 1 || run.ResultMsgID == "" {
				t.Fatalf("%s: run %+v, want ok with one object acted and posted", c.name, run)
			}
		}
	}
	if runs := r.runsOf(t, onTopic); runs[0].Cause != topic {
		t.Fatalf("topic_new cause %q, want the topic %s", runs[0].Cause, topic)
	}
}

// Never a trigger (4.2): a HUB-0 note, a loop prompt, a post in
// #scheduled-runs, a DM; then an ordinary post runs the task (the control).
func TestScheduledTaskEventsNeverTriggers(t *testing.T) {
	r := newTaskRig(t)
	tk := r.eventTask(t, "HUM-1", "message", "message_new", "", "notify", store.TaskActionSpec{Mention: []string{"HUM-2"}})
	r.hookPost(t, "ops", "", PublicNoticeFrom, "a hub note")
	r.hookPost(t, "ops", "", "HUM-1", topicLoopPromptMark+"every hour) look at the queue")
	r.hookPost(t, store.ChannelScheduledRuns, "", "HUM-1", "a post in #scheduled-runs")
	r.hookPost(t, "", "", "HUM-1", "a DM")
	if runs := r.runsOf(t, tk); len(runs) != 0 {
		t.Fatalf("a non-trigger ran the task: %v", outcomes(runs))
	}
	r.hookPost(t, "ops", "", "HUM-1", "an ordinary post")
	if runs := r.runsOf(t, tk); len(runs) != 1 || runs[0].Outcome != "ok" {
		t.Fatalf("the ordinary post: %v, want one ok run", outcomes(runs))
	}
}

// sorted is ss in order, as outcomes answers.
func sorted(ss ...string) []string {
	slices.Sort(ss)
	return ss
}

// A -> A and A -> B -> A are written `skipped` `chain_self` (4.2.2).
func TestScheduledTaskChainSelf(t *testing.T) {
	r := newTaskRig(t)
	r.labels(t, "x", "y", "p", "q", "r")
	a := r.eventTask(t, "HUM-1", "issue", "issue_changed", "label:x", "label", store.TaskActionSpec{Label: "y"})
	i := r.fileIssue(t, "self chain")
	r.relabel(t, i, "x")
	if got, want := outcomes(r.runsOf(t, a)), sorted("ok []", "skipped chain_self ["+a.TaskID+"]"); !slices.Equal(got, want) {
		t.Fatalf("A -> A: %v, want %v", got, want)
	}

	f := r.eventTask(t, "HUM-1", "issue", "issue_changed", "label:p", "label", store.TaskActionSpec{Label: "q"})
	g := r.eventTask(t, "HUM-1", "issue", "issue_changed", "label:q", "label", store.TaskActionSpec{Label: "r"})
	j := r.fileIssue(t, "cycle")
	r.relabel(t, j, "p")
	fg := f.TaskID + "," + g.TaskID
	if got, want := outcomes(r.runsOf(t, f)), sorted("ok []", "skipped chain_self ["+f.TaskID+"]", "skipped chain_self ["+fg+"]"); !slices.Equal(got, want) {
		t.Fatalf("A -> B -> A, A's runs: %v, want %v", got, want)
	}
	if got, want := outcomes(r.runsOf(t, g)), sorted("ok ["+f.TaskID+"]", "skipped chain_self ["+fg+"]"); !slices.Equal(got, want) {
		t.Fatalf("A -> B -> A, B's runs: %v, want %v", got, want)
	}
}

// A -> B -> C runs all three; the 4th task deep, D, is written `skipped`
// `chain_depth` and does not act (4.2.2; RED CONTROL: see the file comment).
func TestScheduledTaskChainDepth(t *testing.T) {
	ctx := context.Background()
	r := newTaskRig(t)
	r.labels(t, "start", "a", "b", "c", "d")
	tasks := []store.ScheduledTask{r.eventTask(t, "HUM-1", "issue", "issue_new", "label:start", "label", store.TaskActionSpec{Label: "a"})}
	for _, l := range [][2]string{{"a", "b"}, {"b", "c"}, {"c", "d"}} {
		tasks = append(tasks, r.eventTask(t, "HUM-1", "issue", "issue_changed", "label:"+l[0], "label", store.TaskActionSpec{Label: l[1]}))
	}
	i := r.fileIssue(t, "chain", "start")
	var chain []string
	for k, tk := range tasks {
		got := outcomes(r.runsOf(t, tk))
		want := "ok [" + strings.Join(chain, ",") + "]"
		if k == 3 {
			want = "skipped chain_depth [" + strings.Join(chain, ",") + "]"
		}
		oks := slices.IndexFunc(got, func(s string) bool { return strings.HasPrefix(s, "ok ") })
		if !slices.Contains(got, want) || (k == 3 && oks >= 0) {
			t.Fatalf("task %c: %v, want %q (and D never ok)", 'A'+k, got, want)
		}
		chain = append(chain, tk.TaskID)
	}
	got, err := r.st.(store.Issues).GetIssue(ctx, r.tid, i.Number)
	if err != nil || !slices.Equal(sorted(got.Labels...), sorted("start", "a", "b", "c")) {
		t.Fatalf("labels %v (%v), want start a b c: D must not act", got.Labels, err)
	}
	if n, err := r.ts.RunsSince(ctx, r.tid, store.TaskLevelWorkspace, r.clock().Add(-48*60*60*1e9)); err != nil || n != 3 {
		t.Fatalf("RunsSince = %d (%v), want 3: chain-refused runs are not counted", n, err)
	}
}

// taskChainRefusal over the effective depth: tasks.max_chain_depth may
// lower it (row S6 sets it), never raise it past TaskChainMax.
func TestScheduledTaskChainRefusal(t *testing.T) {
	cases := []struct {
		chain []string
		depth int
		want  string
	}{
		{nil, 3, ""}, {[]string{"b"}, 3, ""}, {[]string{"b", "c"}, 3, ""},
		{[]string{"a"}, 3, "chain_self"}, {[]string{"b", "a"}, 3, "chain_self"},
		{[]string{"b", "c", "d"}, 3, "chain_depth"}, {[]string{"b", "c"}, 2, "chain_depth"},
		{[]string{"a", "c", "d"}, 3, "chain_self"},
	}
	for _, c := range cases {
		if got := taskChainRefusal("a", c.chain, c.depth); got != c.want {
			t.Errorf("chain %v depth %d: %q, want %q", c.chain, c.depth, got, c.want)
		}
	}
}

// countingTasks counts the EventTasks reads of a Memory store.
type countingTasks struct {
	*store.Memory
	n atomic.Int32
}

func (c *countingTasks) EventTasks(ctx context.Context, tenant, object string) ([]store.ScheduledTask, error) {
	c.n.Add(1)
	return c.Memory.EventTasks(ctx, tenant, object)
}

// A workspace with no event task pays one EventTasks read per object type
// per taskEventTTL, then none: the hook starts no run and reads nothing
// (the store side of TestRoundTripsPerRequest). A task write re-reads.
func TestScheduledTaskEventsNoProbeWithoutTasks(t *testing.T) {
	r := newTaskRig(t)
	mem, ok := r.st.(*store.Memory)
	if !ok {
		t.Skip("counts the Memory store's reads")
	}
	r.labels(t, "later")
	c := &countingTasks{Memory: mem}
	r.s.o.Store = c
	topic := r.hookPost(t, "ops", "", "HUM-1", "a topic")
	primed := c.n.Load()
	for k := 0; k < 20; k++ {
		r.hookPost(t, "ops", topic, "HUM-1", "a reply")
	}
	r.relabel(t, r.issue(t, "HUM-1", "", "an issue"), "later")
	afterIssue := c.n.Load()
	r.relabel(t, r.issue(t, "HUM-1", "", "another"), "later")
	if primed != 2 || afterIssue != 3 || c.n.Load() != 3 {
		t.Fatalf("EventTasks reads: %d after the first topic, %d after the first issue change, %d at the end; want 2, 3, 3",
			primed, afterIssue, c.n.Load())
	}
	r.task(t, "HUM-1", "topic", []string{"ops"}, "", "notify", store.TaskActionSpec{Mention: []string{"HUM-2"}})
	r.s.afterTaskWrite(context.Background(), r.tid)
	r.hookPost(t, "ops", topic, "HUM-1", "after a task write")
	if c.n.Load() != 4 {
		t.Fatalf("after a task write: %d reads, want 4 (one fresh read)", c.n.Load())
	}
}

// A new message's tags decide a task's tag: and issue: conditions (spec 212
// 5.1, SPL-9441): the message that names the issue runs issue:SPL-1 and
// tag:spl-1, and not -tag:spl-1; another message the other way round.
// RED CONTROL: taskEventPost without taskEventMsgTags: only -tag:spl-1 runs,
// for both messages.
func TestScheduledTaskEventsMessageTags(t *testing.T) {
	r := newTaskRig(t)
	note := store.TaskActionSpec{Mention: []string{"HUM-2"}}
	key := r.fileIssue(t, "fix the build").Key()
	byIssue := r.eventTask(t, "HUM-1", "message", "message_new", "in:#ops issue:"+key, "notify", note)
	byTag := r.eventTask(t, "HUM-1", "message", "message_new", "in:#ops tag:"+key, "notify", note)
	without := r.eventTask(t, "HUM-1", "message", "message_new", "in:#ops -tag:"+key, "notify", note)
	foreign := r.eventTask(t, "HUM-1", "message", "message_new", "in:#ops issue:CSI-1", "notify", note)
	r.hookPost(t, "ops", "", "HUM-1", "red again, see "+key)
	for _, step := range []struct{ named, other int }{{1, 0}, {1, 1}} {
		if step.other == 1 {
			r.hookPost(t, "ops", "", "HUM-1", "lunch plans")
		}
		for name, c := range map[string]struct {
			tk   store.ScheduledTask
			want int
		}{"issue:": {byIssue, step.named}, "tag:": {byTag, step.named}, "-tag:": {without, step.other}, "foreign": {foreign, 0}} {
			if runs := r.runsOf(t, c.tk); len(runs) != c.want {
				t.Errorf("%s: %d runs %v, want %d", name, len(runs), outcomes(runs), c.want)
			}
		}
	}
}

// tagReads counts a store's MessageTags and IssuePrefix reads, or fails them.
type tagReads struct {
	tags, prefix       atomic.Int32
	failTags, failPref bool
}

var errTagRead = errors.New("the tag read failed")

func (c *tagReads) onTags(read func() (map[string][]store.MessageTag, error)) (map[string][]store.MessageTag, error) {
	c.tags.Add(1)
	if c.failTags {
		return nil, errTagRead
	}
	return read()
}

func (c *tagReads) onPrefix(read func() (string, error)) (string, error) {
	c.prefix.Add(1)
	if c.failPref {
		return "", errTagRead
	}
	return read()
}

type memTagReads struct {
	*store.Memory
	c *tagReads
}

func (m memTagReads) MessageTags(ctx context.Context, tenant string, ids []string) (map[string][]store.MessageTag, error) {
	return m.c.onTags(func() (map[string][]store.MessageTag, error) { return m.Memory.MessageTags(ctx, tenant, ids) })
}

func (m memTagReads) IssuePrefix(ctx context.Context, tenant string) (string, error) {
	return m.c.onPrefix(func() (string, error) { return m.Memory.IssuePrefix(ctx, tenant) })
}

type pgTagReads struct {
	*store.Postgres
	c *tagReads
}

func (p pgTagReads) MessageTags(ctx context.Context, tenant string, ids []string) (map[string][]store.MessageTag, error) {
	return p.c.onTags(func() (map[string][]store.MessageTag, error) { return p.Postgres.MessageTags(ctx, tenant, ids) })
}

func (p pgTagReads) IssuePrefix(ctx context.Context, tenant string) (string, error) {
	return p.c.onPrefix(func() (string, error) { return p.Postgres.IssuePrefix(ctx, tenant) })
}

// tagReads puts a counting store under the rig's server.
func (r *taskRig) tagReads(t *testing.T) *tagReads {
	t.Helper()
	c := &tagReads{}
	switch st := r.st.(type) {
	case *store.Memory:
		r.s.o.Store = memTagReads{st, c}
	case *store.Postgres:
		r.s.o.Store = pgTagReads{st, c}
	default:
		t.Fatalf("no counting store for %T", st)
	}
	return c
}

// A failed read of the message's tags stops the tasks that ask for a tag,
// -tag: above all, and no other: the plain message_new task and topic_new
// fire. A failed read of the issue prefix stops the issue: task only.
// RED CONTROL: taskEventPost that returns on the read's error: no task runs.
func TestScheduledTaskEventsTagReadFails(t *testing.T) {
	for _, c := range []struct {
		name               string
		failTags, failPref bool
		tag                int
	}{{"tags", true, false, 0}, {"prefix", false, true, 1}} {
		t.Run(c.name, func(t *testing.T) {
			r := newTaskRig(t)
			note := store.TaskActionSpec{Mention: []string{"HUM-2"}}
			key := r.fileIssue(t, "fix the build").Key()
			want := map[string]int{"": 1, " tag:" + key: c.tag, " -tag:" + key: 0, " -tag:other": c.tag, " issue:" + key: 0, " -issue:CSI-1": 0}
			tasks := map[string]store.ScheduledTask{}
			for q := range want {
				tasks[q] = r.eventTask(t, "HUM-1", "message", "message_new", "in:#ops"+q, "notify", note)
			}
			tasks["topic_new"], want["topic_new"] = r.eventTask(t, "HUM-1", "topic", "topic_new", "in:#ops", "notify", note), 1
			var log bytes.Buffer
			r.s.o.Log = zerolog.New(&log)
			reads := r.tagReads(t)
			reads.failTags, reads.failPref = c.failTags, c.failPref
			r.hookPost(t, "ops", "", "HUM-1", "red again, see "+key)
			for q, n := range want {
				if runs := r.runsOf(t, tasks[q]); len(runs) != n {
					t.Errorf("%q: %d runs %v, want %d", q, len(runs), outcomes(runs), n)
				}
			}
			if n := strings.Count(log.String(), "scheduled task: message tags"); n != 1 {
				t.Errorf("%d log lines of the failed read, want 1: %s", n, log.String())
			}
		})
	}
}

// A posted message costs a tag read only when a message_new task asks for a
// tag, and a prefix read only when one asks for issue:. The posts name an
// issue, open a topic and find a cold cache; no task matches them, so no run
// reads anything of its own.
// RED CONTROL: taskEventMessage without its `break`: 1 tag read and 1 prefix
// read in every case.
func TestScheduledTaskEventsTagReadCount(t *testing.T) {
	type task struct{ object, on, query string }
	msgNew := func(q string) task { return task{"message", "message_new", q} }
	for _, c := range []struct {
		name         string
		tasks        []task
		tags, prefix int32
	}{
		{"no task, cold cache", nil, 0, 0},
		{"topic_new only", []task{{"topic", "topic_new", "in:#dev tag:x"}}, 0, 0},
		{"message_new, no tag", []task{msgNew("in:#dev"), {"topic", "topic_new", "in:#dev"}}, 0, 0},
		{"tag:", []task{msgNew("in:#dev"), msgNew("tag:none")}, 1, 0},
		{"-tag:, two tasks", []task{msgNew("in:#dev -tag:none"), msgNew("tag:none")}, 1, 0},
		{"issue:", []task{msgNew("issue:SPL-999")}, 1, 1},
		{"tag: and issue:, nested", []task{msgNew("tag:none"), msgNew("in:#dev (lunch OR -issue:SPL-999)")}, 1, 1},
	} {
		t.Run(c.name, func(t *testing.T) {
			r := newTaskRig(t)
			key := r.fileIssue(t, "fix the build").Key()
			for _, k := range c.tasks {
				r.eventTask(t, "HUM-1", k.object, k.on, k.query, "notify", store.TaskActionSpec{Mention: []string{"HUM-2"}})
			}
			r.s.taskEventsWait()
			taskEventsWrote(context.Background(), r.s, r.tid) // a cold cache
			reads := r.tagReads(t)
			for n := int32(1); n <= 2; n++ { // cold, then warm
				r.hookPost(t, "ops", "", "HUM-1", "see "+key)
				if tags, prefix := reads.tags.Load(), reads.prefix.Load(); tags != n*c.tags || prefix != n*c.prefix {
					t.Fatalf("after %d posts: %d tag reads, %d prefix reads; want %d, %d", n, tags, prefix, n*c.tags, n*c.prefix)
				}
			}
		})
	}
}
