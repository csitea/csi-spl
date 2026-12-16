package store

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// SPL-8189 (spec 175, hub-5xx-rise-2026-12.md, fix F1): from 2026-12-13 the
// prd Flow badge count (FlowRead's counts) ran past the hub's 5 s view limit
// and paged "hub 5xx rate". prd's Postgres restarted 2026-12-13 03:08Z on
// 16.16, and 16.16 keeps a computed key (r.mark_key = 'ch:' || m.channel)
// behind the row-level security quals as a Filter, where 16.15 made it the
// third column of the read_marks_pkey probe. Every mark probe of the counts
// then read all of the member's marks: on prd t1 2 477 rows for HUM-10 and
// 2 685 for HUM-51 per probe, a whole count p50 of 1.5..3.3 s. The
// probes now take the key from flowMarkRowsSQL's OFFSET 0 subquery, a plain
// column, which 16.16 keeps as an index key (prd, the same EXPLAIN: Index
// Cond (mark_key = v.k) against Filter (mark_key = ('t:' || v.task_id))).

// explainNode is one node of EXPLAIN (ANALYZE, FORMAT JSON).
type explainNode struct {
	Type     string        `json:"Node Type"`
	Relation string        `json:"Relation Name"`
	Alias    string        `json:"Alias"`
	Index    string        `json:"Index Name"`
	Cond     string        `json:"Index Cond"`
	Recheck  string        `json:"Recheck Cond"`
	Filter   string        `json:"Filter"`
	Loops    int           `json:"Actual Loops"`
	Removed  int           `json:"Rows Removed by Filter"`
	Plans    []explainNode `json:"Plans"`
}

// noJIT is prd's server as the counts meet it: its plans carry no JIT
// section, so it compiles nothing. A server that does (the alpine image of the
// tests) spends 3 s compiling this statement on a fresh database
// (Optimization 1.7 s, Emission 1.4 s, of a 40 ms execution), which no hub
// on prd pays.
const noJIT = `SET LOCAL jit = off`

// explainRaw runs EXPLAIN (<opts>) of sql under the tenant scope the hub
// reads with and returns its output, one line per row.
func explainRaw(t *testing.T, pg *Postgres, tenant, opts, sql string, args []any) string {
	t.Helper()
	ctx := context.Background()
	var out []string
	if err := pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, noJIT); err != nil {
			return err
		}
		return eachRow(ctx, tx, `EXPLAIN (`+opts+`) `+sql, args, func(r pgx.Rows) error {
			var line string
			if err := r.Scan(&line); err != nil {
				return err
			}
			out = append(out, line)
			return nil
		})
	}); err != nil {
		t.Fatal(err)
	}
	return strings.Join(out, "\n")
}

// explainTenant runs EXPLAIN (ANALYZE, FORMAT JSON) of sql under the tenant
// scope the hub reads with and returns the plan's root.
func explainTenant(t *testing.T, pg *Postgres, tenant, sql string, args []any) explainNode {
	t.Helper()
	var doc []struct {
		Plan explainNode `json:"Plan"`
	}
	if err := json.Unmarshal([]byte(explainRaw(t, pg, tenant, "ANALYZE, FORMAT JSON", sql, args)), &doc); err != nil || len(doc) == 0 {
		t.Fatalf("plan: %v", err)
	}
	return doc[0].Plan
}

// planScans calls each for every scan node of the plan.
func planScans(n explainNode, each func(explainNode)) {
	if n.Relation != "" {
		each(n)
	}
	for _, c := range n.Plans {
		planScans(c, each)
	}
}

// markProbeMisses lists the read_marks scans that run once per row (loops
// > 1) without mark_key in their index key: each reads all of the member's
// marks per loop. The member's one walk of its t: marks (threadMarksSQL) runs
// once and is not one.
func markProbeMisses(root explainNode) []string {
	var bad []string
	planScans(root, func(n explainNode) {
		if n.Relation != "read_marks" || n.Loops <= 1 || strings.Contains(n.Cond, "mark_key") {
			return
		}
		bad = append(bad, fmt.Sprintf("%s %s %s x%d, %d rows filtered per loop, filter %s", n.Alias, n.Type, n.Index, n.Loops, n.Removed, n.Filter))
	})
	return bad
}

