package store

import (
	"context"
	"errors"
	"fmt"
	"reflect"
	"strings"
	"testing"
	"time"
)

// Spec 187 row S11 (rdb 0361, SPL-7443): labels on topics and messages from
// the one label catalogue. TestObjectLabels* run on Memory always and on
// Postgres with a DSN (hub-pg.tst.sh, PRE_PUSH_TIER=full); the catalogue
// delete, the RLS and the channel move and copy are Postgres only.

// labelCatalogue creates the workspace's issue labels ids.
func labelCatalogue(t *testing.T, s Store, tenant string, ids ...string) {
	t.Helper()
	for _, id := range ids {
		if _, err := s.(Issues).CreateIssueLabel(context.Background(), IssueLabel{TenantID: tenant, LabelID: id, Name: id}, time.Now()); err != nil {
			t.Fatalf("label %s: %v", id, err)
		}
	}
}

// TestObjectLabelsAddRead: an add reads back (sorted, under the asked id in
// any case), a second add is a no-op, a remove removes, removing one the
// object lacks is nil; another workspace reads nothing.
// RED CONTROL: skip the write in addObjectLabel and the read is empty.
func TestObjectLabelsAddRead(t *testing.T) {
	ctx := context.Background()
	at := time.Now().UTC()
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ls := s.(ObjectLabelStore)
			tid, other := newTenant(t, s), newTenant(t, s)
			labelCatalogue(t, s, tid, "urgent", "bug")
			task := uuid4()
			msg := topicMsg(t, s, tid, task, "card")
			for _, l := range []string{"urgent", "bug", "urgent", "BUG"} {
				if err := ls.AddTopicLabel(ctx, tid, task, l, "HUM-1", at); err != nil {
					t.Fatalf("topic add %s: %v", l, err)
				}
				if err := ls.AddMessageLabel(ctx, tid, msg, l, "HUM-1", at); err != nil {
					t.Fatalf("message add %s: %v", l, err)
				}
			}
			upper := strings.ToUpper(task)
			got, err := ls.TopicLabels(ctx, tid, []string{task, upper, uuid4(), "not-a-uuid"})
			want := map[string][]string{task: {"bug", "urgent"}, upper: {"bug", "urgent"}}
			if err != nil || !reflect.DeepEqual(got, want) {
				t.Fatalf("topic labels %v %v, want %v", got, err, want)
			}
			if got, err := ls.MessageLabels(ctx, tid, []string{msg}); err != nil || !reflect.DeepEqual(got[msg], []string{"bug", "urgent"}) {
				t.Fatalf("message labels %v %v", got, err)
			}
			for _, rm := range []string{"bug", "bug", "never-set"} {
				if err := ls.RemoveTopicLabel(ctx, tid, task, rm); err != nil {
					t.Fatalf("topic remove %s: %v", rm, err)
				}
				if err := ls.RemoveMessageLabel(ctx, tid, msg, rm); err != nil {
					t.Fatalf("message remove %s: %v", rm, err)
				}
			}
			if got, _ := ls.TopicLabels(ctx, tid, []string{task}); !reflect.DeepEqual(got[task], []string{"urgent"}) {
				t.Fatalf("after the remove %v, want [urgent]", got)
			}
			if got, _ := ls.MessageLabels(ctx, tid, []string{msg}); !reflect.DeepEqual(got[msg], []string{"urgent"}) {
				t.Fatalf("message after the remove %v, want [urgent]", got)
			}
			if got, err := ls.TopicLabels(ctx, other, []string{task}); err != nil || len(got) != 0 {
				t.Fatalf("another workspace read %v %v", got, err)
			}
		})
	}
}

