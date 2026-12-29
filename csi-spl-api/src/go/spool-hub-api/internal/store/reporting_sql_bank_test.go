package store

import (
	"context"
	"errors"
	"testing"

	"github.com/jackc/pgx/v5"
)

// SPL-9928 part 2 (HUM-10, csitea d60edc91, ca7e2e00; rule 42924894): the SQL
// tab opens rdb 0443's account_transactions to the one human its rows name,
// enforced by the table's own owner_scope and the session's app.human_id.
// Postgres only; every value is invented (atOwner, atOther, atInsert).

// TestSQLAccountTransactionsByHuman: the named human reads its rows; another
// human of the same workspace, the same human in another workspace and no
// human read none of them, also through a CTE, a join and a subquery; the
// text cannot set the human; the setting does not stay on a pooled connection.
// RED CONTROL: on origin/master the owner's run is refused, "relation
// public.account_transactions is not open to the SQL tab".
func TestSQLAccountTransactionsByHuman(t *testing.T) {
	pg, a, b := sqlTwoTenants(t)
	ctx := context.Background()
	for _, r := range []struct{ tenant, human, key string }{{a, atOwner, "k-1"}, {a, atOwner, "k-2"}, {a, atOther, "k-3"}, {b, atOwner, "k-4"}} {
		if err := atRun(t, pg, true, atScopeHuman, []any{r.tenant, r.human}, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, atInsert, r.tenant, r.human, r.key)
			return err
		}); err != nil {
			t.Fatal(err)
		}
	}
	queries := []string{
		`SELECT count(*) FROM account_transactions WHERE owner_human_id = '` + atOwner + `'`,
		`WITH x AS (SELECT owner_human_id FROM account_transactions) SELECT count(*) FROM x JOIN tenants t ON true WHERE x.owner_human_id = '` + atOwner + `'`,
		`SELECT count(*) FROM (SELECT owner_human_id FROM public.account_transactions) s WHERE s.owner_human_id = '` + atOwner + `'`,
	}
	for _, c := range []struct{ tenant, human, want string }{{a, atOwner, "2"}, {a, atOther, "0"}, {b, atOwner, "1"}, {a, "", "0"}} {
		for _, q := range queries {
			r, err := pg.RunReportingSQL(ctx, c.tenant, c.human, q)
			if err != nil {
				t.Fatalf("human %q: %q: %v", c.human, q, err)
			}
			if got := one(t, r); got != c.want {
				t.Errorf("human %q in %s reads %s of %s's rows, want %s: %q", c.human, c.tenant, got, atOwner, c.want, q)
			}
		}
	}
	for _, q := range []string{`SELECT set_config('app.human_id', '` + atOwner + `', true)`,
		`SELECT count(*) FROM account_transactions WHERE set_config('app.human_id', '` + atOwner + `', true) IS NOT NULL`} {
		var refusal *ReportingSQLRefusal
		if _, err := pg.RunReportingSQL(ctx, a, atOther, q); !errors.As(err, &refusal) || refusal.Code != "forbidden_function" {
			t.Errorf("%q as %s: %v, want forbidden_function", q, atOther, err)
		}
	}
	for i := 0; i < 8; i++ {
		var h string
		if err := pg.queryRowTenant(ctx, a, `SELECT coalesce(current_setting('app.human_id', true), '')`, nil, &h); err != nil || h != "" {
			t.Fatalf("a pooled connection kept app.human_id %q (%v)", h, err)
		}
	}
}

// TestSQLHumanOpensOnlyAccountTransactions: with a human set, the open set is
// part 1's (sql_query_audit) plus account_transactions and nothing else; the
// Netvisor, hours and owner-only tables stay closed.
func TestSQLHumanOpensOnlyAccountTransactions(t *testing.T) {
	pg, a, _ := sqlTwoTenants(t)
	ctx := context.Background()
	err := pg.reportingSQLTx(ctx, a, atOwner, func(tx pgx.Tx) error {
		open, err := reportingSQLRelations(ctx, tx)
		if err != nil {
			return err
		}
		before := map[string]bool{}
		err = eachRow(ctx, tx, pgReportingSQLRelations, []any{reportingSQLSecretColumn, reportingSQLOwnerOnly, []string{"sql_query_audit"}}, func(r pgx.Rows) error {
			var name string
			err := r.Scan(&name)
			before[name] = true
			return err
		})
		for name := range open {
			if !before[name] && name != "account_transactions" {
				t.Errorf("%s is open now and was not with part 1's list", name)
			}
		}
		if len(open) != len(before)+1 || !open["account_transactions"] {
			t.Errorf("open %d tables, part 1 %d; want one more, account_transactions (%v)", len(open), len(before), open["account_transactions"])
		}
		for _, name := range []string{"netvisor_settings", "netvisor_snapshots", "hours_entries", "hours_entry_spans", "commit_human_time", "income_invoices"} {
			if open[name] {
				t.Errorf("%s is open with a human set", name)
			}
		}
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
}
