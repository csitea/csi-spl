package store

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// Spec 199 row B1a part 1 (SPL-7152, rdb 0450): the tables of the workspace
// shares. Postgres only (rlsStore: a plain owner role, so RLS binds it).

const (
	shareInsert   = `INSERT INTO workspace_cluster_shares (tenant_id, default_min_pct, default_max_pct, updated_by) VALUES ($1, 30, 100, 'HUM-1')`
	usageInsert   = `INSERT INTO box_lane_usage (box, writer_box, at, agent_id, work_tenant, cpu_cores, rss_kb, swap_kb) VALUES ('box-a', 'box-a', now(), 'c-100', $1, 1.5, 1024, 0)`
	waitingInsert = `INSERT INTO cluster_share_waiting (tenant_id, published_at) VALUES ($1, now())`
)

// TestClusterShareRLS (control C4): a workspace reads its own schedule only
// and writes none; the samples and the waiting set are the operator's alone.
func TestClusterShareRLS(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	a, b, c := newTenant(t, pg), newTenant(t, pg), newTenant(t, pg)
	for _, tenant := range []string{a, b} {
		for _, q := range []string{shareInsert, usageInsert, waitingInsert} {
			if _, err := pg.asOperator2(ctx, q, tenant); err != nil {
				t.Fatalf("operator: %s: %v", q, err)
			}
		}
	}
	const shares = `SELECT count(*) FROM workspace_cluster_shares WHERE tenant_id IN ($1, $2)`
	const usage = `SELECT count(*) FROM box_lane_usage WHERE work_tenant IN ($1, $2)`
	const waiting = `SELECT count(*) FROM cluster_share_waiting WHERE tenant_id IN ($1, $2)`
	for _, r := range []struct {
		sql              string
		tenant, operator int
	}{{shares, 1, 2}, {usage, 0, 2}, {waiting, 0, 2}} {
		var own, all int
		read := func(n *int) func(pgx.Tx) error {
			return func(tx pgx.Tx) error { return tx.QueryRow(ctx, r.sql, a, b).Scan(n) }
		}
		if err := errors.Join(pg.inTenant(ctx, a, read(&own)), pg.asOperator(ctx, read(&all))); err != nil {
			t.Fatal(err)
		}
		if own != r.tenant || all != r.operator {
			t.Errorf("%s: A reads %d, the operator %d, want %d and %d", r.sql, own, all, r.tenant, r.operator)
		}
	}
	for _, q := range []string{shareInsert, usageInsert, waitingInsert} {
		if _, err := pg.execTenant(ctx, c, q, c); pgCode(err) != "42501" {
			t.Errorf("a workspace's own write: %s: %v, want 42501", q, err)
		}
	}
	for _, q := range []string{`UPDATE workspace_cluster_shares SET default_min_pct = 100 WHERE tenant_id = $1`,
		`DELETE FROM workspace_cluster_shares WHERE tenant_id = $1`} {
		if tag, err := pg.execTenant(ctx, a, q, a); err != nil || tag.RowsAffected() != 0 {
			t.Errorf("%s in A's scope: %d row(s), %v, want 0", q, tag.RowsAffected(), err)
		}
	}
}

