package store

import (
	"context"
	"testing"
	"time"
)

// Counts that leave lines out take a custom plan on every run, also where the
// connection asks for the generic one (which Postgres takes by itself from the
// 6th run on). The setting ends with their transaction: the next reads on the
// same connection, with nothing to leave out, use the generic plans again.
// RED CONTROLS: pgScopeTenant for every batch of viewChannelStats;
// is_local = false in pgScopeTenantCustomPlan.
func TestChannelStatsSkipNeverGenericPlan(t *testing.T) {
	pg := perfStore(t, "&pool_max_conns=1&plan_cache_mode=force_generic_plan")
	ctx, tid := context.Background(), perfTenant(t, pg)
	generic := func(skip LineSkip) (generic, custom int) {
		t.Helper()
		const q = `SELECT COALESCE(sum(generic_plans), 0)::int, COALESCE(sum(custom_plans), 0)::int FROM pg_prepared_statements
			WHERE statement LIKE '%FROM messages%' AND statement NOT LIKE '%pg_prepared%'`
		var g0, c0 int
		if err := pg.pool.QueryRow(ctx, q).Scan(&g0, &c0); err != nil {
			t.Fatal(err)
		}
		for range 7 {
			if _, err := pg.ViewChannelStatsSkip(ctx, tid, ChannelStatsQuery{Now: time.Now(), Reader: "HUM-1", Skip: skip}); err != nil {
				t.Fatal(err)
			}
		}
		if err := pg.pool.QueryRow(ctx, q).Scan(&generic, &custom); err != nil {
			t.Fatal(err)
		}
		return generic - g0, custom - c0
	}
	for name, k := range map[string]LineSkip{"boxes": {Boxes: []string{"box-x"}}, "tasks": {Tasks: []string{uuid4()}},
		"msgs": {Msgs: []string{uuid4()}}, "topics": {Topics: [][2]string{{uuid4(), "ops"}}}} {
		if g, c := generic(k); g != 0 || c < 7*4 { // the four reads of messages
			t.Errorf("%s: %d generic and %d custom plans in 7 runs, want 0 and 28 or more", name, g, c)
		}
	}
	if g, _ := generic(LineSkip{}); g == 0 {
		t.Error("no generic plan with nothing to leave out: the custom plan setting outlived its transaction")
	}
}
