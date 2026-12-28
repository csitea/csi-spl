package store

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// rdb 0438 (SPL-9355, spec 135 section 14.2 item 2, row P2-01b), Postgres
// only (Memory has no trigger; its twin issueChanges is row P2-02's): a
// change of one of the 11 field columns of rdb 0434 is one 'changed' row of
// issue_events with NULL old and new values, as 'description' is; while
// app.issue_attr_backfill = 'on' it adds none; every field the trigger
// recorded before is still recorded, switch or not; the file runs twice.
//
// Red control (in the test, rolled back): with the trigger function of rdb
// 0347 put back, the same update of attr_context adds no row.

// attrEventsSince lists the 'changed' rows of an issue after id since, as
// "<field> <old>-><new> by <actor>", a NULL value as <nil>.
func attrEventsSince(ctx context.Context, tx pgx.Tx, tenant string, number int, since int64) ([]string, error) {
	rows, err := tx.Query(ctx, `SELECT field, coalesce(old_value, '<nil>'), coalesce(new_value, '<nil>'), actor
		FROM issue_events WHERE tenant_id = $1 AND number = $2 AND event = 'changed' AND id > $3 ORDER BY id`,
		tenant, number, since)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var f, o, n, a string
		if err := rows.Scan(&f, &o, &n, &a); err != nil {
			return nil, err
		}
		out = append(out, f+" "+o+"->"+n+" by "+a)
	}
	return out, rows.Err()
}

// attrUpdate runs one UPDATE of the issue (setSQL, then updated_by) after
// the statements in pre, and returns the rows it added.
func attrUpdate(ctx context.Context, tx pgx.Tx, tenant string, number int, pre []string, setSQL, by string) ([]string, error) {
	var since int64
	if err := tx.QueryRow(ctx, `SELECT coalesce(max(id), 0) FROM issue_events`).Scan(&since); err != nil {
		return nil, err
	}
	for _, p := range pre {
		if _, err := tx.Exec(ctx, p); err != nil {
			return nil, err
		}
	}
	if _, err := tx.Exec(ctx, `UPDATE issues SET `+setSQL+`, updated_by = $3 WHERE tenant_id = $1 AND number = $2`,
		tenant, number, by); err != nil {
		return nil, err
	}
	return attrEventsSince(ctx, tx, tenant, number, since)
}

// allAttrSet sets each of the 11 columns to a new value; allAttrRows is the
// history it must give, in the trigger's order.
func allAttrSet(v string) (string, []string) {
	var set, want []string
	for _, c := range issueAttrColumns {
		set = append(set, c+" = '"+v+" "+c+"'")
		want = append(want, c+" <nil>-><nil> by c-001")
	}
	return strings.Join(set, ", "), want
}

// fn0347 is the CREATE OR REPLACE FUNCTION issue_events_record of rdb 0347,
// the definition 0438 replaces.
func fn0347(t *testing.T) string {
	t.Helper()
	b, err := os.ReadFile(filepath.Join(sqlDir(t), "0347_issue_reviewer.sql"))
	if err != nil {
		t.Fatal(err)
	}
	s := string(b)
	i := strings.Index(s, "CREATE OR REPLACE FUNCTION issue_events_record()")
	j := strings.LastIndex(s, "$$;")
	if i < 0 || j < i {
		t.Fatal("0347: no issue_events_record definition")
	}
	return s[i : j+3]
}

func TestIssueEventsAttrFields0438(t *testing.T) {
	for name, s := range drivers(t) {
		pg, ok := s.(*Postgres)
		if !ok {
			t.Logf("%s: no trigger, nothing to check here (issueChanges is row P2-02)", name)
			continue
		}
		testIssueEventsAttrFields(t, pg)
	}
}

func testIssueEventsAttrFields(t *testing.T, pg *Postgres) {
	ctx := context.Background()
	tid := newTenant(t, pg)
	got, err := pg.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: tid, Title: "attr",
		TaskID: uuid4(), CreatedBy: "HUM-1"}, time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}
	testIssueEventsAttrCases(t, pg, tid, got.Number)
	testIssueEventsAttrRed(t, pg, tid, got.Number)
	testIssueEventsAttrTwice(t, pg, tid, got.Number)
}

// errRolledBack ends an asOperator transaction whose writes must not stay.
var errRolledBack = errors.New("rolled back")

