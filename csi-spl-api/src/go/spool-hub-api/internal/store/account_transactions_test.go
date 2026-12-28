package store

import (
	"context"
	"errors"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// rdb 0443 (spec 125 section 12, SPL-9927): account_transactions under the
// 0255 shape, tenant_scope plus a RESTRICTIVE owner_scope. Postgres only,
// as the hub's runtime login (DML grants, not the owner). Every value here is
// invented: no real bank, account, amount or human.

const (
	atOwner = "HUM-9101" // invented: the human named on the rows
	atOther = "HUM-9102" // invented: another member of the same workspace
	// atScopeHuman is the tenant scope plus app.human_id, the scope the
	// owner_scope policy reads (the same text as pgScopeNetvisorOwner).
	atScopeHuman = `SELECT set_config('app.tenant_id', $1, true), set_config('app.human_id', $2, true)`
	atInsert     = `INSERT INTO account_transactions (tenant_id, owner_human_id, bank, account_number,
		transaction_key, booking_date, amount) VALUES ($1, $2, 'bank-x', 'acct-1', $3, DATE '2026-01-02', 1.00)`
)

// atRun runs fn as rt in one transaction under scope; commit keeps it.
func atRun(t *testing.T, rt *Postgres, commit bool, scope string, args []any, fn func(pgx.Tx) error) error {
	t.Helper()
	ctx := context.Background()
	tx, err := rt.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	if _, err := tx.Exec(ctx, scope, args...); err != nil {
		t.Fatal(err)
	}
	if err := fn(tx); err != nil {
		return err
	}
	if commit {
		return tx.Commit(ctx)
	}
	return nil
}

// atReadWrite counts the rows scope reads, and the rows its UPDATE and
// DELETE of every row touch (rolled back).
func atReadWrite(t *testing.T, rt *Postgres, scope string, args ...any) (read, upd, del int64) {
	t.Helper()
	ctx := context.Background()
	err := atRun(t, rt, false, scope, args, func(tx pgx.Tx) error {
		if err := tx.QueryRow(ctx, `SELECT count(*) FROM account_transactions`).Scan(&read); err != nil {
			return err
		}
		u, err := tx.Exec(ctx, `UPDATE account_transactions SET message = 'x'`)
		if err != nil {
			return err
		}
		d, err := tx.Exec(ctx, `DELETE FROM account_transactions`)
		upd, del = u.RowsAffected(), d.RowsAffected()
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	return read, upd, del
}

// TestAccountTransactionsRLS: the named human reads and writes the row of
// its workspace; another member, the tenant with no human, the owner's id in
// another workspace, the operator scope (also with the human) and no scope
// read 0 rows, touch 0 rows, and may not file a row under the owner.
func TestAccountTransactionsRLS(t *testing.T) {
	pg := rlsStore(t)
	rt, _ := runtimeStore(t)
	ctx := context.Background()
	a, b := newTenant(t, pg), newTenant(t, pg)
	if err := atRun(t, rt, true, atScopeHuman, []any{a, atOwner}, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, atInsert, a, atOwner, "k-1")
		return err
	}); err != nil {
		t.Fatalf("the owner files its row: %v", err)
	}
	if r, u, d := atReadWrite(t, rt, atScopeHuman, a, atOwner); r != 1 || u != 1 || d != 1 {
		t.Fatalf("control: the owner reads %d, updates %d, deletes %d of its row, want 1 each", r, u, d)
	}
	none := map[string]struct {
		scope  string
		args   []any
		tenant string
	}{
		"another member":       {atScopeHuman, []any{a, atOther}, a},
		"no human set":         {pgScopeTenant, []any{a}, a},
		"empty human":          {atScopeHuman, []any{a, ""}, a},
		"owner, other tenant":  {atScopeHuman, []any{b, atOwner}, a},
		"operator":             {pgScopeOperator, nil, a},
		"operator + the human": {`SELECT set_config('app.rls_scope', 'operator', true), set_config('app.human_id', $1, true)`, []any{atOwner}, a},
		"no scope":             {`SELECT 1`, nil, a},
	}
	for name, c := range none {
		if r, u, d := atReadWrite(t, rt, c.scope, c.args...); r != 0 || u != 0 || d != 0 {
			t.Errorf("%s: reads %d, updates %d, deletes %d row(s), want 0", name, r, u, d)
		}
		err := atRun(t, rt, false, c.scope, c.args, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, atInsert, c.tenant, atOwner, "k-"+name)
			return err
		})
		var pe *pgconn.PgError
		if !errors.As(err, &pe) || pe.Code != "42501" {
			t.Errorf("%s: filing a row under the owner = %v, want 42501", name, err)
		}
	}
}

// atHandDDL puts the table back as the hand DDL of prd left it before rdb
// 0443 (no counter grant, no counter policy, owner_scope without its term).
const atHandDDL = `REVOKE SELECT ON account_transactions FROM spool_workspace_counter;
	DROP POLICY workspace_counter_read ON account_transactions;
	ALTER POLICY owner_scope ON account_transactions
		USING (owner_human_id = NULLIF(current_setting('app.human_id', true), ''))`

// TestAccountTransactionsDeleteCount: the workspace delete's counting door
// (rdb 0414) counts the owner's row. CONTROL (the prd state before 0443,
// rolled back): with the hand DDL alone the door refuses every count.
func TestAccountTransactionsDeleteCount(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	a := newTenant(t, pg)
	if err := pgx.BeginFunc(ctx, pg.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, atScopeHuman, a, atOwner); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, atInsert, a, atOwner, "k-count")
		return err
	}); err != nil {
		t.Fatal(err)
	}
	err := wsdRolledBack(ctx, t, pg, func(tx pgx.Tx) error {
		m, err := wsdDoor(ctx, tx, a)
		if err == nil && m["account_transactions"] != 1 {
			t.Errorf("the door counts %d account_transactions row(s), want 1", m["account_transactions"])
		}
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	err = wsdRolledBack(ctx, t, pg, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, atHandDDL); err != nil {
			t.Fatal(err)
		}
		_, err := wsdDoor(ctx, tx, a)
		return err
	})
	if err == nil || !strings.Contains(err.Error(), "account_transactions") || !strings.Contains(err.Error(), "would hide rows") {
		t.Errorf("control is void: with the hand DDL alone the door = %v, want its refusal naming account_transactions", err)
	}
}