// TestObjectLabelsRefused: a label not in the catalogue and the 21st label
// are ErrBadLabel and store nothing; a message that does not exist and an
// id that is no uuid are ErrNotFound.
// RED CONTROL: drop the n >= ObjectLabelsMax case and the 21st is stored.
func TestObjectLabelsRefused(t *testing.T) {
	ctx := context.Background()
	at := time.Now().UTC()
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ls := s.(ObjectLabelStore)
			tid, other := newTenant(t, s), newTenant(t, s)
			var ids []string
			for i := 0; i <= ObjectLabelsMax; i++ {
				ids = append(ids, fmt.Sprintf("l-%02d", i))
			}
			labelCatalogue(t, s, tid, ids...)
			labelCatalogue(t, s, other, "only-there")
			task := uuid4()
			msg := topicMsg(t, s, tid, task, "card")
			if err := ls.AddTopicLabel(ctx, tid, task, "only-there", "HUM-1", at); !errors.Is(err, ErrBadLabel) {
				t.Fatalf("another workspace's label on a topic: %v, want ErrBadLabel", err)
			}
			if err := ls.AddMessageLabel(ctx, tid, msg, "nope", "HUM-1", at); !errors.Is(err, ErrBadLabel) {
				t.Fatalf("an unknown label on a message: %v, want ErrBadLabel", err)
			}
			for _, l := range ids[:ObjectLabelsMax] {
				if err := ls.AddTopicLabel(ctx, tid, task, l, "HUM-1", at); err != nil {
					t.Fatalf("label %s of %d: %v", l, ObjectLabelsMax, err)
				}
				if err := ls.AddMessageLabel(ctx, tid, msg, l, "HUM-1", at); err != nil {
					t.Fatalf("message label %s: %v", l, err)
				}
			}
			last := ids[ObjectLabelsMax]
			if err := ls.AddTopicLabel(ctx, tid, task, last, "HUM-1", at); !errors.Is(err, ErrBadLabel) {
				t.Fatalf("the 21st on a topic: %v, want ErrBadLabel", err)
			}
			if err := ls.AddMessageLabel(ctx, tid, msg, last, "HUM-1", at); !errors.Is(err, ErrBadLabel) {
				t.Fatalf("the 21st on a message: %v, want ErrBadLabel", err)
			}
			if err := ls.AddTopicLabel(ctx, tid, task, ids[0], "HUM-1", at); err != nil {
				t.Fatalf("a label it carries, at the cap: %v, want nil", err)
			}
			if got, _ := ls.TopicLabels(ctx, tid, []string{task}); len(got[task]) != ObjectLabelsMax {
				t.Fatalf("topic carries %d labels, want %d", len(got[task]), ObjectLabelsMax)
			}
			if err := ls.AddMessageLabel(ctx, tid, uuid4(), ids[0], "HUM-1", at); !errors.Is(err, ErrNotFound) {
				t.Fatalf("no such message: %v, want ErrNotFound", err)
			}
			if err := ls.AddTopicLabel(ctx, tid, "not-a-uuid", ids[0], "HUM-1", at); !errors.Is(err, ErrNotFound) {
				t.Fatalf("no uuid: %v, want ErrNotFound", err)
			}
		})
	}
}

// TestObjectLabelsSearch: label:urgent finds the labelled topic and message
// and not their unlabelled twins, in the Postgres compile and in Memory's
// MatchTopic / MatchMsg; -label:urgent finds the twins.
// RED CONTROL: return "false" for search.OpLabel in topicLeaf / messageLeaf
// (or leave Labels unset in store/search.go) and nothing is found.
func TestObjectLabelsSearch(t *testing.T) {
	ctx := context.Background()
	now := time.Now().UTC().Add(time.Minute)
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ls, se := s.(ObjectLabelStore), s.(Searcher)
			tid := newTenant(t, s)
			labelCatalogue(t, s, tid, "urgent")
			hot, cold := uuid4(), uuid4()
			hotMsg := topicMsg(t, s, tid, hot, "hot card")
			coldMsg := topicMsg(t, s, tid, cold, "cold card")
			if err := ls.AddTopicLabel(ctx, tid, hot, "urgent", "HUM-1", now); err != nil {
				t.Fatal(err)
			}
			if err := ls.AddMessageLabel(ctx, tid, coldMsg, "urgent", "HUM-1", now); err != nil {
				t.Fatal(err)
			}
			for q, want := range map[string]string{"label:urgent": hot, "label:URGENT": hot, "-label:urgent card": cold} {
				ts, err := se.SearchTopics(ctx, tid, sq(t, q, now))
				if err != nil || len(ts) != 1 || ts[0].TaskID != want {
					t.Errorf("topics %q: %v %v, want %s only", q, ts, err, want)
				}
			}
			for q, want := range map[string]string{"label:urgent": coldMsg, "-label:urgent card": hotMsg} {
				ms, err := se.SearchMessages(ctx, tid, sq(t, q, now))
				if err != nil || len(ms) != 1 || ms[0].MsgID != want {
					t.Errorf("messages %q: %v %v, want %s only", q, msgIDs(ms), err, want)
				}
			}
		})
	}
}

