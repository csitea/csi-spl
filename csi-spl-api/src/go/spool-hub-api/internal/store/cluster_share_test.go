package store

import (
	"context"
	"errors"
	"testing"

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
