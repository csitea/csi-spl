package store

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5/pgconn"
)

// rdb 0404 (spec 209 section 9.1, row R1; SPL-8625): the rail CHECK admits
// 'views' in a full sixteen, and every order stored before stays valid.
// Postgres only.
//
// The database is migrated through 0404. "Before" is the CHECK of 0268, the
// one 0404 replaces, re-added NOT VALID in a rolled-back transaction:
// Postgres still enforces it on every UPDATE, which is all the pair measures,
// and it skips rows other tests committed. Then the real 0404 file on top.
//
//   - refused before (n=1): the sixteen with 'views', 23514 on
//     humans_rail_order_check.
//   - stored after (n=1 + 11): the sixteen with 'views', each of the ten
//     orders 0063..0268 admit (6, 7, 9, 10, 11, 12 with hours, 12 with
//     monitoring, 13, 14, 15), and NULL.
//   - refused after (n=3): 'views' added to the fourteen (no expenses), a
//     sixteen with an unknown id in place of 'views', a seventeenth id.
const (
	railViewsFile  = "0404_human_rail_order_views.sql"
	railBeforeFile = "0268_human_rail_order_expenses.sql"
)

// railOrdersBefore are the orders the CHECK of 0268 admits, smallest first.
func railOrdersBefore() [][]string {
	six := []string{"dm", "channels", "issues", "topics", "flow", "events"}
	grow := func(base []string, more ...string) []string {
		return append(append([]string{}, base...), more...)
	}
	seven := grow(six, "archive")
	nine := grow(seven, "people", "agents")
	ten := grow(nine, "boxes")
	eleven := grow(ten, "calendar")
	hours := grow(eleven, "hours")
	twelve := grow(eleven, "monitoring")
	thirteen := grow(twelve, "reporting")
	fourteen := grow(thirteen, "notes")
	fifteen := grow(fourteen, "expenses")
	return [][]string{six, seven, nine, ten, eleven, hours, twelve, thirteen, fourteen, fifteen}
}

// railBeforeCheck returns the ADD CONSTRAINT statement of 0268, NOT VALID.
func railBeforeCheck(t *testing.T) string {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join(sqlDir(t), railBeforeFile))
	if err != nil {
		t.Fatal(err)
	}
	s := string(raw)
	i := strings.Index(s, "ALTER TABLE humans\n    ADD CONSTRAINT humans_rail_order_check")
	if i < 0 || !strings.HasSuffix(strings.TrimSpace(s), "));") {
		t.Fatalf("%s: no ADD CONSTRAINT humans_rail_order_check ending in '));'", railBeforeFile)
	}
	add := strings.TrimSuffix(strings.TrimSpace(s[i:]), ";") + " NOT VALID;"
	if strings.Contains(add, "'views'") {
		t.Fatalf("%s: the before CHECK already names views", railBeforeFile)
	}
	return "ALTER TABLE humans DROP CONSTRAINT humans_rail_order_check;\n" + add
}

func TestHumanRailOrderViews0404(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	raw, err := os.ReadFile(filepath.Join(sqlDir(t), railViewsFile))
	if err != nil {
		t.Fatal(err)
	}
	after := string(raw)
	before := railBeforeCheck(t)

	tx, err := pg.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	var hum string
	if err := tx.QueryRow(ctx, `INSERT INTO humans (display_name) VALUES ('rail-views') RETURNING human_id`).Scan(&hum); err != nil {
		t.Fatal(err)
	}
	// try stores one order under a savepoint and returns the CHECK it broke, "" if stored.
	try := func(order []string) string {
		t.Helper()
		sp, err := tx.Begin(ctx)
		if err != nil {
			t.Fatal(err)
		}
		var got []string
		err = sp.QueryRow(ctx, `UPDATE humans SET rail_order = $2 WHERE human_id = $1 RETURNING rail_order`, hum, order).Scan(&got)
		if err == nil {
			if strings.Join(got, ",") != strings.Join(order, ",") {
				t.Fatalf("stored %v, read back %v", order, got)
			}
			if err := sp.Commit(ctx); err != nil {
				t.Fatal(err)
			}
			return ""
		}
		sp.Rollback(ctx) //nolint:errcheck
		var pe *pgconn.PgError
		if !errors.As(err, &pe) || pe.Code != "23514" {
			t.Fatalf("%v: not a CHECK violation: %v", order, err)
		}
		return pe.ConstraintName
	}

	olds := railOrdersBefore()
	fifteen := olds[len(olds)-1]
	sixteen := append([]string{"views"}, fifteen...)

	if _, err := tx.Exec(ctx, before); err != nil {
		t.Fatalf("before: %v", err)
	}
	if c := try(sixteen); c != "humans_rail_order_check" {
		t.Fatalf("before 0404: the sixteen with views broke %q, want humans_rail_order_check", c)
	}

	if _, err := tx.Exec(ctx, after); err != nil {
		t.Fatalf("after: %v", err)
	}
	if c := try(sixteen); c != "" {
		t.Fatalf("after 0404: the sixteen with views refused by %s", c)
	}
	for _, o := range append(olds, nil) {
		if c := try(o); c != "" {
			t.Fatalf("after 0404: older order %v refused by %s", o, c)
		}
	}
	fourteen := olds[len(olds)-2]
	for what, o := range map[string][]string{
		"views without expenses":  append([]string{"views"}, fourteen...),
		"an unknown sixteenth id": append([]string{"gauges"}, fifteen...),
		"a seventeenth id":        append([]string{"gauges"}, sixteen...),
	} {
		if c := try(o); c != "humans_rail_order_check" {
			t.Fatalf("after 0404: %s broke %q, want humans_rail_order_check", what, c)
		}
	}
}
