package hub_test

import (
	"context"
	"crypto/ed25519"
	"errors"
	"net/http"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/jackc/pgx/v5"
	"github.com/rs/zerolog"
)

// Spec 143 T032 (SPL-2789): POST /v1/reporting/sql. On Postgres
// (hub-pg.tst.sh) the real executor runs under RLS; on the memory store a
// stand-in answers the one query the tests send, for the tenant the hub
// passed, so the role, the guard, the tenant and the audit rules are proved
// on both. The executor's own red controls are store/reporting_sql_test.go.

const sqlPath = "/v1/reporting/sql"

// sqlStub is the memory store's stand-in for the executor and the audit.
type sqlStub struct {
	*store.Memory
	mu       sync.Mutex
	audits   []store.ReportingSQLAudit
	failNext bool
}

func (s *sqlStub) RunReportingSQL(_ context.Context, tenant, _, _ string) (store.ReportingSQLResult, error) {
	v := tenant
	return store.ReportingSQLResult{Columns: []store.ReportingSQLColumn{{Name: "tenant_id", Type: "text"}},
		Rows: [][]*string{{&v}}}, nil
}

func (s *sqlStub) AuditReportingSQL(_ context.Context, a store.ReportingSQLAudit) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.failNext {
		s.failNext = false
		return errors.New("audit down")
	}
	s.audits = append(s.audits, a)
	return nil
}

type sqlEnv struct {
	e         *env
	a, b      string
	whoA      map[string]string
	adminB    string
	stub      *sqlStub
	logs      *syncBuf
	auditRows func(tenant, human string) []string
}

// newSQLEnv makes workspaces A and B, one member per role in A, an admin
// in B.
func newSQLEnv(t *testing.T) sqlEnv {
	t.Helper()
	x := sqlEnv{a: newTenantID("sa"), b: newTenantID("sb"), whoA: map[string]string{}, logs: &syncBuf{}}
	x.e = rbacEnv(t, func(o *hub.Options) {
		o.Log = zerolog.New(x.logs)
		if m, ok := o.Store.(*store.Memory); ok {
			x.stub = &sqlStub{Memory: m}
			o.Store = x.stub
		}
	})
	ctx := context.Background()
	for _, id := range []string{x.a, x.b} {
		pub, _, _ := ed25519.GenerateKey(nil)
		if err := x.e.st.CreateTenant(ctx, store.Tenant{ID: id, RootPubKey: pub}); err != nil {
			t.Fatal(err)
		}
	}
	for _, r := range rbac.RoleIDs {
		x.whoA[r] = seat(t, x.e, x.a, r)
	}
	x.adminB = seat(t, x.e, x.b, rbac.Admin)
	x.auditRows = func(tenant, human string) []string { return x.stubAudits(tenant, human) }
	if pg, ok := x.e.st.(*store.Postgres); ok {
		x.auditRows = func(tenant, human string) []string { return pgAudits(t, pg, tenant, human) }
	}
	return x
}

func (x sqlEnv) stubAudits(tenant, human string) []string {
	x.stub.mu.Lock()
	defer x.stub.mu.Unlock()
	var out []string
	for _, a := range x.stub.audits {
		if a.Tenant == tenant && a.Human == human {
			out = append(out, a.Error)
		}
	}
	return out
}

// pgAudits reads human's audit rows in tenant's scope as human (rdb 0445), oldest first.
func pgAudits(t *testing.T, pg *store.Postgres, tenant, human string) []string {
	t.Helper()
	var out []string
	ctx := context.Background()
	err := pgx.BeginFunc(ctx, pg.Pool(), func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.human_id', $2, true)`, tenant, human); err != nil {
			return err
		}
		rows, err := tx.Query(ctx, `SELECT error_message FROM sql_query_audit WHERE human_id = $1 ORDER BY executed_at, audit_id`, human)
		if err != nil {
			return err
		}
		out, err = pgx.CollectRows(rows, pgx.RowTo[string])
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	return out
}

