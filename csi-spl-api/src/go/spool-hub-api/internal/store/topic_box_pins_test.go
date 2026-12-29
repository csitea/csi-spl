package store

import (
	"context"
	"errors"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// Spec 164 D1 (SPL-9335): the discussion box pins store, rdb 0448. The
// contract runs on Memory and Postgres (drivers); the RLS, two-writer and
// channel move cases are Postgres only. crosstenant_test.go seeds the table.

// TestTopicBoxPinsStore: no row reads as nil; a set replaces the list,
// sorted and without duplicates, whatever the id's case; [] clears it; a box
// with no pins row is ErrNotFound and writes nothing; a revoked pin's box is
// kept; the list holds only the pinned asked topics; another tenant reads
// none; a deleted topic leaves no row and its neighbour keeps its own.
func TestTopicBoxPinsStore(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx, now := context.Background(), time.Now().UTC()
			a, _ := cbpSeed(t, s)
			b, _ := cbpSeed(t, s)
			task, other := uuid4(), uuid4()
			want := func(tenant, id string, boxes ...string) {
				t.Helper()
				got, err := s.GetTopicBoxPins(ctx, tenant, id)
				if err != nil || !slices.Equal(got, boxes) || (len(boxes) == 0 && got != nil) {
					t.Fatalf("pins of %s: %v (%v), want %v", id, got, err, boxes)
				}
			}
			set := func(tenant, id string, boxes ...string) {
				t.Helper()
				if err := s.SetTopicBoxPins(ctx, tenant, id, boxes, "HUM-1"); err != nil {
					t.Fatal(err)
				}
			}
			want(a, task)
			set(a, strings.ToUpper(task), "box-b", "box-a", "box-b")
			want(a, task, "box-a", "box-b")
			for _, bad := range []struct {
				name, tenant, task, box, by string
				err                         error
			}{{"unknown box", a, task, "box-none", "HUM-1", ErrNotFound}, {"empty box id", a, task, "", "HUM-1", ErrNotFound},
				{"task id no uuid", a, "t-1", "box-a", "HUM-1", ErrBadTopicTask}, {"no pinned_by", a, task, "box-a", "", errChannelBoxPinsBy},
				{"no tenant", " ", task, "box-a", "HUM-1", ErrNoTenant}} {
				if err := s.SetTopicBoxPins(ctx, bad.tenant, bad.task, []string{bad.box}, bad.by); !errors.Is(err, bad.err) {
					t.Errorf("%s: %v, want %v", bad.name, err, bad.err)
				}
			}
			want(a, task, "box-a", "box-b") // a refused set wrote nothing
			set(a, other, "box-old")        // revoked: the FK keeps its row, the hub refuses it
			want(b, task)
			list, err := s.ListTopicBoxPins(ctx, a, []string{task, strings.ToUpper(other), uuid4(), "t-1"})
			if err != nil || len(list) != 2 || !slices.Equal(list[task], []string{"box-a", "box-b"}) || !slices.Equal(list[other], []string{"box-old"}) {
				t.Fatalf("list: %v (%v)", list, err)
			}
			if list, err := s.ListTopicBoxPins(ctx, b, []string{task, other}); err != nil || len(list) != 0 {
				t.Errorf("B lists A's pins: %v (%v)", list, err)
			}
			if _, err := s.ListTopicBoxPins(ctx, "", []string{task}); !errors.Is(err, ErrNoTenant) {
				t.Errorf("no tenant list: %v", err)
			}
			if _, err := s.GetTopicBoxPins(ctx, "", task); !errors.Is(err, ErrNoTenant) {
				t.Errorf("no tenant read: %v", err)
			}
			set(a, task) // [] clears
			want(a, task)
			want(a, other, "box-old")

			card := msgFor(a, task, "box-b", now, now, `{"n":"`+uuid4()+`"}`)
			card.Channel = "devel"
			if _, err := s.InsertMessage(ctx, card); err != nil {
				t.Fatal(err)
			}
			set(a, task, "box-a")
			if _, err := s.DeleteTopic(ctx, a, card.MsgID, task, "HUM-1", now); err != nil {
				t.Fatal(err)
			}
			want(a, task)
			want(a, other, "box-old")
		})
	}
}

