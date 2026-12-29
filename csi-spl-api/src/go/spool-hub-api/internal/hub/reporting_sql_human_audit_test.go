package hub_test

import (
	"context"
	"net/http"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/jackc/pgx/v5"
)

// SPL-9928 W1 (HUM-10 rule 42924894: finance data is for him alone, by id):
// a run that names or reads a table of the tab's per-human list keeps, in
// sql_query_audit, the human, the time and the outcome only, so another
// admin of the workspace learns neither its text nor its row count.
// Postgres only (hub-pg.tst.sh); every value is invented.

// humanAuditLeak is the invented literal the owner's queries carry.
const humanAuditLeak = "cp-invented-9928"

// humanAuditSeed files n invented rows of human in tenant.
func humanAuditSeed(t *testing.T, pg *store.Postgres, tenant, human string, n int) {
	t.Helper()
	ctx := context.Background()
	for i := range n {
		if err := pgx.BeginFunc(ctx, pg.Pool(), func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.human_id', $2, true)`, tenant, human); err != nil {
				return err
			}
			_, err := tx.Exec(ctx, `INSERT INTO account_transactions (tenant_id, owner_human_id, bank, account_number, transaction_key, booking_date, amount, counterparty_name)
				VALUES ($1, $2, 'bank-x', 'acct-x', $3, '2026-01-01', $4, $5)`, tenant, human, "k-audit-"+string(rune('a'+i)), -100*(i+1), humanAuditLeak)
			return err
		}); err != nil {
			t.Fatal(err)
		}
	}
}

// humanAuditEnv is the Postgres sqlEnv with the owner's rows and a second
// admin of the same workspace.
func humanAuditEnv(t *testing.T) (x sqlEnv, owner, other string) {
	t.Helper()
	x = newSQLEnv(t)
	pg, ok := x.e.st.(*store.Postgres)
	if !ok {
		t.Skip("Postgres only: the per-human table and its audit (hub-pg.tst.sh)")
	}
	owner, other = x.whoA[rbac.Admin], seat(t, x.e, x.a, rbac.Admin)
	humanAuditSeed(t, pg, x.a, owner, 3)
	return x, owner, other
}

// auditSeenBy is what admin reads of human's audit rows through the tab:
// one "text|row_count|truncated|error|has_time" line per row.
func auditSeenBy(t *testing.T, x sqlEnv, admin, human string) []string {
	t.Helper()
	code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, admin, map[string]any{"query": `SELECT concat_ws('|', query_text, row_count, truncated, error_message, executed_at IS NOT NULL)
		FROM sql_query_audit WHERE human_id = '` + human + `' ORDER BY executed_at, audit_id`})
	if code != http.StatusOK {
		t.Fatalf("audit read: %d %v", code, body)
	}
	var out []string
	for _, r := range body["rows"].([]any) {
		out = append(out, r.([]any)[0].(string))
	}
	return out
}

// TestReportingSQLHumanAuditMasked (RED on 1491650c4a: the second admin
// read the owner's text with its literal and row_count 2): the owner reads
// his rows; the second admin reads, of each such run, the masked text, row
// count 0 and the time, nothing more; a run on another table keeps its
// text and count.
func TestReportingSQLHumanAuditMasked(t *testing.T) {
	x, owner, other := humanAuditEnv(t)
	for _, q := range []string{
		`SELECT amount FROM account_transactions WHERE counterparty_name = '` + humanAuditLeak + `' AND amount < -150`,
		`WITH t AS (SELECT amount FROM "public"."account_transactions") SELECT count(*) FROM t WHERE '` + humanAuditLeak + `' <> ''`,
		`SELECT t.tenant_id FROM tenants t JOIN PUBLIC.Account_Transactions a ON a.tenant_id = t.tenant_id WHERE a.counterparty_name = '` + humanAuditLeak + `'`,
	} {
		if code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, owner, map[string]any{"query": q}); code != http.StatusOK {
			t.Fatalf("owner %q: %d %v", q, code, body)
		}
	}
	code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, owner, map[string]any{"query": `SELECT amount FROM account_transactions WHERE counterparty_name = '` + humanAuditLeak + `'`})
	if code != http.StatusOK || len(body["rows"].([]any)) != 3 {
		t.Fatalf("the owner reads his own rows: %d %v, want 3 rows", code, body)
	}
	want := store.ReportingSQLMaskedQuery + "|0|f||t"
	seen := auditSeenBy(t, x, other, owner)
	if len(seen) != 4 {
		t.Fatalf("the owner's audit rows: %d, want 4 (his id kept): %v", len(seen), seen)
	}
	for _, s := range seen {
		if s != want {
			t.Errorf("another admin reads %q, want %q", s, want)
		}
	}
	const plain = `SELECT 1 FROM tenants LIMIT 0`
	if code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, other, map[string]any{"query": plain}); code != http.StatusOK {
		t.Fatalf("other admin: %d %v", code, body)
	}
	got := auditSeenBy(t, x, owner, other)
	if n := len(got); n != 2 || got[1] != plain+"|0|f||t" || !strings.HasSuffix(got[0], "ORDER BY executed_at, audit_id|4|f||t") {
		t.Errorf("a run on no per-human table keeps its text and count: %v", got)
	}
}

// TestReportingSQLHumanAuditFailed: a run that names the table and is
// refused (the lexer, the plan check) or fails in Postgres keeps only the
// outcome's code; neither its text nor Postgres's message, which can echo
// the owner's literal, reaches the audit.
func TestReportingSQLHumanAuditFailed(t *testing.T) {
	x, owner, other := humanAuditEnv(t)
	cases := []struct{ q, code string }{
		{`SELECT nosuch_` + strings.ReplaceAll(humanAuditLeak, "-", "_") + ` FROM account_transactions`, "syntax_error"},
		{`SELECT amount FROM account_transactions WHERE counterparty_name = '` + humanAuditLeak + `' AND amount = 'x'`, "query_error"},
		{`SELECT set_config('app.human_id', '` + humanAuditLeak + `', true) FROM ACCOUNT_TRANSACTIONS`, "forbidden_function"},
		{`SELECT amount FROM account_transactions a, pg_catalog.pg_class c WHERE a.counterparty_name = '` + humanAuditLeak + `'`, "forbidden_relation"},
	}
	for _, c := range cases {
		if code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, owner, map[string]any{"query": c.q}); code < 400 || body["error"] != c.code {
			t.Fatalf("%q: %d %v, want %s", c.q, code, body, c.code)
		}
	}
	seen := auditSeenBy(t, x, other, owner)
	if len(seen) != len(cases) {
		t.Fatalf("the owner's audit rows: %d, want %d: %v", len(seen), len(cases), seen)
	}
	for i, s := range seen {
		if want := store.ReportingSQLMaskedQuery + "|0|f|" + cases[i].code + "|t"; s != want {
			t.Errorf("another admin reads %q, want %q", s, want)
		}
	}
}