// TestReportingSQLRoute (T032 GATE): A's admin runs a SELECT and reads its
// own workspace only; the answer has the spec 3.7 shape; the attempt is
// audited in A and not in B.
func TestReportingSQLRoute(t *testing.T) {
	x := newSQLEnv(t)
	q := map[string]any{"query": "SELECT DISTINCT tenant_id FROM tenants;"}
	code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, x.whoA[rbac.Admin], q)
	if code != http.StatusOK {
		t.Fatalf("admin: %d %v", code, body)
	}
	cols, _ := body["columns"].([]any)
	rows, _ := body["rows"].([]any)
	if len(cols) != 1 || cols[0].(map[string]any)["name"] != "tenant_id" || len(rows) != 1 {
		t.Fatalf("shape: %v", body)
	}
	if got := rows[0].([]any)[0]; got != x.a {
		t.Fatalf("A's admin read tenant %v, want only %s", got, x.a)
	}
	if body["row_count"] != float64(1) || body["truncated"] != false || body["duration_ms"] == nil {
		t.Errorf("row_count/truncated/duration_ms: %v", body)
	}
	if got := x.auditRows(x.a, x.whoA[rbac.Admin]); len(got) != 1 || got[0] != "" {
		t.Errorf("A's audit of the run: %v, want one clean row", got)
	}
	if got := x.auditRows(x.b, x.whoA[rbac.Admin]); len(got) != 0 {
		t.Errorf("B's audit holds A's run: %v", got)
	}
	code, body = call(t, x.e, x.b, http.MethodPost, sqlPath, x.adminB, q)
	if rows, _ := body["rows"].([]any); code != http.StatusOK || len(rows) != 1 || rows[0].([]any)[0] != x.b {
		t.Errorf("B's admin: %d %v, want only %s", code, body, x.b)
	}
}

// TestReportingSQLOwner (SPL-9870): A's owner, who is no admin, runs the tab
// as an admin does: 200, A's rows only, one clean audit row. The same person
// is a developer in B: 403 there, audited in B.
// RED CONTROL (88b96ad69a): the owner got 403 admin_required.
func TestReportingSQLOwner(t *testing.T) {
	x := newSQLEnv(t)
	h, now := x.e.st.(store.Humans), time.Now()
	who := store.Identity{Provider: "google", Subject: "s-" + x.a, Email: x.a + "@example.com"}
	var owner string
	for tid, role := range map[string]string{x.a: rbac.BizOwner, x.b: rbac.Developer} {
		if err := h.PutInvite(context.Background(), store.Invite{TenantID: tid, Email: who.Email, Role: role,
			InvitedBy: store.AdmittedOperator, ExpiresAt: now.Add(time.Hour)}, now); err != nil {
			t.Fatal(err)
		}
		hum, err := h.Admit(context.Background(), who, tid, store.AdmitPolicy{}, now)
		if err != nil || (owner != "" && hum != owner) {
			t.Fatalf("admit to %s: %q %v, want one human in both", tid, hum, err)
		}
		owner = hum
	}
	q := map[string]any{"query": "SELECT DISTINCT tenant_id FROM tenants"}
	code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, owner, q)
	if rows, _ := body["rows"].([]any); code != http.StatusOK || len(rows) != 1 || rows[0].([]any)[0] != x.a {
		t.Errorf("A's owner: %d %v, want 200 and only %s", code, body, x.a)
	}
	if got := x.auditRows(x.a, owner); len(got) != 1 || got[0] != "" {
		t.Errorf("A's audit of the owner's run: %v, want one clean row", got)
	}
	if code, body := call(t, x.e, x.b, http.MethodPost, sqlPath, owner, q); code != http.StatusForbidden || body["error"] != "admin_required" {
		t.Errorf("A's owner as B's developer: %d %v, want 403 admin_required", code, body)
	}
	if got := x.auditRows(x.b, owner); len(got) != 1 || got[0] != "admin_required" {
		t.Errorf("B's audit of the refusal: %v, want one admin_required row", got)
	}
}

