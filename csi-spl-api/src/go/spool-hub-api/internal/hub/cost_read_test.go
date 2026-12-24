package hub_test

import (
	"context"
	"crypto/ed25519"
	"net/http"
	"sync"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/jackc/pgx/v5"
)

// Spec 123 lane 4b: GET /v1/tenant/costs, the month report of the
// Monitoring Costs tab. On Postgres (hub-pg.tst.sh) the real store reads
// seeded rows under RLS; on the memory store a stand-in answers what the
// Postgres store would, from the same rows, so the role and scope rules are
// proved on both.

const costPath = "/v1/tenant/costs?month=2011-03"

type costSeedRow struct {
	tenant string // "" = estate
	pov    string
	usd    int64
	day    string // "" = 2011-03-04
}

// dayOf is r's cost day.
func (r costSeedRow) dayOf() string {
	if r.day == "" {
		return "2011-03-04"
	}
	return r.day
}

// costReadStub is the memory store's stand-in: it answers seeded rows by the
// scope the hub asked for, as RLS would, and records each query.
type costReadStub struct {
	*store.Memory
	mu   sync.Mutex
	rows []costSeedRow
	asks []store.CostMonthQuery
}

func (c *costReadStub) CostMonthRead(_ context.Context, q store.CostMonthQuery) (store.CostMonth, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.asks = append(c.asks, q)
	out := store.CostMonth{Parts: []store.CostPart{}, Coverage: []store.CostSourceDays{}}
	for _, r := range c.rows {
		if d := r.dayOf(); d < q.From || d >= q.To {
			continue
		}
		if r.tenant == q.Tenant || (r.tenant == "" && q.Estate) {
			out.Parts = append(out.Parts, store.CostPart{Estate: r.tenant == "", Source: "gcp", ProjectOrVendor: r.pov,
				Kind: "cloud_run", Origin: "billing_export", USDMicros: r.usd, EURMicros: r.usd, Days: 1})
		}
	}
	return out, nil
}

// costReadEnv is operatorEnv's shape (an operator workspace and one other,
// one member per role in each) with the rows seeded: one estate row, one of
// the operator workspace and one of the other, all in 2011-03.
func costReadEnv(t *testing.T) (e *env, op, other string, who, whoOther map[string]string, stub *costReadStub) {
	t.Helper()
	op, other = newTenantID("op"), newTenantID("ot")
	e = rbacEnv(t, func(o *hub.Options) {
		o.OperatorTenant = op
		if m, ok := o.Store.(*store.Memory); ok {
			stub = &costReadStub{Memory: m}
			o.Store = stub
		}
	})
	ctx := context.Background()
	who, whoOther = map[string]string{}, map[string]string{}
	for _, id := range []string{op, other} {
		pub, _, _ := ed25519.GenerateKey(nil)
		if err := e.st.CreateTenant(ctx, store.Tenant{ID: id, RootPubKey: pub}); err != nil {
			t.Fatal(err)
		}
	}
	for _, r := range rbac.RoleIDs {
		who[r], whoOther[r] = seat(t, e, op, r), seat(t, e, other, r)
	}
	rows := []costSeedRow{{"", newTenantID("csi-spl-"), 5_000_000, ""}, {op, "op-own", 1_000_000, ""}, {other, "other-own", 2_000_000, ""}}
	costSeedRows(t, e, stub, "2011-03-01", "2011-04-01", rows)
	return
}