// TestClusterShareChecks: what the schema itself refuses (23514 a CHECK,
// 23503 the foreign key), and what it takes.
func TestClusterShareChecks(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	const share = `INSERT INTO workspace_cluster_shares (tenant_id, updated_by, `
	const lane = `INSERT INTO fleet_lanes (tenant_id, fleet, agent_id, agent_box, state, writer_box, topic, issue_key, work_tenant)
		VALUES ($1, 'f450', 'c-450', 'box-a', 'live', 'box-a', 't-1', 'SPL-1', `
	const ask = `INSERT INTO fleet_asks (tenant_id, fleet, ask_id, kind, from_agent, state, writer_box, work_tenant)
		VALUES ($1, 'f450', gen_random_uuid()::text, 'task', 'c-005@box-a', 'open', 'box-a', `
	const audit = `INSERT INTO operator_audit (at, tenant_id, actor_tenant, actor_hum, action) VALUES (now(), $1, 'op-seed', 'HUM-1', `
	for _, c := range []struct{ name, sql, want string }{
		{"min equals max", share + `default_min_pct, default_max_pct) VALUES ($1, 'x', 40, 40)`, ""},
		{"min above max", share + `default_min_pct, default_max_pct) VALUES ($1, 'x', 41, 40)`, "23514"},
		{"min below 0", share + `default_min_pct) VALUES ($1, 'x', -1)`, "23514"},
		{"max above 100", share + `default_max_pct) VALUES ($1, 'x', 101)`, "23514"},
		{"windows not a list", share + `windows) VALUES ($1, 'x', '{}')`, "23514"},
		{"no such workspace", share + `enabled) VALUES ($1 || '-gone', 'x', true)`, "23503"},
		{"lane for a workspace", lane + `'ws-a')`, ""},
		{"lane, no workspace", lane + `NULL)`, ""},
		{"lane, bad workspace id", lane + `'WS_A')`, "23514"},
		{"ask for a workspace", ask + `'ws-a')`, ""},
		{"ask, bad workspace id", ask + `'WS_A')`, "23514"},
		{"audit set", audit + `'set_cluster_share')`, ""},
		{"audit delete", audit + `'delete_cluster_share')`, ""},
		{"audit, unknown action", audit + `'raise_cluster_share')`, "23514"},
	} {
		if _, err := pg.asOperator2(ctx, c.sql, newTenant(t, pg)); pgCode(err) != c.want || (err == nil) != (c.want == "") {
			t.Errorf("%s: %v, want SQLSTATE %q", c.name, err, c.want)
		}
	}
}

// TestClusterShareWorkspaceErase: the full delete of a workspace takes its
// schedule, samples and waiting row, and none of another workspace's.
func TestClusterShareWorkspaceErase(t *testing.T) {
	pg := wsdPG(t)
	ctx := context.Background()
	p := newWsdPair(t, pg)
	for _, tenant := range []string{p.a, p.b} { // seedTenantAll wrote the other two
		if _, err := pg.asOperator2(ctx, usageInsert, tenant); err != nil {
			t.Fatal(err)
		}
	}
	p.freeze(t)
	p.erase(t)
	for tenant, want := range map[string]int{p.a: 0, p.b: 3} {
		var n int
		if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
			return tx.QueryRow(ctx, `SELECT (SELECT count(*) FROM workspace_cluster_shares WHERE tenant_id = $1)
				+ (SELECT count(*) FROM box_lane_usage WHERE work_tenant = $1)
				+ (SELECT count(*) FROM cluster_share_waiting WHERE tenant_id = $1)`, tenant).Scan(&n)
		}); err != nil {
			t.Fatal(err)
		}
		if n != want {
			t.Errorf("workspace %s: %d row(s) after A's delete, want %d", tenant, n, want)
		}
	}
}

// Part 2 (row B1a): the store and the overcommit check in the write, in
// Memory and, with a DSN, on Postgres. The sweep sums every enabled row of
// the database, so a Postgres run first disables the rows other tests left.

// shareNow is a Thursday in winter; the Monday after is 2026-12-07.
var shareNow = time.Date(2026, 12, 3, 0, 0, 0, 0, time.UTC)

var shareOperator = ClusterShareActor{Tenant: "ops", Hum: "HUM-1"}

// workday is a Europe/Berlin schedule: min inside Mon-Fri 08:00-18:00, 0 outside.
func workday(ws string, min int) ClusterShareSchedule {
	return ClusterShareSchedule{WorkspaceID: ws, Timezone: "Europe/Berlin", DefaultMaxPct: 100, Enabled: true,
		Windows: []ClusterShareWindow{{Days: []int{1, 2, 3, 4, 5}, Start: "08:00", End: "18:00", MinPct: min, MaxPct: 100}}}
}