// TestReportingSQLNonAdmin (T032 RED CONTROL, spec red control
// "non-admin"): every role of A but admin and the owner (SPL-9870) gets 403
// admin_required, and the attempt is audited; no session is refused before
// any audit.
func TestReportingSQLNonAdmin(t *testing.T) {
	x := newSQLEnv(t)
	q := map[string]any{"query": "SELECT 1"}
	for _, role := range rbac.RoleIDs {
		code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, x.whoA[role], q)
		want := http.StatusForbidden
		if role == rbac.Admin || role == rbac.BizOwner {
			want = http.StatusOK
		}
		if code != want || (want == http.StatusForbidden && body["error"] != "admin_required") {
			t.Errorf("%s: %d %v, want %d", role, code, body, want)
		}
		if want == http.StatusOK {
			continue
		}
		if got := x.auditRows(x.a, x.whoA[role]); len(got) != 1 || got[0] != "admin_required" {
			t.Errorf("%s: audit %v, want one admin_required row", role, got)
		}
	}
	if code, _ := call(t, x.e, x.a, http.MethodPost, sqlPath, "", q); code != http.StatusUnauthorized && code != http.StatusForbidden {
		t.Errorf("no session: %d, want 401 or 403", code)
	}
	if code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, x.adminB, q); code != http.StatusForbidden {
		t.Errorf("B's admin in A: %d %v, want 403", code, body)
	}
}

// TestReportingSQLRefusals: the guard's refusals reach the admin with their
// codes, each one audited with its reason.
func TestReportingSQLRefusals(t *testing.T) {
	x := newSQLEnv(t)
	admin := x.whoA[rbac.Admin]
	cases := []struct{ q, code string }{
		{"SELECT 1; DROP TABLE messages;", "single_statement_only"},
		{"DELETE FROM messages", "read_only_violation"},
		{"DROP TABLE messages", "read_only_violation"},
		{"SET ROLE spool_hub", "read_only_violation"},
		{"SELECT set_config('app.rls_scope', 'operator', true)", "forbidden_function"},
	}
	for _, c := range cases {
		code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, admin, map[string]any{"query": c.q})
		if code != http.StatusBadRequest || body["error"] != c.code {
			t.Errorf("%q: %d %v, want 400 %s", c.q, code, body, c.code)
		}
	}
	got := x.auditRows(x.a, admin)
	if len(got) != len(cases) {
		t.Fatalf("audit rows %d, want %d: %v", len(got), len(cases), got)
	}
	if code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, admin, map[string]any{"sql": "SELECT 1"}); code != http.StatusBadRequest || body["error"] != "bad_json" {
		t.Errorf("unknown field: %d %v, want bad_json", code, body)
	}
}

// TestReportingSQLAuditFirst (memory store only): a result whose audit row
// cannot be written is withheld (500 audit_failed).
func TestReportingSQLAuditFirst(t *testing.T) {
	x := newSQLEnv(t)
	if x.stub == nil {
		t.Skip("the stand-in fails the audit write; Postgres does not on demand")
	}
	x.stub.failNext = true
	code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, x.whoA[rbac.Admin], map[string]any{"query": "SELECT 1"})
	if code != http.StatusInternalServerError || body["error"] != "audit_failed" || body["rows"] != nil {
		t.Fatalf("audit down: %d %v, want 500 audit_failed and no rows", code, body)
	}
}