// costSeedRows adds rows: to the stand-in on the memory store, else to
// cost_lines on Postgres, after deleting the estate rows from <from> to
// <to> (exclusive): estate rows are shared by every test on the database,
// so those months are the caller's.
func costSeedRows(t *testing.T, e *env, stub *costReadStub, from, to string, rows []costSeedRow) {
	t.Helper()
	if stub != nil {
		stub.mu.Lock()
		stub.rows = append(stub.rows, rows...)
		stub.mu.Unlock()
		return
	}
	ctx := context.Background()
	pg := e.st.(*store.Postgres)
	err := pgx.BeginFunc(ctx, pg.Pool(), func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT set_config('app.rls_scope', 'operator', true)`); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `DELETE FROM cost_lines WHERE day >= $1::date AND day < $2::date AND tenant_id IS NULL`, from, to); err != nil {
			return err
		}
		for _, r := range rows {
			var tid any
			if r.tenant != "" {
				tid = r.tenant
			}
			if _, err := tx.Exec(ctx, `INSERT INTO cost_lines (day, source, project_or_vendor, tenant_id, kind, units,
				amount_micros, currency, usd_micros, eur_micros, fx_rate_day, origin, run_id)
				VALUES ($4::date, 'gcp', $1, $2, 'cloud_run', 0, $3, 'USD', $3, $3, $4::date, 'billing_export', 'run-1')`,
				r.pov, tid, r.usd, r.dayOf()); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
}

// povs is project_or_vendor -> estate of each part of an answer.
func povs(body map[string]any) map[string]bool {
	m := map[string]bool{}
	parts, _ := body["parts"].([]any)
	for _, p := range parts {
		row := p.(map[string]any)
		m[row["project_or_vendor"].(string)] = row["estate"].(bool)
	}
	return m
}

// TestCostReadRoles (spec 140 3.10, owner t1 f3ed0eed msg 1bb1f74b): every
// member role reads its workspace's costs, in the operator workspace and
// elsewhere, and a request with no member session is refused. CONTROL: on
// the 0166 grant (biz_owner and admin only) the other roles read 403.
func TestCostReadRoles(t *testing.T) {
	e, op, other, who, whoOther, _ := costReadEnv(t)
	for _, ws := range []struct {
		tid string
		hum map[string]string
	}{{op, who}, {other, whoOther}} {
		for _, role := range rbac.RoleIDs {
			want := http.StatusOK
			if role == rbac.Visitor { // no costs.read (025 §14)
				want = http.StatusForbidden
			}
			if code, body := call(t, e, ws.tid, http.MethodGet, costPath, ws.hum[role], nil); code != want {
				t.Errorf("%s in %s: %d %v, want %d", role, ws.tid, code, body, want)
			}
		}
	}
	if code, _ := call(t, e, other, http.MethodGet, costPath, "", nil); code != http.StatusUnauthorized && code != http.StatusForbidden {
		t.Errorf("no session: %d, want 401 or 403", code)
	}
}

// TestCostReadEstateScope (spec 140 3.10, owner msg 96d69790; spec 123 Q-1):
// the operator workspace's ADMIN reads the estate row beside its own; every
// other role there (its biz_owner, a customer seated as regular_user) reads
// the operator workspace's own row only, and the other workspace's members
// read their own row only, never the estate nor the operator workspace's.
// CONTROL: the estate row is there and readable (the admin's answer holds
// it), so each 0 is the scope.
func TestCostReadEstateScope(t *testing.T) {
	e, op, other, who, whoOther, stub := costReadEnv(t)
	code, body := call(t, e, op, http.MethodGet, costPath, who[rbac.Admin], nil)
	got := povs(body)
	if code != http.StatusOK || body["scope"] != "estate" || len(got) != 2 || got["op-own"] {
		t.Fatalf("CONTROL: the operator workspace's admin: %d %v", code, body)
	}
	estate := 0
	for _, isEstate := range got {
		if isEstate {
			estate++
		}
	}
	if estate != 1 {
		t.Fatalf("CONTROL: the operator admin reads %d estate rows, want 1: %v", estate, body)
	}
	if tot := body["total"].(map[string]any); tot["usd_micros"] != float64(6_000_000) {
		t.Errorf("operator total %v, want 6.00 USD", tot)
	}
	for _, c := range []struct{ tid, hum, own string }{
		{op, who[rbac.BizOwner], "op-own"}, {op, who[rbac.RegularUser], "op-own"}, {op, who[rbac.Developer], "op-own"},
		{other, whoOther[rbac.BizOwner], "other-own"}, {other, whoOther[rbac.Admin], "other-own"}, {other, whoOther[rbac.RegularUser], "other-own"},
	} {
		code, body := call(t, e, c.tid, http.MethodGet, costPath, c.hum, nil)
		got := povs(body)
		if _, has := got[c.own]; code != http.StatusOK || body["scope"] != "workspace" || len(got) != 1 || got[c.own] || !has {
			t.Errorf("%s in %s reads %d %v, want its own row %s only", c.hum, c.tid, code, body, c.own)
		}
	}
	if stub != nil {
		for _, q := range stub.asks {
			if q.Estate && q.Tenant != op {
				t.Errorf("the hub asked %+v: estate is the operator workspace's only", q)
			}
		}
	}
}

// TestCostReadEstateAccountant (spec 123 section 16 follow-up 1, SPL-5433
// step b): the operator workspace's internal_accountant (who enters the hr
// lines) reads the estate answer; another workspace's reads its own row only.
// (The external_accountant is refused at the browser door until follow-up 2.)
// CONTROL: the same seat with only regular_user reads the workspace answer,
// so the estate is the accountant role's, not the seat's.
func TestCostReadEstateAccountant(t *testing.T) {
	e, op, other, who, _, _ := costReadEnv(t)
	for _, c := range []struct {
		tid, hum, want string
	}{
		{op, seat(t, e, op, rbac.InternalAccountant), "estate"},
		{other, seat(t, e, other, rbac.InternalAccountant), "workspace"},
		{op, who[rbac.RegularUser], "workspace"},
	} {
		code, body := call(t, e, c.tid, http.MethodGet, costPath, c.hum, nil)
		if code != http.StatusOK || body["scope"] != c.want {
			t.Errorf("%s in %s: %d scope %v, want 200 %s", c.hum, c.tid, code, body["scope"], c.want)
		}
	}
}

// TestCostReadMonth: a bad or future month is 400; no month is the current
// UTC month so far, N = the days that ended; a past month has ended.
func TestCostReadMonth(t *testing.T) {
	now := time.Now().UTC()
	e, op, _, who, _, _ := costReadEnv(t)
	for _, m := range []string{"2011-3", "march", now.AddDate(0, 1, 0).Format("2006-01")} {
		if code, body := call(t, e, op, http.MethodGet, "/v1/tenant/costs?month="+m, who[rbac.Admin], nil); code != http.StatusBadRequest {
			t.Errorf("month=%s: %d %v, want 400", m, code, body)
		}
	}
	code, body := call(t, e, op, http.MethodGet, "/v1/tenant/costs", who[rbac.Admin], nil)
	if code != http.StatusOK || body["month"] != now.Format("2006-01") || body["status"] != "so_far" || body["days_ended"] != float64(now.Day()-1) {
		t.Errorf("no month: %d %v", code, body)
	}
	code, body = call(t, e, op, http.MethodGet, costPath, who[rbac.Admin], nil)
	if code != http.StatusOK || body["status"] != "ended" || body["from"] != "2011-03-01" || body["to"] != "2011-03-31" || body["days"] != float64(31) {
		t.Errorf("2011-03: %d %v", code, body)
	}
}