// shareStores is drivers with the stored schedules of other tests disabled.
func shareStores(t *testing.T) map[string]Store {
	t.Helper()
	out := drivers(t)
	if pg, ok := out["postgres"].(*Postgres); ok {
		if _, err := pg.asOperator2(context.Background(), `UPDATE workspace_cluster_shares SET enabled = false WHERE enabled`); err != nil {
			t.Fatal(err)
		}
	}
	return out
}

// shareAudits is the workspace's cluster share audit actions, oldest first.
func shareAudits(t *testing.T, s Store, tenant string) []string {
	t.Helper()
	rows, err := s.(OperatorWorkspaces).OperatorAuditOf(context.Background(), tenant, 100)
	if err != nil {
		t.Fatal(err)
	}
	var out []string
	for _, a := range rows {
		out = append(out, a.Action)
	}
	return out
}

// TestClusterShareStoreWrites: AC-08 in the store (the first instant and the
// sum, min 25 fits, maxima overlap), one audit row per write and none on a
// refusal, and the edge cases of the brief. CONTROL C8: without the sweep in
// the write, the min 30 write is stored and this test fails.
func TestClusterShareStoreWrites(t *testing.T) {
	ctx := context.Background()
	for name, s := range shareStores(t) {
		t.Run(name, func(t *testing.T) {
			cs := s.(ClusterShareStore)
			a, b, c, d := newTenant(t, s), newTenant(t, s), newTenant(t, s), newTenant(t, s)
			set := func(sc ClusterShareSchedule) error {
				_, err := cs.SetClusterShare(ctx, sc, shareOperator, shareNow)
				return err
			}
			csitea := workday(a, 75)
			csitea.DefaultMinPct = 30
			if err := set(csitea); err != nil {
				t.Fatalf("csitea: %v", err)
			}
			evening := ClusterShareSchedule{WorkspaceID: b, Timezone: "Europe/Berlin", DefaultMaxPct: 100, Enabled: true,
				Windows: []ClusterShareWindow{{Days: []int{1}, Start: "17:00", End: "19:00", MinPct: 30, MaxPct: 100}}}
			var over *ClusterShareOvercommitError
			if err := set(evening); !errors.As(err, &over) || !errors.Is(err, ErrClusterShareOvercommit) {
				t.Fatalf("min 30 Mon 17-19: %v, want ErrClusterShareOvercommit", err)
			}
			if want := time.Date(2026, 12, 7, 16, 0, 0, 0, time.UTC); !over.At.Equal(want) || over.SumMinPct != 105 {
				t.Errorf("overcommit at %s sum %d, want %s sum 105", over.At, over.SumMinPct, want)
			}
			if _, err := cs.ClusterShare(ctx, b); !errors.Is(err, ErrNotFound) {
				t.Errorf("a refused write stored a row: %v", err)
			}
			evening.Windows[0].MinPct = 25
			if err := set(evening); err != nil {
				t.Errorf("min 25: %v", err)
			}
			if err := set(ClusterShareSchedule{WorkspaceID: c, Timezone: "UTC", DefaultMaxPct: 100, Enabled: true}); err != nil {
				t.Errorf("a second max 100: %v", err)
			}
			lower := workday(a, 70)
			lower.DefaultMinPct = 30
			if err := set(lower); err != nil {
				t.Errorf("lowering a min: %v", err)
			}
			off := ClusterShareSchedule{WorkspaceID: d, Timezone: "Europe/Berlin", DefaultMinPct: 90, DefaultMaxPct: 100}
			if err := set(off); err != nil {
				t.Errorf("a disabled schedule: %v", err)
			}
			off.Enabled = true
			if err := set(off); !errors.Is(err, ErrClusterShareOvercommit) {
				t.Errorf("enabling min 90: %v, want ErrClusterShareOvercommit", err)
			}
			for _, bad := range []ClusterShareSchedule{{WorkspaceID: c, Timezone: "Mars/Base", Enabled: true},
				{WorkspaceID: c, Timezone: "UTC", DefaultMinPct: 50, DefaultMaxPct: 40, Enabled: true}} {
				if err := set(bad); !errors.Is(err, ErrBadShareSchedule) {
					t.Errorf("%+v: %v, want ErrBadShareSchedule", bad, err)
				}
			}
			if err := set(workday(a+"-gone", 1)); !errors.Is(err, ErrNotFound) {
				t.Errorf("an unknown workspace: %v, want ErrNotFound", err)
			}
			got, err := cs.ClusterShare(ctx, a)
			if err != nil || got.WorkspaceID != a || got.Windows[0].MinPct != 70 || got.DefaultMinPct != 30 || got.UpdatedBy != "HUM-1" {
				t.Errorf("read A: %+v, %v", got, err)
			}
			if err := cs.DeleteClusterShare(ctx, b, shareOperator, shareNow); err != nil {
				t.Errorf("delete: %v", err)
			}
			if err := cs.DeleteClusterShare(ctx, b, shareOperator, shareNow); !errors.Is(err, ErrNotFound) {
				t.Errorf("delete again: %v, want ErrNotFound", err)
			}
			for tenant, want := range map[string]string{a: "set_cluster_share set_cluster_share",
				b: "set_cluster_share delete_cluster_share", c: "set_cluster_share", d: "set_cluster_share"} {
				if got := strings.Join(shareAudits(t, s, tenant), " "); got != want {
					t.Errorf("audit of %s: %q, want %q", tenant, got, want)
				}
			}
		})
	}
}

