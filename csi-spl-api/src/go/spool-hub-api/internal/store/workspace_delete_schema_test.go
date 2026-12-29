package store

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// rdb 0414 (spec 203 row B1, section 2.3 and 3.5, SPL-8979): the schema the
// workspace delete counts and journals through. Postgres only (the blind
// spots are RLS policies). Fixture data only; the cases log table names and
// counts, never a row's content.
//
// Red controls (spec 203 row B1), one fixture: 2 docs (1 open, 1
// restricted_to_human), 1 workspace_vendor_keys, 1 netvisor_settings, 1
// tax_snapshots row. Each count line reads docs/vendor_keys/netvisor/tax:
//   (1a) a plain operator_scope count reads 1/0/0/0;
//   (1b) the counter role with its permissive USING (true) policy ONLY (the
//        16 restrictive policies, 0414's 14, rdb 0443's and 0445's, put back as before, in a
//        rolled-back transaction) still reads 1/1/0/0, and the door refuses
//        to count there rather than read it;
//   (1c) with 0414's ALTER POLICY terms, spool_workspace_table_counts reads
//        2/1/1/1.
//   (2)  DELETE FROM demo_post_audit without app.workspace_delete = 'on'
//        fails; with it (operator scope) it succeeds.

// wsdCounterTerm is the leading term 0414 adds, as pg_get_expr prints it.
const wsdCounterTerm = "((CURRENT_USER = 'spool_workspace_counter'::name) OR "

// wsdBlind are the four tables the red controls read, in their order.
var wsdBlind = []string{"workspace_doc", "workspace_vendor_keys", "netvisor_settings", "tax_snapshots"}

func wsdPG(t *testing.T) *Postgres {
	t.Helper()
	pg, ok := drivers(t)["postgres"].(*Postgres)
	if !ok {
		t.Skip("SPOOL_TEST_PG_DSN unset")
	}
	return pg
}