// TestRLSTopicBoxPins (the D1 red control): pins written under tenant A read
// back through the hub's RUNTIME login in A's scope as the same rows, in B's
// scope or with no tenant as 0; B cannot write an A row (42501); a raw pin
// of a box with no pins row is the FK error (23503). CONTROL: with FORCE
// lifted (rolled back) the owner reads A's rows with no tenant set, so the
// zeros are the policy's.
func TestRLSTopicBoxPins(t *testing.T) {
	pg := rlsStore(t)
	rt, _ := runtimeStore(t)
	ctx := context.Background()
	a, _ := cbpSeed(t, pg)
	b, _ := cbpSeed(t, pg)
	task := uuid4()
	if err := pg.SetTopicBoxPins(ctx, a, task, []string{"box-a", "box-b"}, "HUM-1"); err != nil {
		t.Fatal(err)
	}
	if got, err := rt.GetTopicBoxPins(ctx, a, task); err != nil || !slices.Equal(got, []string{"box-a", "box-b"}) {
		t.Errorf("runtime login in A's scope: %v (%v), want [box-a box-b]", got, err)
	}
	for _, c := range []struct {
		scope string
		want  int
	}{{"tenant:" + b, 0}, {"empty", 0}, {"none", 0}, {"tenant:" + a, 2}} {
		if got := mktCount(t, rt, "topic_box_pins", c.scope, a); got != c.want {
			t.Errorf("runtime login, scope %s reads %d of A's rows, want %d", c.scope, got, c.want)
		}
	}
	insert := `INSERT INTO topic_box_pins (tenant_id, task_id, box_id, pinned_by) VALUES ($1, $2, $3, 'HUM-1')`
	if _, err := rt.execTenant(ctx, b, insert, a, uuid4(), "box-a"); pgCode(err) != "42501" {
		t.Errorf("an A row written under B's scope: %v (want 42501)", err)
	}
	if _, err := rt.execTenant(ctx, a, insert, a, task, "box-none"); pgCode(err) != "23503" {
		t.Errorf("a pin of a box with no pins row: %v (want the FK error 23503)", err)
	}
	var lifted int
	err := pgx.BeginFunc(ctx, pg.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `ALTER TABLE topic_box_pins NO FORCE ROW LEVEL SECURITY`); err != nil {
			return err
		}
		if err := tx.QueryRow(ctx, `SELECT count(*) FROM topic_box_pins WHERE tenant_id = $1`, a).Scan(&lifted); err != nil {
			return err
		}
		return errRollback
	})
	if !errors.Is(err, errRollback) || lifted != 2 {
		t.Fatalf("CONTROL: without FORCE the owner read %d of A's rows with no tenant (%v), want 2", lifted, err)
	}
}

// TestTopicBoxPinsTwoWriters: sets of one topic started together leave one
// writer's list, never the union (red without SetTopicBoxPins's lock).
func TestTopicBoxPinsTwoWriters(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	a, _ := cbpSeed(t, pg)
	for range 20 {
		task, start, errs := uuid4(), make(chan struct{}), make(chan error, 2)
		for _, box := range []string{"box-a", "box-b"} {
			go func() {
				<-start
				errs <- pg.SetTopicBoxPins(ctx, a, task, []string{box}, "HUM-1")
			}()
		}
		close(start)
		if err := errors.Join(<-errs, <-errs); err != nil {
			t.Fatal(err)
		}
		if got, err := pg.GetTopicBoxPins(ctx, a, task); err != nil || len(got) != 1 {
			t.Fatalf("two sets left %v (%v), want one writer's box", got, err)
		}
	}
}

// TestApplyChannelMoveTopicBoxPins (spec 169): a channel move carries no
// topic pin and leaves none of the moved topics in <SRC> (the P7 proof
// counts them); a staying topic keeps its own.
func TestApplyChannelMoveTopicBoxPins(t *testing.T) {
	f := seedMove(t)
	ctx, now := context.Background(), time.Now().UTC()
	if err := f.pg.PutPin(ctx, f.src, "box-a", pubkey(), false, now, now); err != nil {
		t.Fatal(err)
	}
	for _, task := range []string{f.tA, f.tB} {
		if err := f.pg.SetTopicBoxPins(ctx, f.src, task, []string{"box-a"}, "HUM-1"); err != nil {
			t.Fatal(err)
		}
	}
	f.apply(t, f.req())
	count := `SELECT count(*) FROM topic_box_pins WHERE tenant_id = $1 AND task_id = $2`
	for _, c := range []struct {
		name, tenant, task string
		want               int
	}{{"moved topic in <SRC>", f.src, f.tA, 0}, {"moved topic in <DST>", f.dst, f.tA, 0}, {"staying topic", f.src, f.tB, 1}} {
		if n := mvCount(t, f.pg, count, c.tenant, c.task); n != c.want {
			t.Errorf("%s: %d pin rows, want %d", c.name, n, c.want)
		}
	}
}