// TestObjectLabelsCatalogueDelete: a label removed from the catalogue leaves
// no topic and no message (rdb 0361's ON DELETE CASCADE).
// RED CONTROL: drop ON DELETE CASCADE in 0361 and the delete fails (23503).
func TestObjectLabelsCatalogueDelete(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	tid := newTenant(t, pg)
	labelCatalogue(t, pg, tid, "gone", "kept")
	task := uuid4()
	msg := topicMsg(t, pg, tid, task, "card")
	for _, l := range []string{"gone", "kept"} {
		if err := pg.AddTopicLabel(ctx, tid, task, l, "HUM-1", time.Now()); err != nil {
			t.Fatal(err)
		}
		if err := pg.AddMessageLabel(ctx, tid, msg, l, "HUM-1", time.Now()); err != nil {
			t.Fatal(err)
		}
	}
	mvExec(t, pg, `DELETE FROM issue_labels WHERE tenant_id = $1 AND label_id = 'gone'`, tid)
	if got, err := pg.TopicLabels(ctx, tid, []string{task}); err != nil || !reflect.DeepEqual(got[task], []string{"kept"}) {
		t.Fatalf("topic after the delete %v %v, want [kept]", got, err)
	}
	if got, err := pg.MessageLabels(ctx, tid, []string{msg}); err != nil || !reflect.DeepEqual(got[msg], []string{"kept"}) {
		t.Fatalf("message after the delete %v %v, want [kept]", got, err)
	}
}

// TestRLSObjectLabels: B's scope reads none of A's label rows and cannot
// write one under A's tenant_id (WITH CHECK, 42501); A reads its own.
// CONTROL: the same read in A's scope sees the rows.
func TestRLSObjectLabels(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	a, msg := rlsTenant(t, pg)
	b := newTenant(t, pg)
	labelCatalogue(t, pg, a, "urgent")
	task := uuid4()
	if err := pg.AddTopicLabel(ctx, a, task, "urgent", "HUM-1", time.Now()); err != nil {
		t.Fatal(err)
	}
	if err := pg.AddMessageLabel(ctx, a, msg, "urgent", "HUM-1", time.Now()); err != nil {
		t.Fatal(err)
	}
	for _, table := range []string{"topic_labels", "message_labels"} {
		var nb, na int
		if err := pg.queryRowTenant(ctx, b, `SELECT count(*) FROM `+table+` WHERE tenant_id = $1`, []any{a}, &nb); err != nil || nb != 0 {
			t.Errorf("%s: B's scope read %d of A's rows (%v)", table, nb, err)
		}
		if err := pg.queryRowTenant(ctx, a, `SELECT count(*) FROM `+table+` WHERE tenant_id = $1`, []any{a}, &na); err != nil || na != 1 {
			t.Errorf("CONTROL %s: A's scope read %d of its rows (%v), want 1", table, na, err)
		}
	}
	_, err := pg.execTenant(ctx, b, `INSERT INTO topic_labels (tenant_id, task_id, label_id, set_by, set_at) VALUES ($1, $2, 'urgent', 'HUM-9', now())`, a, uuid4())
	if pgCode(err) != "42501" {
		t.Errorf("A's row written under B's scope: %v (want WITH CHECK, 42501)", err)
	}
	if got, err := pg.MessageLabels(ctx, b, []string{msg}); err != nil || len(got) != 0 {
		t.Errorf("B read A's message labels %v %v", got, err)
	}
}