// seedDeletionJournal writes one journal row for tenant, in the operator
// scope (crosstenant_test.go seeds every tenant table with it).
func seedDeletionJournal(ctx context.Context, pg *Postgres, tenant string) error {
	return pg.asOperator(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO workspace_deletion_journal (tenant_id, env, actor, status, before_counts)
			VALUES ($1, 'lde', 'test', 'in_progress', '{"messages": 1}')`, tenant)
		return err
	})
}

// wsdSeed is the row B1 fixture in a fresh tenant.
func wsdSeed(t *testing.T, pg *Postgres) string {
	t.Helper()
	ctx := context.Background()
	tid := newTenant(t, pg)
	if _, _, err := pg.DocCreateIn(ctx, tid, "", "open doc", "", "HUM-1"); err != nil {
		t.Fatal(err)
	}
	if _, _, err := pg.DocCreateRestricted(WithHuman(ctx, "HUM-1"), tid, "", "locked doc", "", "HUM-1"); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.execTenant(ctx, tid, vendorKeyInsert, tid, "claude"); err != nil {
		t.Fatal(err)
	}
	now := time.Now().UTC()
	if err := pg.NetvisorSetOwner(ctx, tid, "HUM-1", "operator", now); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.TaxIngest(ctx, tid, taxSnap(now, "m")); err != nil {
		t.Fatal(err)
	}
	if err := seedDeletionJournal(ctx, pg, tid); err != nil {
		t.Fatal(err)
	}
	return tid
}

// wsdLine reads the four blind tables of tenant in tx, as "a/b/c/d".
func wsdLine(ctx context.Context, tx pgx.Tx, tenant string) (string, error) {
	out := make([]string, len(wsdBlind))
	for i, tb := range wsdBlind {
		var n int
		if err := tx.QueryRow(ctx, `SELECT count(*) FROM `+pgx.Identifier{tb}.Sanitize()+` WHERE tenant_id = $1`, tenant).Scan(&n); err != nil {
			return "", fmt.Errorf("%s: %w", tb, err)
		}
		out[i] = fmt.Sprint(n)
	}
	return strings.Join(out, "/"), nil
}

// wsdDoor calls spool_workspace_table_counts(tenant) in tx: table -> count.
func wsdDoor(ctx context.Context, tx pgx.Tx, tenant string) (map[string]int64, error) {
	rows, err := tx.Query(ctx, `SELECT schema_name, table_name, row_count FROM spool_workspace_table_counts($1)`, tenant)
	if err != nil {
		return nil, err
	}
	out := map[string]int64{}
	err = scanRows(rows, func(r pgx.Rows) error {
		var schema, table string
		var n int64
		if err := r.Scan(&schema, &table, &n); err != nil {
			return err
		}
		out[table] = n
		return nil
	})
	return out, err
}

func wsdDoorLine(m map[string]int64) string {
	out := make([]string, len(wsdBlind))
	for i, tb := range wsdBlind {
		out[i] = fmt.Sprint(m[tb])
	}
	return strings.Join(out, "/")
}

// wsdUndoTerms puts every restrictive policy that names the counter back to
// its predicate before 0414 (the term stripped), inside tx. It returns how
// many it changed.
func wsdUndoTerms(ctx context.Context, tx pgx.Tx) (int, error) {
	rows, err := tx.Query(ctx, `SELECT c.relname, p.polname, pg_get_expr(p.polqual, p.polrelid)
		FROM pg_policy p JOIN pg_class c ON c.oid = p.polrelid
		WHERE NOT p.polpermissive AND pg_get_expr(p.polqual, p.polrelid) LIKE '%spool_workspace_counter%'`)
	if err != nil {
		return 0, err
	}
	type pol struct{ table, name, qual string }
	var pols []pol
	if err := scanRows(rows, func(r pgx.Rows) error {
		var p pol
		if err := r.Scan(&p.table, &p.name, &p.qual); err != nil {
			return err
		}
		pols = append(pols, p)
		return nil
	}); err != nil {
		return 0, err
	}
	for _, p := range pols {
		if !strings.HasPrefix(p.qual, wsdCounterTerm) || !strings.HasSuffix(p.qual, ")") {
			return 0, fmt.Errorf("%s.%s: unexpected predicate shape %q", p.table, p.name, p.qual)
		}
		orig := strings.TrimSuffix(strings.TrimPrefix(p.qual, wsdCounterTerm), ")")
		q := fmt.Sprintf(`ALTER POLICY %s ON %s USING (%s)`, pgx.Identifier{p.name}.Sanitize(), pgx.Identifier{p.table}.Sanitize(), orig)
		if _, err := tx.Exec(ctx, q); err != nil {
			return 0, fmt.Errorf("%s.%s: %w", p.table, p.name, err)
		}
	}
	return len(pols), nil
}

// wsdRolledBack runs fn in a transaction in the operator scope and always
// rolls it back.
func wsdRolledBack(ctx context.Context, t *testing.T, pg *Postgres, fn func(pgx.Tx) error) error {
	t.Helper()
	tx, err := pg.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	if _, err := tx.Exec(ctx, pgScopeOperator); err != nil {
		t.Fatal(err)
	}
	return fn(tx)
}

func TestWorkspaceDeleteCounterReadsBlindRows(t *testing.T) {
	pg := wsdPG(t)
	ctx := context.Background()
	tid := wsdSeed(t, pg)
	wsdSeed(t, pg) // a sibling with the same rows: 1c reads 4/2/2/2 if the door forgets the tenant
	// (1a) the plain operator scope count
	var plain string
	if err := pg.asOperator(ctx, func(tx pgx.Tx) (err error) { plain, err = wsdLine(ctx, tx, tid); return err }); err != nil {
		t.Fatal(err)
	}
	t.Logf("1a operator_scope count: %s", plain)
	if plain != "1/0/0/0" {
		t.Errorf("1a: plain operator_scope count reads %s, want 1/0/0/0 (the blind spots spec 203 2.3 names)", plain)
	}
	// (1b) the counter with its permissive policy only: the 0414 terms undone
	err := wsdRolledBack(ctx, t, pg, func(tx pgx.Tx) error {
		n, err := wsdUndoTerms(ctx, tx)
		if err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `SET LOCAL ROLE spool_workspace_counter`); err != nil {
			return err
		}
		line, err := wsdLine(ctx, tx, tid)
		if err != nil {
			return err
		}
		t.Logf("1b counter, permissive only (%d terms undone): %s", n, line)
		if n != 16 || line != "1/1/0/0" {
			t.Errorf("1b: %d terms undone, counter reads %s; want 16 and 1/1/0/0", n, line)
		}
		if _, err := tx.Exec(ctx, `RESET ROLE`); err != nil {
			return err
		}
		_, err = wsdDoor(ctx, tx, tid)
		t.Logf("1b door without the terms: %v", err)
		if err == nil || !strings.Contains(err.Error(), "would hide rows") {
			t.Errorf("1b: the door counted without the terms (err %v), want its fail-closed refusal", err)
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	// (1c) the door with the terms
	err = wsdRolledBack(ctx, t, pg, func(tx pgx.Tx) error {
		m, err := wsdDoor(ctx, tx, tid)
		if err != nil {
			return err
		}
		t.Logf("1c spool_workspace_table_counts: %s (%d rows)", wsdDoorLine(m), len(m))
		if got := wsdDoorLine(m); got != "2/1/1/1" {
			t.Errorf("1c: the door reads %s, want 2/1/1/1", got)
		}
		if _, ok := m["workspace_deletion_journal"]; ok {
			t.Error("1c: the door counts workspace_deletion_journal; the journal outlives its workspace")
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
}

// TestWorkspaceDeleteCounterDoorRefuses: the door counts only in the
// operator scope, only a sane workspace id, and puts the caller's scope
// GUCs back.
func TestWorkspaceDeleteCounterDoorRefuses(t *testing.T) {
	pg := wsdPG(t)
	ctx := context.Background()
	tid := newTenant(t, pg)
	err := pg.inTenant(ctx, tid, func(tx pgx.Tx) error {
		_, err := wsdDoor(ctx, tx, tid)
		return err
	})
	if code, _ := ns1aErr(t, err); code != "42501" {
		t.Errorf("tenant scope: %v, want 42501 operator scope only", err)
	}
	err = wsdRolledBack(ctx, t, pg, func(tx pgx.Tx) error { _, err := wsdDoor(ctx, tx, ""); return err })
	if code, _ := ns1aErr(t, err); code != "22023" {
		t.Errorf("empty workspace id: %v, want 22023", err)
	}
	err = wsdRolledBack(ctx, t, pg, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT set_config('app.channel_scope', 'ch-keep', true)`); err != nil {
			return err
		}
		if _, err := wsdDoor(ctx, tx, tid); err != nil {
			return err
		}
		var got string
		if err := tx.QueryRow(ctx, `SELECT current_setting('app.channel_scope', true)`).Scan(&got); err != nil {
			return err
		}
		if got != "ch-keep" {
			t.Errorf("the door left app.channel_scope = %q, want the caller's ch-keep", got)
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
}

// TestWorkspaceDeleteCounterCatalogue pins 0414's door: the function's
// owner is a NOLOGIN NOBYPASSRLS role this login does not inherit, PUBLIC
// has no EXECUTE, the role has no write grant, and exactly 16 restrictive
// policies name it (0414's 14, rdb 0443's account_transactions.owner_scope
// and rdb 0445's sql_query_audit.author_read).
func TestWorkspaceDeleteCounterCatalogue(t *testing.T) {
	pg := wsdPG(t)
	ctx := context.Background()
	for _, c := range []struct{ name, sql string }{
		{"one definer returning (schema_name, table_name, row_count), owned by the counter", `SELECT count(*) = 1 AND bool_and(p.prosecdef
				AND p.proretset AND pg_get_userbyid(p.proowner) = 'spool_workspace_counter'
				AND pg_get_function_result(p.oid) = 'TABLE(schema_name text, table_name text, row_count bigint)')
			FROM pg_proc p WHERE p.proname = 'spool_workspace_table_counts'`},
		{"owner NOLOGIN NOBYPASSRLS, not inherited by this login", `SELECT NOT r.rolcanlogin AND NOT r.rolbypassrls AND NOT r.rolsuper
				AND NOT pg_has_role(current_user, r.oid, 'USAGE')
			FROM pg_roles r WHERE r.rolname = 'spool_workspace_counter'`},
		{"PUBLIC has no EXECUTE", `SELECT NOT EXISTS (SELECT 1 FROM pg_proc p, aclexplode(p.proacl) a
				WHERE p.proname = 'spool_workspace_table_counts' AND a.grantee = 0)`},
		{"no write grant", `SELECT NOT EXISTS (SELECT 1 FROM information_schema.role_table_grants
				WHERE grantee = 'spool_workspace_counter' AND privilege_type <> 'SELECT')`},
		{"16 restrictive policies name the counter", `SELECT count(*) = 16 FROM pg_policy p
				WHERE NOT p.polpermissive AND pg_get_expr(p.polqual, p.polrelid) LIKE '%spool_workspace_counter%'`},
		{"a permissive counter policy on exactly the 9 tables no operator_scope read covers", `SELECT array_agg(c.relname::text ORDER BY c.relname) =
				ARRAY['account_transactions', 'netvisor_card_cost_lines', 'netvisor_forecast_items', 'netvisor_settings', 'netvisor_snapshots',
				      'saved_views', 'tax_documents', 'tax_snapshots', 'workspace_vendor_keys']
			FROM pg_policy p JOIN pg_class c ON c.oid = p.polrelid WHERE p.polname = 'workspace_counter_read'`},
		{"the journal: forced RLS, operator_scope only", `SELECT c.relrowsecurity AND c.relforcerowsecurity
				AND ARRAY(SELECT polname::text FROM pg_policy WHERE polrelid = c.oid ORDER BY 1) = ARRAY['operator_scope']
			FROM pg_class c WHERE c.oid = 'workspace_deletion_journal'::regclass`},
	} {
		var okc bool
		if err := pg.Pool().QueryRow(ctx, c.sql).Scan(&okc); err != nil {
			t.Fatalf("%s: %v", c.name, err)
		}
		if !okc {
			t.Errorf("rdb 0414 door: %s does not hold", c.name)
		}
	}
}

// TestWorkspaceDeleteDemoAuditGate is red control (2), and the door's
// bounds: no flag, the flag outside the operator scope, and an UPDATE with
// it are all refused.
func TestWorkspaceDeleteDemoAuditGate(t *testing.T) {
	pg := wsdPG(t)
	ctx := context.Background()
	tid := newTenant(t, pg)
	if _, err := pg.execTenant(ctx, tid, `INSERT INTO demo_post_audit (tenant_id, action, human_id, msg_id, body)
		VALUES ($1, 'post', 'HUM-1', $2::uuid, 'b')`, tid, uuid4()); err != nil {
		t.Fatal(err)
	}
	const del = `DELETE FROM demo_post_audit WHERE tenant_id = $1`
	const flag = `SELECT set_config('app.workspace_delete', 'on', true)`
	run := func(scope string, stmts ...string) (int64, error) {
		var n int64
		err := pgx.BeginFunc(ctx, pg.pool, func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, scope, scopeArgs(scope, tid)...); err != nil {
				return err
			}
			for _, s := range stmts[:len(stmts)-1] {
				if _, err := tx.Exec(ctx, s); err != nil {
					return err
				}
			}
			tag, err := tx.Exec(ctx, stmts[len(stmts)-1], tid)
			n = tag.RowsAffected()
			if err == nil {
				return errWsdRollback
			}
			return err
		})
		if errors.Is(err, errWsdRollback) {
			err = nil
		}
		return n, err
	}
	for _, c := range []struct {
		name  string
		scope string
		stmts []string
		ok    bool
	}{
		{"no flag (RED)", pgScopeOperator, []string{del}, false},
		{"flag in the tenant scope", pgScopeTenant, []string{flag, del}, false},
		{"flag, UPDATE", pgScopeOperator, []string{flag, `UPDATE demo_post_audit SET body = 'x' WHERE tenant_id = $1`}, false},
		{"flag in the operator scope (GREEN)", pgScopeOperator, []string{flag, del}, true},
	} {
		n, err := run(c.scope, c.stmts...)
		t.Logf("2 %s: rows=%d err=%v", c.name, n, err)
		if c.ok && (err != nil || n != 1) {
			t.Errorf("%s: rows=%d err=%v, want 1 row deleted", c.name, n, err)
		}
		var pe *pgconn.PgError
		if !c.ok && (err == nil || !errors.As(err, &pe) || !strings.Contains(pe.Message, "append-only")) {
			t.Errorf("%s: rows=%d err=%v, want the append-only refusal", c.name, n, err)
		}
	}
}

var errWsdRollback = errors.New("rollback")

// scopeArgs is the bind list of a scope statement.
func scopeArgs(scope, tenant string) []any {
	if scope == pgScopeTenant {
		return []any{tenant}
	}
	return nil
}

// TestWorkspaceDeleteOperatorAuditAction: 'delete_workspace' is a valid
// operator_audit action; CONTROL: a near miss still fails the check.
func TestWorkspaceDeleteOperatorAuditAction(t *testing.T) {
	pg := wsdPG(t)
	ctx := context.Background()
	tid := newTenant(t, pg)
	for _, c := range []struct {
		action string
		code   string
	}{{"delete_workspace", ""}, {"delete_workspaces", "23514"}} {
		err := wsdRolledBack(ctx, t, pg, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, `INSERT INTO operator_audit (at, tenant_id, actor_tenant, actor_hum, action)
				VALUES (now(), $1, 'op', 'HUM-1', $2)`, tid, c.action)
			return err
		})
		if code, _ := ns1aErr(t, err); code != c.code {
			t.Errorf("operator_audit action %q: %v, want SQLSTATE %q", c.action, err, c.code)
		}
	}
}
