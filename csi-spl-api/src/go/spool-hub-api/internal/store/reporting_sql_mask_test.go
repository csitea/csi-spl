package store

import (
	"testing"
	"time"
)

// TestReportingSQLAuditMasked (SPL-9928 W1, no database): a run whose plan
// read a per-human table (a view's text need not name it) or whose text
// names one keeps the human, the time and the error code only; any other
// run's row is returned as it is.
func TestReportingSQLAuditMasked(t *testing.T) {
	at := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	plain := ReportingSQLAudit{Tenant: "t", Human: "HUM-7", Query: "SELECT 1 FROM tenants", At: at,
		Duration: time.Second, Rows: 5, Truncated: true, Error: "query_error: x", ClientIP: "ip"}
	if got := plain.Masked(); got != plain {
		t.Errorf("a plain run changed: %+v", got)
	}
	want := ReportingSQLAudit{Tenant: "t", Human: "HUM-7", Query: ReportingSQLMaskedQuery, At: at,
		Error: "query_error", ClientIP: "ip", HumanScoped: true}
	viaView := plain
	viaView.HumanScoped = true
	named := plain
	named.Query = `SELECT 'lit' FROM "PUBLIC"."ACCOUNT_TRANSACTIONS"`
	for name, a := range map[string]ReportingSQLAudit{"read by the plan": viaView, "named in the text": named} {
		if got := a.Masked(); got != want {
			t.Errorf("%s: %+v, want %+v", name, got, want)
		}
		if got := a.Masked().Masked(); got != want {
			t.Errorf("%s, masked twice: %+v", name, got)
		}
	}
}