// seedHeavyReader plants the prd shape of a heavy reader on seedTopics /
// seedFlowMember: a t: mark on every topic of the tenant (prd HUM-10: 2 285
// of its 2 477 marks), set three days back so the topics' newer lines stay
// unread, the ch: marks of its channels, and other members' marks.
func seedHeavyReader(t *testing.T, pg *Postgres, tenant, member string, now time.Time) {
	t.Helper()
	ctx := context.Background()
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO read_marks (tenant_id, member_id, mark_key, at, msg_id)
			SELECT $1, m.member_id, 't:' || d.task_id, $3::timestamptz - interval '3 days', ''
			FROM (SELECT DISTINCT task_id FROM messages WHERE tenant_id = $1) d
			CROSS JOIN (VALUES ($2::text), ('HUM-2'), ('HUM-3')) m(member_id)
			UNION ALL SELECT $1, $2, 'ch:' || c, $3::timestamptz - interval '5 days', '' FROM unnest(ARRAY['c1', 'c3']) c
			ON CONFLICT DO NOTHING`, tenant, member, now)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.pool.Exec(ctx, `VACUUM ANALYZE read_marks`); err != nil {
		t.Fatal(err)
	}
}

// oldMarkProbe is a mark probe as the counts wrote it before SPL-8189, a
// computed key, once per line of the member's busiest channel: the CONTROL
// that the plan check sees the defect on a server that has it.
func oldMarkProbe() string {
	return `SELECT count(*) FROM messages m WHERE m.tenant_id = $1 AND m.channel = 'c1' AND m.expires_at > $3
		AND (m.kind = 'never' OR EXISTS (SELECT 1 FROM read_marks r WHERE r.tenant_id = $1 AND r.member_id = $2
			AND r.mark_key = 't:' || m.task_id::text AND (m.received_at, m.msg_id::text) <= (r.at, r.msg_id)))`
}

// TestFlowCountsMarkProbesKeyed: the Flow badge count of a heavy reader (prd
// shape: 3 000 topics, a t: mark on each, 8 tenants) probes read_marks by its
// full key on every loop, runs no Seq Scan on messages or flow_events, and
// answers within a budget far under the hub's 5 s view limit (best of 3,
// without JIT as on prd). CONTROL: the
// probe written as before is caught by the same check where the server keeps
// a computed key out of the index (16.16 and later); a server that does not
// (16.15) cannot show it, and the test says so.
func TestFlowCountsMarkProbesKeyed(t *testing.T) {
	pg := pgOnly(t)
	now := time.Now().UTC().Truncate(time.Millisecond)
	tn := newTenant(t, pg)
	seedTopics(t, pg, tn, 20000, 3000, now, 0.42)
	seedFlowMember(t, pg, tn, "HUM-1", "HUM-2", 800, 2000, now)
	seedFlowTenants(t, pg, 7, now)
	seedHeavyReader(t, pg, tn, "HUM-1", now)
	args := []any{tn, "HUM-1", now, PublicChannels, uuid4()}
	sql := flowCountsSQL("$1", "$2", "$3", "$4::text[]", "$5::text")

	root := explainTenant(t, pg, tn, sql, args)
	if bad := markProbeMisses(root); len(bad) > 0 {
		t.Errorf("the counts probe read_marks without mark_key in the index key, reading all the member's marks per loop:\n%s\nplan:\n%s",
			strings.Join(bad, "\n"), explainRaw(t, pg, tn, "ANALYZE", sql, args))
	}
	planScans(root, func(n explainNode) {
		if n.Type == "Seq Scan" && (n.Relation == "messages" || n.Relation == "flow_events") {
			t.Errorf("the counts run a Seq Scan on %s (%s), x%d", n.Relation, n.Alias, n.Loops)
		}
	})

	const budget = 500 * time.Millisecond
	best := time.Hour
	for i := 0; i < 3; i++ {
		start := time.Now()
		if err := pg.inTenant(context.Background(), tn, func(tx pgx.Tx) error {
			if _, err := tx.Exec(context.Background(), noJIT); err != nil {
				return err
			}
			return eachRow(context.Background(), tx, sql, args, func(r pgx.Rows) error { return nil })
		}); err != nil {
			t.Fatal(err)
		}
		best = min(best, time.Since(start))
	}
	t.Logf("the counts: %v at best of 3", best)
	if best > budget {
		t.Errorf("the counts took %v at best of 3, budget %v (the hub's view limit is 5 s)", best, budget)
	}

	var version int
	if err := pg.pool.QueryRow(context.Background(), `SELECT current_setting('server_version_num')::int`).Scan(&version); err != nil {
		t.Fatal(err)
	}
	control := markProbeMisses(explainTenant(t, pg, tn, oldMarkProbe(), args[:3]))
	switch {
	case len(control) > 0:
		t.Logf("CONTROL: the old probe form is caught on server %d: %s", version, control[0])
	case version >= 160016:
		t.Errorf("CONTROL: the old probe form passed the check on server %d, which keeps a computed key out of the index", version)
	default:
		t.Logf("CONTROL not shown: server %d makes a computed key an index key, so the old form passes too", version)
	}
}
