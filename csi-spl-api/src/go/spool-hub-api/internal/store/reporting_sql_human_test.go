package store

import (
	"context"
	"errors"
	"testing"

	"github.com/jackc/pgx/v5"
)

// SPL-9928 (spec 143, HUM-10 csitea d60edc91): the SQL tab runs as the
// session's human, so it opens account_transactions to the human named on
// its rows, and to no one else. Postgres only (hub-pg.tst.sh). Every value
// is invented: no real bank, account, amount or human (atOwner, atOther and
// atInsert are account_transactions_test.go's).

// atSeed files one row of human in tenant.
func atSeed(t *testing.T, pg *Postgres, tenant, human, key string) {
	t.Helper()
	ctx := context.Background()
	if err := pgx.BeginFunc(ctx, pg.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, atScopeHuman, tenant, human); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, atInsert, tenant, human, key)
		return err
	}); err != nil {
		t.Fatal(err)
	}
}

// TestSQLAccountTransactionsByHuman (RED on the code before SPL-9928:
// "relation account_transactions is not open to the SQL tab"): the owner of
// the rows reads them; another member of the same workspace, the tab with
// no human and the same human in another workspace read 0 rows.
func TestSQLAccountTransactionsByHuman(t *testing.T) {
	pg, a, b := sqlTwoTenants(t)
	atSeed(t, pg, a, atOwner, "k-sql-1")
	atSeed(t, pg, a, atOwner, "k-sql-2")
	atSeed(t, pg, b, atOther, "k-sql-b")
	const q = `SELECT count(*) FROM account_transactions`
	for name, c := range map[string]struct{ tenant, human, want string }{
		"the owner of the rows":          {a, atOwner, "2"},
		"another member, same tenant":    {a, atOther, "0"},
		"no human":                       {a, "", "0"},
		"the owner in another tenant":    {b, atOwner, "0"},
		"B's own human sees its own row": {b, atOther, "1"},
	} {
		r, err := pg.RunReportingSQL(context.Background(), c.tenant, c.human, q)
		if err != nil {
			t.Errorf("%s: %v", name, err)
			continue
		}
		if got := one(t, r); got != c.want {
			t.Errorf("%s: %s rows, want %s", name, got, c.want)
		}
	}
	r, err := pg.RunReportingSQL(context.Background(), a, atOwner,
		`SELECT owner_human_id, amount FROM account_transactions WHERE tenant_id = '`+b+`'`)
	if err != nil || len(r.Rows) != 0 {
		t.Errorf("the owner naming B's rows: %d rows %v, want 0", len(r.Rows), err)
	}
}

// TestSQLHumanCannotBeSetByQuery: the text cannot change app.human_id.
// set_config is off the function list (the plan check refuses it here, the
// hub's lexer too: hub TestSQLStaticGuard), and SET is no plannable read
// (the lexer's read_only_violation; here Postgres's own syntax error).
// CONTROL: in the envelope with the plan check bypassed, the same
// set_config reads another member's rows, so the list is what stops it.
func TestSQLHumanCannotBeSetByQuery(t *testing.T) {
	pg, a, _ := sqlTwoTenants(t)
	atSeed(t, pg, a, atOwner, "k-set-1")
	ctx := context.Background()
	const lift = `SELECT set_config('app.human_id', '` + atOwner + `', true), (SELECT count(*) FROM account_transactions)`
	var set string
	var n int64
	err := pg.reportingSQLTx(ctx, a, atOther, func(tx pgx.Tx) error { return tx.QueryRow(ctx, lift).Scan(&set, &n) })
	if err != nil || n != 1 {
		t.Fatalf("control: bypassed envelope read %d of the owner's rows (%v); want 1, or this test proves nothing", n, err)
	}
	var ref *ReportingSQLRefusal
	if _, err := pg.RunReportingSQL(ctx, a, atOther, lift); !errors.As(err, &ref) || ref.Code != "forbidden_function" || ref.Name != "set_config" {
		t.Errorf("set_config through the tab: %v, want forbidden_function set_config", err)
	}
	var qe *ReportingSQLQueryError
	if _, err := pg.RunReportingSQL(ctx, a, atOther, `SET app.human_id = '`+atOwner+`'`); !errors.As(err, &qe) {
		t.Errorf("SET through the tab: %v, want a query error", err)
	}
}

// TestSQLHumanOpensNoOtherTable: with a human set, every other per-member
// or per-human table stays refused (the Netvisor and hours tables among
// them), and the open set holds exactly one table with such a policy.
func TestSQLHumanOpensNoOtherTable(t *testing.T) {
	pg, a, _ := sqlTwoTenants(t)
	ctx := context.Background()
	for _, rel := range []string{"netvisor_settings", "netvisor_snapshots", "netvisor_forecast_items",
		"netvisor_card_cost_lines", "hours_entries", "hours_entry_spans", "commit_human_time",
		"member_hourly_prices", "tax_documents", "income_invoices"} {
		var ref *ReportingSQLRefusal
		_, err := pg.RunReportingSQL(ctx, a, atOwner, `SELECT count(*) FROM `+rel)
		if !errors.As(err, &ref) || ref.Code != "forbidden_relation" || ref.Name != "public."+rel {
			t.Errorf("%s with a human set: %v, want forbidden_relation", rel, err)
		}
	}
	var open []string
	err := pg.reportingSQLTx(ctx, a, atOwner, func(tx pgx.Tx) error {
		set, err := reportingSQLRelations(ctx, tx)
		if err != nil {
			return err
		}
		rows, err := tx.Query(ctx, `SELECT DISTINCT c.relname FROM pg_policy p JOIN pg_class c ON c.oid = p.polrelid
			WHERE coalesce(pg_get_expr(p.polqual, p.polrelid), '') || coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '')
			      ~ 'app\.(member_id|person_id|human_id)'`)
		if err != nil {
			return err
		}
		names, err := pgx.CollectRows(rows, pgx.RowTo[string])
		for _, n := range names {
			if set[n] {
				open = append(open, n)
			}
		}
		return err
	})
	if err != nil || len(open) != 1 || open[0] != "account_transactions" {
		t.Fatalf("per-human tables open to the tab: %v (%v), want only account_transactions", open, err)
	}
}
