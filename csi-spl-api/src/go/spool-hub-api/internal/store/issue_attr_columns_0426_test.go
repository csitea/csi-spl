package store

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// rdb 0426 (SPL-9355, spec 135 section 14, row P2-01), Postgres only: the 11
// issue field columns are text, NOT NULL, DEFAULT 'to be defined'; an issue
// created by today's hub, whose INSERT names none of them, reads back
// 'to be defined' 11 times.
//
// Red control (in the test, rolled back): with NOT NULL dropped on one
// column, attrColumnFaults names that column.

// issueAttrColumns are the columns 0426 adds, in its order.
var issueAttrColumns = []string{"attr_context", "attr_scope", "attr_acceptance", "attr_anchor", "attr_type",
	"dod_ac", "dod_review", "dod_go", "dod_checks", "dod_trace", "dod_deploy"}

const issueAttrDefault = "to be defined"

// attrColumnFaults reads information_schema for the 11 columns and lists
// every one that is missing or not text / NOT NULL / the default.
func attrColumnFaults(ctx context.Context, tx pgx.Tx) ([]string, error) {
	rows, err := tx.Query(ctx, `SELECT column_name::text, data_type::text, is_nullable::text, COALESCE(column_default, '')::text
		FROM information_schema.columns
		WHERE table_schema = current_schema() AND table_name = 'issues' AND column_name = ANY($1)`, issueAttrColumns)
	if err != nil {
		return nil, err
	}
	seen := map[string]string{}
	for rows.Next() {
		var name, typ, nullable, def string
		if err := rows.Scan(&name, &typ, &nullable, &def); err != nil {
			return nil, err
		}
		seen[name] = typ + " nullable=" + nullable + " default=" + def
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	want := "text nullable=NO default='" + issueAttrDefault + "'::text"
	var out []string
	for _, c := range issueAttrColumns {
		if got, ok := seen[c]; !ok {
			out = append(out, c+": missing")
		} else if got != want {
			out = append(out, c+": "+got)
		}
	}
	return out, nil
}

func TestIssueAttrColumns0426(t *testing.T) {
	pg, ok := drivers(t)["postgres"].(*Postgres)
	if !ok {
		t.Skip("SPOOL_TEST_PG_DSN unset")
	}
	ctx := context.Background()
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		faults, err := attrColumnFaults(ctx, tx)
		if err == nil && len(faults) > 0 {
			err = fmt.Errorf("columns: %s", strings.Join(faults, "; "))
		}
		return err
	}); err != nil {
		t.Fatal(err)
	}
	t.Logf("information_schema: %d columns text, NOT NULL, default %q", len(issueAttrColumns), issueAttrDefault)

	tid := newTenant(t, pg)
	in := Issue{Discussions: []string{uuid4()}, TenantID: tid, Title: "attr", TaskID: uuid4(), CreatedBy: "HUM-1"}
	got, err := pg.CreateIssue(ctx, in, time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}
	vals := make([]string, len(issueAttrColumns))
	dst := make([]any, len(vals))
	for i := range vals {
		dst[i] = &vals[i]
	}
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, `SELECT `+strings.Join(issueAttrColumns, ", ")+` FROM issues WHERE tenant_id = $1 AND number = $2`,
			tid, got.Number).Scan(dst...)
	}); err != nil {
		t.Fatal(err)
	}
	for i, v := range vals {
		if v != issueAttrDefault {
			t.Fatalf("%s = %q, want %q", issueAttrColumns[i], v, issueAttrDefault)
		}
	}
	t.Logf("created issue %d reads %q in all %d columns", got.Number, issueAttrDefault, len(vals))

	errRolledBack := errors.New("rolled back")
	err = pg.asOperator(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `ALTER TABLE issues ALTER COLUMN dod_deploy DROP NOT NULL`); err != nil {
			return err
		}
		faults, err := attrColumnFaults(ctx, tx)
		if err != nil {
			return err
		}
		if len(faults) != 1 || !strings.HasPrefix(faults[0], "dod_deploy: text nullable=YES") {
			return fmt.Errorf("red control: faults %q, want dod_deploy nullable", faults)
		}
		t.Logf("red control: %s", faults[0])
		return errRolledBack
	})
	if !errors.Is(err, errRolledBack) {
		t.Fatal(err)
	}
}
