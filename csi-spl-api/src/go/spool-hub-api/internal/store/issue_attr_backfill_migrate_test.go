package store

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// rdb 0444 (SPL-9355, spec 135 section 14.3, row P2-08), Postgres only: each
// unset issue field takes the value of its line, nothing else changes. The
// descriptions are testdata/issue_attr_backfill.json; hub's
// TestIssueAttrBackfillTable proves that IssueAttrValue and dodBlock give the
// same values (store cannot import hub).

func attrBackfillSQL(t *testing.T) string {
	t.Helper()
	b, err := os.ReadFile(filepath.Join(sqlDir(t), "0444_issue_attr_backfill.sql"))
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

// attrBackfillIssue files an issue with desc and the columns of set, its
// fields unset, as an old hub left it.
func attrBackfillIssue(t *testing.T, pg *Postgres, tenant, desc, set string) int {
	t.Helper()
	i, err := pg.CreateIssue(context.Background(), Issue{Discussions: []string{uuid4()}, TenantID: tenant, Title: "old",
		TaskID: uuid4(), CreatedBy: "HUM-1"}, time.Now().UTC().Add(-time.Hour))
	if err == nil {
		_, err = pg.asOperator2(context.Background(), `UPDATE issues SET description = $3`+set+` WHERE tenant_id = $1 AND number = $2`, tenant, i.Number, desc)
	}
	if err != nil {
		t.Fatal(err)
	}
	return i.Number
}

// attrBackfillRun runs sql and lists what is wrong after it: a field that is
// not as want has it, a change beside the fields (or in the history), and,
// with still, any row written at all.
func attrBackfillRun(tx pgx.Tx, tenant, sql string, want map[int]map[string]string, still bool) (faults []string, err error) {
	ctx := context.Background()
	const rest = `SELECT (SELECT count(*) FROM issue_events WHERE tenant_id = $1) || string_agg((to_jsonb(i) - $2::text[]) ||
		CASE WHEN $3 THEN i.xmin::text ELSE '' END, E'\n' ORDER BY number) FROM issues i WHERE tenant_id = $1`
	var before, after string
	if err := tx.QueryRow(ctx, rest, tenant, issueAttrColumns, still).Scan(&before); err != nil {
		return nil, err
	}
	if _, err := tx.Exec(ctx, sql); err != nil {
		return nil, err
	}
	if err := tx.QueryRow(ctx, rest, tenant, issueAttrColumns, still).Scan(&after); err != nil {
		return nil, err
	}
	if after != before {
		faults = append(faults, "more than the fields changed")
	}
	rows, err := tx.Query(ctx, `SELECT number, ARRAY[`+strings.Join(issueAttrColumns, ", ")+`] FROM issues WHERE tenant_id = $1`, tenant)
	if err != nil {
		return nil, err
	}
	var n int
	var got []string
	_, err = pgx.ForEachRow(rows, []any{&n, &got}, func() error {
		for k, c := range issueAttrColumns {
			v, ok := want[n][c]
			if !ok {
				v = IssueFieldUnset
			}
			if got[k] != v {
				faults = append(faults, fmt.Sprintf("issue %d %s = %q, want %q", n, c, got[k], v))
			}
		}
		return nil
	})
	return faults, err
}

func TestIssueAttrBackfillMigrate(t *testing.T) {
	pg := rlsStore(t)
	tenant, sql := newTenant(t, pg), attrBackfillSQL(t)
	raw, err := os.ReadFile(filepath.Join("testdata", "issue_attr_backfill.json"))
	if err != nil {
		t.Fatal(err)
	}
	var table []struct {
		Desc string
		Want map[string]string
	}
	if err := json.Unmarshal(raw, &table); err != nil || len(table) == 0 {
		t.Fatalf("table: %d rows, %v", len(table), err)
	}
	want := map[int]map[string]string{} // issue n is row n of the table
	for _, c := range table {
		want[attrBackfillIssue(t, pg, tenant, c.Desc, "")] = c.Want
	}
	const two = "Context / Why: line\nDefinition of Done:\n- GO given: line"
	want[attrBackfillIssue(t, pg, tenant, two, `, attr_context = 'kept', dod_go = 'pending'`)] = map[string]string{"attr_context": "kept", "dod_go": "pending"}
	for _, set := range []string{`, archived_at = now()`, `, deleted_at = now()`, `, attr_context = ' '`} {
		want[attrBackfillIssue(t, pg, tenant, two, set)] = map[string]string{"attr_context": "line", "dod_go": "line"}
	}
	for _, c := range []struct{ name, old, new, fault string }{
		{"red control: the first item wins", "IF n > 5 THEN", "IF n > 5 AND vals[n] IS NULL THEN", `dod_ac = "first", want "last"`},
		{"red control: no switch", "SET LOCAL app.issue_attr_backfill = 'on';", "", "more than the fields changed"},
		{"the file", "", "", ""},
		{"the file again", "", "", ""},
	} {
		err := pg.asOperator(context.Background(), func(tx pgx.Tx) error {
			faults, err := attrBackfillRun(tx, tenant, strings.Replace(sql, c.old, c.new, 1), want, c.name == "the file again")
			all := strings.Join(faults, "; ")
			t.Logf("%s: %q", c.name, all)
			switch {
			case err != nil:
				return err
			case c.fault == "" && all != "" || !strings.Contains(all, c.fault):
				return fmt.Errorf("faults %q, want %q", all, c.fault)
			case c.fault != "":
				return errRolledBack
			}
			return nil
		})
		if err != nil && !errors.Is(err, errRolledBack) {
			t.Fatalf("%s: %v", c.name, err)
		}
	}
}

// An edit commits while the UPDATE waits for its row: the fields come from
// the row as the edit leaves it.
func TestIssueAttrBackfillConcurrentEdit(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	tenant, sql := newTenant(t, pg), attrBackfillSQL(t)
	n := attrBackfillIssue(t, pg, tenant, "Context / Why: old\nScope & Non-Goals: old\nAcceptance Criteria: old", "")
	done := make(chan error, 1)
	err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `UPDATE issues SET attr_context = 'edited', description = 'Scope & Non-Goals: new' WHERE tenant_id = $1 AND number = $2`, tenant, n)
		go func() { _, err := pg.asOperator2(ctx, sql); done <- err }()
		for waits := false; err == nil && !waits; { // the file's own lock_timeout bounds it
			if len(done) > 0 {
				return errors.New("the backfill did not wait for the edit")
			}
			err = tx.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM pg_locks WHERE NOT granted AND pg_backend_pid() = ANY(pg_blocking_pids(pid))) FROM pg_sleep(0.01)`).Scan(&waits)
		}
		return err
	})
	if err = errors.Join(err, <-done); err != nil {
		t.Fatal(err)
	}
	want := map[int]map[string]string{n: {"attr_context": "edited", "attr_scope": "new"}}
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		if faults, err := attrBackfillRun(tx, tenant, `SELECT 1`, want, true); err != nil || len(faults) > 0 {
			return fmt.Errorf("%q %w", faults, err)
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
}