// TestReportingSQLOwnQueries (SPL-9928, rdb 0445; owner HUM-10 msg
// 1addb33c): admin A runs a query with a marker; a second admin B and the
// owner C of the same workspace read sql_query_audit through the route and
// see none of A's rows; A reads its own row, every column.
// RED CONTROL: on master B and C read A's row.
func TestReportingSQLOwnQueries(t *testing.T) {
	x := newSQLEnv(t)
	if x.stub != nil {
		t.Skip("the stand-in runs no SQL; Postgres (hub-pg.tst.sh) runs this")
	}
	adminA, adminB, ownerC := x.whoA[rbac.Admin], seat(t, x.e, x.a, rbac.Admin), x.whoA[rbac.BizOwner]
	marker := "SELECT 'spl9928-" + x.a + "'"
	if code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, adminA, map[string]any{"query": marker}); code != http.StatusOK {
		t.Fatalf("A's marker run: %d %v", code, body)
	}
	read := `SELECT human_id, query_text, error_message, row_count FROM sql_query_audit WHERE query_text LIKE '%spl9928-%'`
	for who, h := range map[string]string{"admin B": adminB, "owner C": ownerC} {
		code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, h, map[string]any{"query": read})
		if rows, _ := body["rows"].([]any); code != http.StatusOK || len(rows) != 0 {
			t.Errorf("%s reads %d of A's rows (%d %v), want 200 and none", who, len(rows), code, body)
		}
	}
	code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, adminA, map[string]any{"query": read})
	rows, _ := body["rows"].([]any)
	if code != http.StatusOK || len(rows) != 1 {
		t.Fatalf("A reads its own row: %d %v, want 200 and one row", code, body)
	}
	if r := rows[0].([]any); r[0] != adminA || r[1] != marker || r[2] != "" || r[3] != "1" {
		t.Errorf("A's own row %v, want %s, the marker, no error, 1 row", r, adminA)
	}
}

// The values TestReportingSQLBankRows stores and queries, all invented. Each
// is too long to turn up by chance (SPL-10050): the access log writes a
// request's time as a float of ms ("dur":2.003 holds "2.00") and a random
// base64url request id (which can hold "k-1").
const (
	bankLit     = "spl9928-lit"
	bankAccount = "spl9928-acct-70415"
	bankTxn1    = "spl9928-txn-70416"
	bankTxn2    = "spl9928-txn-70417"
	bankAmount1 = "73105928.46"
	bankAmount2 = "91640385.72"
)

// bankLogLeaks returns one entry per log line that carries a value of the
// bank rows or the query literal: what it carries, and the line with every
// such value cut out, so the failure names the line and repeats no value.
func bankLogLeaks(logs string) []string {
	needles := []struct{ name, value string }{
		{"query literal", bankLit}, {"account number", bankAccount},
		{"transaction key 1", bankTxn1}, {"transaction key 2", bankTxn2},
		{"amount 1", bankAmount1}, {"amount 2", bankAmount2},
	}
	var out []string
	for _, line := range strings.Split(logs, "\n") {
		var names []string
		for _, n := range needles {
			if strings.Contains(line, n.value) {
				names = append(names, n.name)
				line = strings.ReplaceAll(line, n.value, "[cut]")
			}
		}
		if len(names) > 0 {
			out = append(out, strings.Join(names, ", ")+": "+line)
		}
	}
	return out
}

// TestBankLogLeaksControl (SPL-10050): an access-log line whose time or
// request id holds a short number is no leak; a line with a stored value or
// the query literal is one, named, with the value cut out.
// RED CONTROL: the old needles "2.00" and "k-1" hit the first two lines.
func TestBankLogLeaksControl(t *testing.T) {
	for _, c := range []struct{ line, want string }{
		{`{"level":"info","request_id":"q3Zk0a9XbYc","path":"/v1/reporting/sql","status":200,"dur":2.003,"message":"http"}`, ""},
		{`{"level":"info","request_id":"q3k-1a9XbYc","path":"/v1/reporting/sql","status":200,"dur":12.0049,"message":"http"}`, ""},
		{`{"amount":"` + bankAmount2 + `","message":"x"}`, `amount 2: {"amount":"[cut]","message":"x"}`},
		{`{"amount":` + bankAmount1 + `,"txn":"` + bankTxn1 + `"}`, `transaction key 1, amount 1: {"amount":[cut],"txn":"[cut]"}`},
		{`{"error":"at or near '` + bankLit + `'"}`, `query literal: {"error":"at or near '[cut]'"}`},
		{`{"txn":"` + bankTxn2 + `","acct":"` + bankAccount + `"}`, `account number, transaction key 2: {"txn":"[cut]","acct":"[cut]"}`},
	} {
		if got := strings.Join(bankLogLeaks("first line\n"+c.line+"\n"), "\n"); got != c.want {
			t.Errorf("bankLogLeaks(%s) = %q, want %q", c.line, got, c.want)
		}
	}
}

