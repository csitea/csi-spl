package store

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// rdb 0451 (SPL-9960, spec 112 section 13.3.1, row L11a), Postgres only:
// milestones, and an epic's dates and milestone link. Every refusal carries
// its red control in the test: with that one rule dropped (rolled back) the
// same statement passes, so the rule named is what refuses it. Row security:
// TestCrossTenantEveryTable and TestRLSPoliciesFailClosed cover the table.

const msInsert = `INSERT INTO milestones (tenant_id, title, target_date, created_by, updated_by) VALUES ($1, $2, '2027-03-01', 'HUM-1', 'HUM-1')`

// msTry runs drop (when set), then sql in tenant's scope, rolls back, and
// returns the constraint or SQLSTATE that refused sql ("" = accepted).
func msTry(t *testing.T, pg *Postgres, tenant, drop, sql string, args ...any) string {
	t.Helper()
	ctx := context.Background()
	tx, err := pg.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	if _, err := tx.Exec(ctx, drop); err != nil {
		t.Fatalf("%s: %v", drop, err)
	}
	if _, err := tx.Exec(ctx, pgScopeTenant, tenant); err != nil {
		t.Fatal(err)
	}
	_, err = tx.Exec(ctx, sql, args...)
	var pe *pgconn.PgError
	if errors.As(err, &pe) {
		if pe.ConstraintName != "" {
			return pe.ConstraintName
		}
		return pe.Code
	}
	if err != nil {
		t.Fatal(err)
	}
	return ""
}

func TestMilestonesAndEpicDates0451(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	now := time.Now().UTC()
	a, b := newTenant(t, pg), newTenant(t, pg)
	epic := testEpic(t, pg, a, now)
	iss, err := pg.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: a, Title: "child", TaskID: uuid4(), CreatedBy: "HUM-1", Parent: epic}, now)
	if err != nil {
		t.Fatal(err)
	}
	ms := map[string]string{}
	for _, tn := range []string{a, b} {
		var id string
		if err := pg.inTenant(ctx, tn, func(tx pgx.Tx) error {
			return tx.QueryRow(ctx, msInsert+` RETURNING milestone_id::text`, tn, "m").Scan(&id)
		}); err != nil {
			t.Fatal(err)
		}
		ms[tn] = id
	}

	const setIssue, setMs = `UPDATE issues SET `, `UPDATE milestones SET `
	const onIssue, onMs = ` WHERE number = $1`, ` WHERE milestone_id = $1`
	for _, c := range []struct {
		table, rule, sql string
		arg              any
	}{
		{"issues", "issues_date_range_check", setIssue + `start_date = '2027-02-02', end_date = '2027-02-01'` + onIssue, epic},
		{"issues", "issues_epic_dates_check", setIssue + `start_date = '2027-02-01'` + onIssue, iss.Number},
		{"issues", "issues_epic_dates_check", setIssue + `end_date = '2027-02-01'` + onIssue, iss.Number},
		{"issues", "issues_milestone_epic_check", setIssue + `milestone_id = '` + ms[a] + `'` + onIssue, iss.Number},
		{"issues", "issues_milestone_fkey", setIssue + `milestone_id = '` + ms[b] + `'` + onIssue, epic}, // another workspace's
		{"milestones", "milestones_title_check", setMs + `title = ''` + onMs, ms[a]},
		{"milestones", "milestones_description_check", setMs + `description = repeat('x', 4001)` + onMs, ms[a]},
		{"milestones", "milestones_status_check", setMs + `status = 'missed'` + onMs, ms[a]},
		{"milestones", "milestones_goal_id_check", setMs + `goal_id = 'G1'` + onMs, ms[a]},
		{"milestones", "milestones_created_by_check", setMs + `created_by = ''` + onMs, ms[a]},
		{"milestones", "milestones_updated_by_check", setMs + `updated_by = ''` + onMs, ms[a]},
	} {
		if got := msTry(t, pg, a, "", c.sql, c.arg); got != c.rule {
			t.Errorf("%s: refused by %q, want %s", c.sql, got, c.rule)
		}
		if got := msTry(t, pg, a, `ALTER TABLE `+c.table+` DROP CONSTRAINT `+c.rule, c.sql, c.arg); got != "" {
			t.Errorf("control is void: without %s, %s is still refused by %s", c.rule, c.sql, got)
		}
	}

	// An epic made by today's store has a deadline (SPL-8737) and no dates;
	// both live side by side, and a deleted milestone clears only the link.
	if err := pg.inTenant(ctx, a, func(tx pgx.Tx) error {
		var old, linked, kept bool
		if err := tx.QueryRow(ctx, `SELECT deadline IS NOT NULL AND start_date IS NULL AND end_date IS NULL AND milestone_id IS NULL
			FROM issues WHERE number = $1`, epic).Scan(&old); err != nil {
			return err
		}
		if err := tx.QueryRow(ctx, `UPDATE issues SET start_date = '2027-01-01', end_date = '2027-02-01', milestone_id = $2
			WHERE number = $1 RETURNING deadline IS NOT NULL`, epic, ms[a]).Scan(&linked); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `DELETE FROM milestones WHERE milestone_id = $1`, ms[a]); err != nil {
			return err
		}
		err := tx.QueryRow(ctx, `SELECT milestone_id IS NULL AND end_date = '2027-02-01' AND tenant_id = $2 FROM issues WHERE number = $1`, epic, a).Scan(&kept)
		if !old || !linked || !kept {
			t.Errorf("epic: old without dates %v, deadline beside end_date %v, kept after its milestone went %v; want all true", old, linked, kept)
		}
		return err
	}); err != nil {
		t.Fatal(err)
	}
}