// TestApplyChannelMoveObjectLabels: a moved topic and message carry their
// labels into <DST>, whose catalogue gains the missing label with its name;
// a staying topic keeps its label in <SRC>.
// RED CONTROL: take copyObjectLabelCatalogue out of mvCopyObjectLabels and
// the move fails on the foreign key (23503) and rolls back.
func TestApplyChannelMoveObjectLabels(t *testing.T) {
	f := seedMove(t)
	mvExec(t, f.pg, `INSERT INTO issue_labels (tenant_id, label_id, name) VALUES ($1, 'urgent', 'Urgent'), ($1, 'stays', 'Stays')`, f.src)
	f.objectLabels(t)
	f.apply(t, f.req())
	f.checkObjectLabelsMoved(t, f.tA, f.cardA)
	if n := mvCount(t, f.pg, `SELECT count(*) FROM topic_labels WHERE tenant_id = $1 AND task_id = $2::uuid`, f.src, f.tA); n != 0 {
		t.Errorf("%d label rows of the moved topic left in <SRC>", n)
	}
}

// TestApplyChannelCopyObjectLabels: a copy carries the labels under the new
// ids and leaves <SRC>'s rows as they are.
func TestApplyChannelCopyObjectLabels(t *testing.T) {
	f := seedCopy(t)
	mvExec(t, f.pg, `INSERT INTO issue_labels (tenant_id, label_id, name) VALUES ($1, 'urgent', 'Urgent'), ($1, 'stays', 'Stays')`, f.src)
	f.objectLabels(t)
	res := f.apply(t, f.req())
	f.checkObjectLabelsMoved(t, res.IDs[f.tA], res.IDs[f.cardA])
	if n := mvCount(t, f.pg, `SELECT count(*) FROM topic_labels WHERE tenant_id = $1 AND task_id = $2::uuid`, f.src, f.tA); n != 1 {
		t.Errorf("the copy changed <SRC>'s topic label rows (%d)", n)
	}
}

// objectLabels labels topic A and its card urgent, and the staying topic B stays.
func (f mvFix) objectLabels(t *testing.T) {
	t.Helper()
	ctx, at := context.Background(), time.Now()
	for _, err := range []error{f.pg.AddTopicLabel(ctx, f.src, f.tA, "urgent", f.both, at),
		f.pg.AddMessageLabel(ctx, f.src, f.cardA, "urgent", f.both, at), f.pg.AddTopicLabel(ctx, f.src, f.tB, "stays", f.both, at)} {
		if err != nil {
			t.Fatal(err)
		}
	}
}

// checkObjectLabelsMoved: <DST>'s task and msg carry urgent, its catalogue
// has urgent by name and not stays; <SRC>'s staying topic keeps stays.
func (f mvFix) checkObjectLabelsMoved(t *testing.T, task, msg string) {
	t.Helper()
	if n := mvCount(t, f.pg, `SELECT count(*) FROM issue_labels WHERE tenant_id = $1 AND label_id = 'urgent' AND name = 'Urgent'`, f.dst); n != 1 {
		t.Errorf("<DST>'s catalogue has %d urgent, want 1", n)
	}
	if n := mvCount(t, f.pg, `SELECT count(*) FROM issue_labels WHERE tenant_id = $1 AND label_id = 'stays'`, f.dst); n != 0 {
		t.Errorf("a label of no moved object reached <DST> (%d)", n)
	}
	if n := mvCount(t, f.pg, `SELECT count(*) FROM topic_labels WHERE tenant_id = $1 AND task_id = $2::uuid AND label_id = 'urgent'`, f.dst, task); n != 1 {
		t.Errorf("the topic carries urgent %d times in <DST>", n)
	}
	if n := mvCount(t, f.pg, `SELECT count(*) FROM message_labels WHERE tenant_id = $1 AND msg_id = $2::uuid AND label_id = 'urgent'`, f.dst, msg); n != 1 {
		t.Errorf("the message carries urgent %d times in <DST>", n)
	}
	if n := mvCount(t, f.pg, `SELECT count(*) FROM topic_labels WHERE tenant_id = $1 AND task_id = $2::uuid AND label_id = 'stays'`, f.src, f.tB); n != 1 {
		t.Errorf("the staying topic lost its label (%d)", n)
	}
}
