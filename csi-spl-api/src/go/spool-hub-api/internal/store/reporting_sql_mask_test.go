package store

import (
	"context"
	"testing"
	"time"
)

// SPL-9928: the audit keeps a query's text, count and duration only when the
// plan check proved them safe (Shown); the zero value is masked.

// TestSQLPlanShownPerHuman: a plan the walk accepts is not shown when one of
// its nodes reads a per-human table, as once that table is opened (part 2).
func TestSQLPlanShownPerHuman(t *testing.T) {
	scan := func(rel string) map[string]any {
		return map[string]any{"Node Type": "Seq Scan", "Relation Name": rel, "Schema": "public"}
	}
	plan := func(rels ...string) any {
		var kids []any
		for _, r := range rels {
			kids = append(kids, scan(r))
		}
		return []any{map[string]any{"Plan": map[string]any{"Node Type": "Hash Join", "Plans": kids}}}
	}
	open := map[string]bool{"tenants": true, "account_transactions": true}
	if shown, err := planShown(plan("tenants", "account_transactions"), open); err != nil || shown {
		t.Errorf("join over the per-human table: shown=%v %v, want false", shown, err)
	}
	if shown, err := planShown(plan("tenants"), open); err != nil || !shown {
		t.Errorf("ordinary table: shown=%v %v, want true", shown, err)
	}
}

// TestSQLAuditMaskedRow (Postgres): AuditReportingSQL masks a row left at
// the zero Shown that still holds text, count and duration, and keeps a Shown row
// column by column; RunReportingSQL marks an accepted ordinary run Shown.
func TestSQLAuditMaskedRow(t *testing.T) {
	pg, a, _ := sqlTwoTenants(t)
	ctx := context.Background()
	at := time.Now().UTC().Truncate(time.Millisecond)
	row := ReportingSQLAudit{Tenant: a, Human: "HUM-8", Query: "SELECT 'cp-invented-9928'", At: at, Duration: 12 * time.Millisecond,
		Rows: 3, Truncated: true, Error: "query_error: near 'cp-invented-9928'", ErrCode: "query_error", ClientIP: "192.0.2.1"}
	for _, r := range []ReportingSQLAudit{row, func() ReportingSQLAudit { s := row; s.Human, s.Shown = "HUM-9", true; return s }()} {
		if err := pg.AuditReportingSQL(ctx, r); err != nil {
			t.Fatal(err)
		}
		var got ReportingSQLAudit
		var ms int64
		err := pg.queryRowTenant(ctx, a, `SELECT human_id, query_text, executed_at, duration_ms, row_count, truncated, error_message, client_ip
			FROM sql_query_audit WHERE human_id = $1`, []any{r.Human}, &got.Human, &got.Query, &got.At, &ms, &got.Rows, &got.Truncated, &got.Error, &got.ClientIP)
		if err != nil {
			t.Fatal(err)
		}
		got.Tenant, got.Duration, got.At, got.Shown = a, time.Duration(ms)*time.Millisecond, got.At.UTC(), r.Shown
		if r.Shown {
			got.ErrCode = r.ErrCode
		}
		if want := r.Masked(); got != want {
			t.Errorf("stored %+v, want %+v", got, want)
		}
	}
	if got := (ReportingSQLAudit{Error: "x: y"}).Masked().Error; got != "error" {
		t.Errorf("a row with no code keeps %q, want the fixed word", got)
	}
	if r, err := runSQL(t, pg, a, `SELECT count(*) FROM messages`); err != nil || !r.Shown {
		t.Errorf("accepted ordinary run: Shown=%v %v, want true", r.Shown, err)
	}
	if r, err := runSQL(t, pg, a, `SELECT 1 FROM pg_catalog.pg_class`); err == nil || r.Shown {
		t.Errorf("refused run: Shown=%v %v, want false and an error", r.Shown, err)
	}
}

// TestSQLNamedNotShown (Postgres; RED on 95309bc2f4, c-455 W1): a text that
// names a per-human table is not Shown when the planner prunes the scan;
// the relations come from Postgres's own resolution of the text. A pinned
// system catalog (pg_catalog) records no dependency, so it is not seen here;
// a per-human table is a user table and is never pinned.
func TestSQLNamedNotShown(t *testing.T) {
	pg, a, _ := sqlTwoTenants(t)
	for _, q := range []string{
		`WITH x AS (SELECT * FROM account_transactions WHERE amount = 4711.00) SELECT count(*) FROM messages`,
		`SELECT count(*) FROM messages WHERE false AND EXISTS (SELECT 1 FROM "account_transactions")`,
		`SELECT count(*) FROM messages LEFT JOIN public.account_transactions x ON false AND x.amount = 4711.00`,
		`SELECT count(*) FROM messages WHERE false AND EXISTS (SELECT 1 FROM U&"\0061ccount_transactions")`,
		`SELECT count(*) FROM messages WHERE tableoid <> 'account_transactions'::regclass`,
		`SELECT count(*) FROM messages WHERE false AND EXISTS (SELECT 1 FROM information_schema.tables)`,
	} {
		if r, err := runSQL(t, pg, a, q); err != nil || r.Shown {
			t.Errorf("%s: Shown=%v %v, want false and no error", q, r.Shown, err)
		}
	}
	if r, err := runSQL(t, pg, a, "SELECT count(*), count(*) FROM messages -- a trailing comment"); err != nil || !r.Shown {
		t.Errorf("ordinary run, two like-named columns and a comment: Shown=%v %v, want true", r.Shown, err)
	}
}