// TestClusterShareConcurrentWrites: AC-08's two writes at once (min 20 and
// min 10 beside csitea's 75: each fits alone, together 105). On Postgres the
// first write is held inside its transaction, after its check, until the
// second either waits on the advisory lock or passes its own check. CONTROL
// C8 (lock half): without pg_advisory_xact_lock both pass and both are stored.
func TestClusterShareConcurrentWrites(t *testing.T) {
	ctx := context.Background()
	for name, s := range shareStores(t) {
		t.Run(name, func(t *testing.T) {
			cs := s.(ClusterShareStore)
			a, b, c := newTenant(t, s), newTenant(t, s), newTenant(t, s)
			if _, err := cs.SetClusterShare(ctx, workday(a, 75), shareOperator, shareNow); err != nil {
				t.Fatal(err)
			}
			arrived, release := make(chan string, 2), make(chan struct{})
			pg, isPG := s.(*Postgres)
			if isPG {
				hook := func(ws string) { arrived <- ws; <-release }
				clusterShareSwept.Store(&hook)
				defer clusterShareSwept.Store(nil)
			}
			errs := make(chan error, 2)
			write := func(ws string, min int) {
				_, err := cs.SetClusterShare(ctx, workday(ws, min), shareOperator, shareNow)
				errs <- err
			}
			go write(b, 20)
			if isPG {
				<-arrived
			}
			go write(c, 10)
			if isPG {
				waitShareLockOrPass(t, pg, arrived)
			}
			close(release)
			var stored, refused int
			for range 2 {
				switch err := <-errs; {
				case err == nil:
					stored++
				case errors.Is(err, ErrClusterShareOvercommit):
					refused++
				default:
					t.Errorf("write: %v", err)
				}
			}
			if stored != 1 || refused != 1 {
				t.Errorf("%d stored, %d refused, want 1 and 1", stored, refused)
			}
		})
	}
}

// waitShareLockOrPass returns once the second write waits on the advisory
// lock, or has passed its check too (no lock: the control's red). A hang is
// the test binary's own timeout.
func waitShareLockOrPass(t *testing.T, pg *Postgres, arrived <-chan string) {
	t.Helper()
	const waiting = `SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND NOT granted
		AND ((classid::bigint << 32) | objid::bigint) = hashtext('cluster_share_schedule')::bigint`
	ctx, stop := context.WithCancel(context.Background())
	defer stop()
	locked := make(chan error, 1)
	go func() {
		for n := 0; ; {
			if err := pg.Pool().QueryRow(ctx, waiting).Scan(&n); err != nil || n > 0 {
				locked <- err
				return
			}
		}
	}()
	select {
	case <-arrived:
	case err := <-locked:
		if err != nil {
			t.Fatal(err)
		}
	}
}