// testIssueEventsAttrCases: each case resets the old fields, runs its
// statements and one UPDATE, and compares the rows that UPDATE added.
func testIssueEventsAttrCases(t *testing.T, pg *Postgres, tid string, n int) {
	ctx := context.Background()
	switchOn := []string{`SET LOCAL app.issue_attr_backfill = 'on'`}
	oldSet := `title = 'renamed', description = 'new text', priority = 2, assignee = 'c-042', labels = ARRAY['a','b'],
		reviewer = 'c-512', deadline = '2027-01-02T03:04:05Z'`
	oldWant := []string{"title attr->renamed by c-001", "description <nil>-><nil> by c-001", "priority 5->2 by c-001",
		"assignee HUM-1->c-042 by c-001", "deadline <nil>->2027-01-02T03:04:05Z by c-001", "labels ->a,b by c-001",
		"reviewer ->c-512 by c-001"}
	allSet, allWant := allAttrSet("v1")
	allSetOn, _ := allAttrSet("v2")
	cases := []struct {
		name, set string
		pre       []string
		want      []string
	}{
		{"attr_context", `attr_context = 'why'`, nil, []string{"attr_context <nil>-><nil> by c-001"}},
		{"attr_context unchanged", `attr_context = 'why'`, nil, nil},
		{"all 11", allSet, nil, allWant},
		{"switch on: all 11 and the title", allSetOn + `, title = 'during backfill'`, switchOn,
			[]string{"title attr->during backfill by c-001"}},
		{"switch off again: attr_scope", `attr_scope = 'v3'`, []string{`SET LOCAL app.issue_attr_backfill = 'off'`},
			[]string{"attr_scope <nil>-><nil> by c-001"}},
		{"old fields, switch off", oldSet, nil, oldWant},
		{"old fields, switch on", oldSet, switchOn, oldWant},
	}
	for _, c := range cases {
		err := pg.asOperator(ctx, func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, `UPDATE issues SET title = 'attr', description = '', priority = 5, assignee = 'HUM-1',
				labels = '{}', reviewer = NULL, deadline = NULL WHERE tenant_id = $1 AND number = $2`, tid, n); err != nil {
				return err
			}
			rows, err := attrUpdate(ctx, tx, tid, n, c.pre, c.set, "c-001")
			if err != nil {
				return err
			}
			if strings.Join(rows, "\n") != strings.Join(c.want, "\n") {
				return fmt.Errorf("rows:\n%s\nwant:\n%s", strings.Join(rows, "\n"), strings.Join(c.want, "\n"))
			}
			t.Logf("%s: %d row(s) %q", c.name, len(rows), rows)
			if strings.HasPrefix(c.name, "old fields") {
				return errRolledBack // keeps the old fields' start values for the next case
			}
			return nil
		})
		if err != nil && !errors.Is(err, errRolledBack) {
			t.Fatalf("%s: %v", c.name, err)
		}
	}
}

// testIssueEventsAttrRed is the red control: the 0347 trigger, put back in a
// rolled-back transaction, records no change of attr_context.
func testIssueEventsAttrRed(t *testing.T, pg *Postgres, tid string, n int) {
	ctx := context.Background()
	err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, fn0347(t)); err != nil {
			return err
		}
		rows, err := attrUpdate(ctx, tx, tid, n, nil, `attr_context = 'red'`, "c-001")
		if err != nil {
			return err
		}
		if len(rows) != 0 {
			return fmt.Errorf("red control: the 0347 trigger wrote %q", rows)
		}
		t.Logf("red control: with the 0347 trigger an update of attr_context adds %d rows", len(rows))
		return errRolledBack
	})
	if !errors.Is(err, errRolledBack) {
		t.Fatal(err)
	}
}

// testIssueEventsAttrTwice runs the file a second time, rolled back: it
// applies, and a field change is still recorded.
func testIssueEventsAttrTwice(t *testing.T, pg *Postgres, tid string, n int) {
	ctx := context.Background()
	again, err := os.ReadFile(filepath.Join(sqlDir(t), "0438_issue_events_attr_fields.sql"))
	if err != nil {
		t.Fatal(err)
	}
	err = pg.asOperator(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, string(again)); err != nil {
			return fmt.Errorf("0438 a second time: %w", err)
		}
		rows, err := attrUpdate(ctx, tx, tid, n, nil, `dod_go = 'twice'`, "c-001")
		if err == nil && strings.Join(rows, ",") != "dod_go <nil>-><nil> by c-001" {
			err = fmt.Errorf("after a second run: %q", rows)
		}
		if err != nil {
			return err
		}
		t.Log("0438 run a second time: applies, dod_go still recorded")
		return errRolledBack
	})
	if !errors.Is(err, errRolledBack) {
		t.Fatal(err)
	}
}