// TestReportingSQLBankRows (SPL-9928 part 2; HUM-10, csitea d60edc91,
// ca7e2e00; rule 42924894): the owner C reads the account_transactions rows
// that name C; a second owner D and an admin of the same workspace read none.
// The log rows of C's run that succeeds and of C's run that is refused are
// read by C alone; the server log carries no literal or value of a query.
// Every value is invented.
// RED CONTROL: on origin/master C's run is 400 forbidden_relation.
func TestReportingSQLBankRows(t *testing.T) {
	x := newSQLEnv(t)
	pg, ok := x.e.st.(*store.Postgres)
	if !ok {
		t.Skip("the stand-in runs no SQL; Postgres (hub-pg.tst.sh) runs this")
	}
	ownerC, ownerD, admin := x.whoA[rbac.BizOwner], seat(t, x.e, x.a, rbac.BizOwner), x.whoA[rbac.Admin]
	ctx := context.Background()
	err := pgx.BeginFunc(ctx, pg.Pool(), func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.human_id', $2, true)`, x.a, ownerC); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `INSERT INTO account_transactions (tenant_id, owner_human_id, bank, account_number, transaction_key, booking_date, amount)
			VALUES ($1, $2, 'bank-x', $3, $4, DATE '2026-01-02', $5::text::numeric), ($1, $2, 'bank-x', $3, $6, DATE '2026-01-03', $7::text::numeric)`,
			x.a, ownerC, bankAccount, bankTxn1, bankAmount1, bankTxn2, bankAmount2)
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	read := map[string]any{"query": "SELECT transaction_key, amount FROM account_transactions ORDER BY transaction_key"}
	for who, h := range map[string]string{"owner C": ownerC, "owner D": ownerD, "admin": admin} {
		want := 0
		if h == ownerC {
			want = 2
		}
		if code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, h, read); code != http.StatusOK || len(body["rows"].([]any)) != want {
			t.Errorf("%s: %d %v, want 200 and %d rows", who, code, body, want)
		}
	}
	if code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, ownerC, map[string]any{"query": "SELECT count(*) FROM netvisor_settings"}); code != http.StatusBadRequest || body["error"] != "forbidden_relation" {
		t.Errorf("C's netvisor_settings run: %d %v, want 400 forbidden_relation", code, body)
	}
	if code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, ownerC, map[string]any{"query": "SELECT 1 '" + bankLit + "'"}); code != http.StatusBadRequest {
		t.Errorf("C's syntax error: %d %v, want 400", code, body)
	}
	if got := x.auditRows(x.a, ownerC); len(got) != 3 || got[0] != "" || got[1] == "" || got[2] == "" {
		t.Errorf("C's own log rows %v, want the clean run, then the two refusals", got)
	}
	if !x.logs.contains(`"message":"reporting.sql"`) {
		t.Fatal("CONTROL: the server log holds no reporting.sql line: the search below proves nothing")
	}
	for _, leak := range bankLogLeaks(x.logs.String()) {
		t.Errorf("the server log carries a value of a query or a row: %s", leak)
	}
	logQ := map[string]any{"query": "SELECT count(*) FROM sql_query_audit WHERE human_id = '" + ownerC + "'"}
	for who, h := range map[string]string{"owner D": ownerD, "admin": admin} {
		if code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, h, logQ); code != http.StatusOK || body["rows"].([]any)[0].([]any)[0] != "0" {
			t.Errorf("%s reads C's log rows: %d %v, want 0", who, code, body)
		}
	}
}
