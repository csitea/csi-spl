package hub_test

import (
	"encoding/json"
	"net/http"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgconn"
	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9928 (HUM-10 rule 42924894: finance data is for him alone, by id):
// every admin of a workspace reads its sql_query_audit, so a row keeps the
// query's text, count and duration only when the plan check proved them
// safe; any other way to fail is masked by itself. Every value is invented.
const maskMarker = "cp-invented-9928"

// auditSeenBy is what admin reads of human's audit rows through the tab:
// "text|row_count|duration_ms|truncated|error|has_time|client_ip" per row.
func auditSeenBy(t *testing.T, x sqlEnv, admin, human string) []string {
	t.Helper()
	code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, admin, map[string]any{"query": `SELECT concat_ws('|', query_text,
		row_count, duration_ms, truncated, error_message, executed_at IS NOT NULL, client_ip)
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

// TestReportingSQLAuditMasked (Postgres, hub-pg.tst.sh; RED on c8d6619b14:
// a second admin read every text below with its marker): of each refused
// run he reads the human, the time and the error code, no text, count or
// duration; an accepted run on an ordinary table keeps its whole row.
func TestReportingSQLAuditMasked(t *testing.T) {
	x := newSQLEnv(t)
	if !x.onPostgres() {
		t.Skip("the plan check and the audit table are Postgres's (hub-pg.tst.sh)")
	}
	first, dev, other, m := x.whoA[rbac.Admin], x.whoA[rbac.Developer], seat(t, x.e, x.a, rbac.Admin), maskMarker
	cases := []struct{ as, q, code string }{
		{first, `SELECT amount FROM U&"\0061ccount_transactions" WHERE counterparty_name = '` + m + `' AND amount < -150`, "bad_query"},
		{first, `SELECT amount FROM account_transaction WHERE counterparty_name = '` + m + `'`, "syntax_error"},
		{first, `SELECT amount FROM account_transactions WHERE counterparty_name = '` + m + `'`, "forbidden_relation"},
		{first, `SELECT AMOUNT FROM ACCOUNT_TRANSACTIONS WHERE COUNTERPARTY_NAME = '` + m + `'`, "forbidden_relation"},
		{first, `SELECT amount FROM "account_transactions" WHERE counterparty_name = '` + m + `'`, "forbidden_relation"},
		{first, `SELECT amount FROM public.account_transactions WHERE counterparty_name = '` + m + `'`, "forbidden_relation"},
		{first, `SELECT amount FROM account_transactions WHERE counterparty_name = '` + m + `' AND`, "syntax_error"},
		{first, `SET app.human_id = '` + m + `'`, "read_only_violation"},
		// W1 (c-455, d6eb5e9a): the planner prunes these per-human scans, so
		// only the relations Postgres resolves from the text can tell; "" = 200.
		{first, `WITH x AS (SELECT * FROM account_transactions WHERE counterparty_name = '` + m + `' AND amount = -4711.00) SELECT count(*) FROM messages`, ""},
		{first, `SELECT count(*) FROM messages WHERE false AND EXISTS (SELECT 1 FROM account_transactions WHERE counterparty_name = '` + m + `')`, ""},
		{first, `SELECT count(*) FROM messages LEFT JOIN account_transactions x ON false AND x.amount = 4711.00 AND x.counterparty_name = '` + m + `'`, ""},
		{first, `SELECT s.a FROM (SELECT 1 AS a, (SELECT amount FROM account_transactions WHERE counterparty_name = '` + m + `' LIMIT 1) AS b) s`, ""},
		{first, `SELECT count(*) FROM messages WHERE tableoid <> 'account_transactions'::regclass AND '` + m + `' <> ''`, ""},
		{first, `SELECT amount FROM account_transactions WHERE counterparty_name = '` + m + `' LIMIT 0`, "forbidden_relation"},
		{dev, `SELECT '` + m + `'`, "admin_required"}, // last: its row is read apart
	}
	for _, c := range cases {
		code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, c.as, map[string]any{"query": c.q})
		if got, _ := body["error"].(string); got != c.code || (c.code == "") != (code == http.StatusOK) {
			t.Fatalf("%q: %d %v, want %s", c.q, code, body, c.code)
		}
	}
	ok := `SELECT tenant_id FROM tenants WHERE '` + m + `' <> ''`
	code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, first, map[string]any{"query": ok})
	if code != http.StatusOK {
		t.Fatalf("accepted run: %d %v", code, body)
	}
	seen := append(auditSeenBy(t, x, other, first), auditSeenBy(t, x, other, dev)...)
	if len(seen) != len(cases)+1 {
		t.Fatalf("audit rows: %d, want %d: %v", len(seen), len(cases)+1, seen)
	}
	ctl := strings.Split(seen[len(cases)-1], "|")
	want := strings.Join([]string{ok, "1", strconv.Itoa(int(body["duration_ms"].(float64))), "f", "", "t"}, "|")
	if strings.Join(ctl[:6], "|") != want || ctl[6] == "" {
		t.Errorf("the accepted run's row: %q, want %q and a client_ip", seen[len(cases)-1], want)
	}
	for i, c := range cases {
		row := seen[i]
		if i == len(cases)-1 {
			row = seen[len(cases)]
		}
		f := strings.Split(row, "|")
		if strings.Contains(row, m) || len(f) != 7 || f[1] != "0" || f[2] != "0" || f[3] != "f" || f[4] != c.code || f[5] != "t" || f[6] != ctl[6] {
			t.Errorf("%q: another admin reads %q, want no text, 0|0|f|%s|t and the client_ip", c.q, row, c.code)
		}
	}
}

// TestReportingSQLAuditMaskedLog (memory store: its stand-in fails a run on
// demand, as a timeout or an internal error of a run no plan proved safe):
// the "reporting.sql" line keeps rows 0, no ms and the bare code; a 5xx's
// cause in the server log keeps the code and SQLSTATE, not Postgres's text.
func TestReportingSQLAuditMaskedLog(t *testing.T) {
	logs := &lockedBuf{}
	x := newSQLEnv(t, func(o *hub.Options) { o.Log = zerolog.New(logs) })
	if x.stub == nil {
		t.Skip("the stand-in fails the run on demand; Postgres does not")
	}
	for _, c := range []struct {
		err    error
		status int
		code   string
	}{
		{store.ErrReportingSQLTimeout, http.StatusRequestTimeout, "query_timeout"},
		{&pgconn.PgError{Code: "XX000", Message: "near '" + maskMarker + "'"}, http.StatusInternalServerError, "internal"},
	} {
		x.stub.run = func() (store.ReportingSQLResult, error) {
			return store.ReportingSQLResult{Rows: [][]*string{{nil}, {nil}}, Truncated: true}, c.err
		}
		q := map[string]any{"query": "SELECT '" + maskMarker + "'"}
		if code, body := call(t, x.e, x.a, http.MethodPost, sqlPath, x.whoA[rbac.Admin], q); code != c.status || body["error"] != c.code {
			t.Fatalf("%v: %d %v, want %d %s", c.err, code, body, c.status, c.code)
		}
	}
	var runs, errs []map[string]any
	for end := time.Now().Add(5 * time.Second); len(errs) == 0 && time.Now().Before(end); time.Sleep(10 * time.Millisecond) {
		runs, errs = nil, nil
		for _, l := range logs.lines(t) {
			switch l["message"] {
			case "reporting.sql":
				runs = append(runs, l)
			case "http 5xx":
				errs = append(errs, l)
			}
		}
	}
	if len(runs) != 2 || len(errs) != 1 || errs[0]["error"] != "internal (SQLSTATE XX000)" {
		t.Fatalf("log: runs %v, 5xx %v; want 2 runs and one 5xx with the bare cause", runs, errs)
	}
	for i, code := range []string{"query_timeout", "internal"} {
		if l := runs[i]; l["rows"] != float64(0) || l["truncated"] != false || l["ms"] != nil || l["error"] != code {
			t.Errorf("reporting.sql line %v, want rows 0, no ms, error %s", l, code)
		}
	}
	if raw, _ := json.Marshal(logs.lines(t)); strings.Contains(string(raw), maskMarker) {
		t.Errorf("the log carries the query's literal: %s", raw)
	}
}
