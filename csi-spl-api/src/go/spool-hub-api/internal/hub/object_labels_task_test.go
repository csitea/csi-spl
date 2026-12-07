package hub

import (
	"context"
	"slices"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 187 4.3 and plan 2.4 N4 d (row S11, SPL-7443): the `label` fixed
// action on a topic and on a message writes the label store, and a later
// task finds them by label:. Memory, or Postgres with SPOOL_TEST_PG_DSN.
// RED CONTROL: take "topic" and "message" out of taskActions["label"]
// and validateTaskSave refuses both tasks (action_kind).
func TestScheduledTaskLabelTopicAndMessage(t *testing.T) {
	ctx := context.Background()
	r := newTaskRig(t)
	if _, err := r.st.(store.Issues).CreateIssueLabel(ctx, store.IssueLabel{TenantID: r.tid, LabelID: "urgent", Name: "urgent", CreatedBy: "HUM-1"}, r.clock()); err != nil {
		t.Fatal(err)
	}
	topic := r.post(t, "ops", "", "HUM-1", "label this topic")
	msg := r.post(t, "ops", "", "HUM-1", "label this message")
	// task saves one and deletes it when the test ends: Postgres is shared,
	// and an "on" task left due is claimed by another test's tick
	// (TestScheduledTaskMissedTickRunsOnce counts the tasks it claims).
	task := func(object, query, action string, spec store.TaskActionSpec) store.ScheduledTask {
		tk := r.task(t, "HUM-1", object, []string{"ops"}, query, action, spec)
		t.Cleanup(func() {
			if err := r.ts.SetTaskState(context.Background(), r.tid, tk.TaskID, store.TaskDeleted, "", r.clock()); err != nil {
				t.Errorf("delete %s: %v", tk.TaskID, err)
			}
		})
		return tk
	}
	run := r.run(task("topic", "topic", "label", store.TaskActionSpec{Label: "urgent"}))
	if run.Acted != 1 {
		t.Fatalf("topic run %+v, want 1 acted", run)
	}
	r.run(task("message", "message", "label", store.TaskActionSpec{Label: "urgent"}))
	ls := r.st.(store.ObjectLabelStore)
	if got, err := ls.TopicLabels(ctx, r.tid, []string{topic, msg}); err != nil || !slices.Equal(got[topic], []string{"urgent"}) || len(got[msg]) != 0 {
		t.Fatalf("topic labels %v %v, want only the topic labelled", got, err)
	}
	if got, err := ls.MessageLabels(ctx, r.tid, []string{msg, topic}); err != nil || !slices.Equal(got[msg], []string{"urgent"}) || len(got[topic]) != 0 {
		t.Fatalf("message labels %v %v, want only the message labelled", got, err)
	}
	// label:urgent now scopes a task: it archives the labelled topic only.
	r.run(task("topic", "label:urgent", "archive", store.TaskActionSpec{}))
	if _, st := r.card(t, topic); st.ArchivedAt.IsZero() {
		t.Fatal("label:urgent did not reach the labelled topic")
	}
	if _, st := r.card(t, msg); !st.ArchivedAt.IsZero() {
		t.Fatal("label:urgent archived a topic without the label")
	}
}
