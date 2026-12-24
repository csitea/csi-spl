package store

import (
	"context"
	"encoding/json"
	"os"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// tagPlanRig is a workspace of n messages in topics of 20 (one day apart per
// 1000), 10 of them tagged "rare", 500 "common", spread over the whole time,
// every 10th topic a DM, and a box locked to someone else in every 50th; no
// "rare" one is in either, so its page is all 10. ANALYZEd: the owner's store
// and the runtime role's.
func tagPlanRig(t *testing.T, n int) (own, rt *Postgres, tid string, now time.Time) {
	t.Helper()
	ctx := context.Background()
	own = pgOnly(t)
	dsn := os.Getenv("SPOOL_TEST_PG_RUNTIME_DSN")
	if dsn == "" {
		t.Skip("SPOOL_TEST_PG_RUNTIME_DSN unset (run hub-pg.tst.sh)")
	}
	rt, err := OpenPostgres(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(rt.Close)
	tid, now = newTenant(t, own), time.Now().UTC().Truncate(time.Microsecond)
	err = own.inTenant(ctx, tid, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `INSERT INTO messages (tenant_id, msg_id, task_id, channel, ts, from_box, from_id, to_box, to_id, kind, body, msg, env_sig, env, received_at, expires_at)
			SELECT $1, md5($1 || 'm' || g)::uuid, md5($1 || 't' || g / 20)::uuid, CASE WHEN g / 20 % 10 = 4 THEN NULL ELSE 'lobby' END, at,
				CASE WHEN g % 1000 = 47 THEN 'box-own' ELSE 'box-a' END, 'HUM-' || g / 20 % 7, 'box-b', 'CLE-07', 'note', 'line ' || g,
				jsonb_build_object('v', 1, 'body', 'line ' || g), 'sig', convert_to('{"id":"' || g || '"}', 'UTF8'), at, at + interval '400 days'
			FROM generate_series(1, $3::int) g, LATERAL (SELECT $2::timestamptz - interval '61 days' + g * interval '60 days' / $3 AS at) a`, tid, now, n); err != nil {
			return err
		}
		for slug, every := range map[string]int{"rare": n / 10, "common": n / 500} {
			if _, err := tx.Exec(ctx, `WITH t AS (INSERT INTO topic_tags (tenant_id, tag_id, slug, created_by) VALUES ($1, gen_random_uuid(), $2, 'HUM-1') RETURNING tag_id)
				INSERT INTO topic_tag_links (tenant_id, task_id, tag_id, added_by, kind)
				SELECT $1, md5($1 || 'm' || g * $3::int)::uuid, t.tag_id, 'HUM-1', 'message' FROM t, generate_series(1, $4::int / $3::int) g`, tid, slug, every, n); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	analyse := func() {
		t.Helper()
		for _, table := range []string{"messages", "topic_tags", "topic_tag_links"} {
			if _, err := own.pool.Exec(ctx, "ANALYZE "+table); err != nil {
				t.Fatal(err)
			}
		}
	}
	// The suite shares one database: rows left here would shift the
	// statistics a later test's plan is chosen by.
	t.Cleanup(func() {
		if err := own.asOperator(ctx, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, `DELETE FROM tenants WHERE tenant_id = $1`, tid)
			return err
		}); err != nil {
			t.Fatal(err)
		}
		analyse()
	})
	analyse()
	return own, rt, tid, now
}

// tagPlanNode is the part of EXPLAIN (ANALYZE, FORMAT JSON) read here.
type tagPlanNode struct {
	Type    string        `json:"Node Type"`
	Table   string        `json:"Relation Name"`
	Rows    float64       `json:"Actual Rows"`
	Loops   float64       `json:"Actual Loops"`
	Removed float64       `json:"Rows Removed by Filter"`
	Recheck float64       `json:"Rows Removed by Index Recheck"`
	Plans   []tagPlanNode `json:"Plans"`
}

// messagesRead is how many rows of messages the plan read, kept or not, and
// how many full scans of it.
func (p tagPlanNode) messagesRead() (rows float64, seq int) {
	if p.Table == "messages" {
		rows = (p.Rows + p.Removed + p.Recheck) * p.Loops
		if p.Type == "Seq Scan" {
			seq = 1
		}
	}
	for _, c := range p.Plans {
		r, s := c.messagesRead()
		rows, seq = rows+r, seq+s
	}
	return rows, seq
}

// tagPlanCases are the pages planned: the 10 row tag, the 500 row one, and
// the latter from the middle of the workspace's time. page is how many
// messages the reader gets: an empty page would prove little.
func tagPlanCases(now time.Time) []struct {
	name   string
	tagged float64
	page   float64
	lock   string
	q      TaggedMsgQuery
} {
	return []struct {
		name   string
		tagged float64
		page   float64
		lock   string
		q      TaggedMsgQuery
	}{
		{"rare", 10, 10, "box-own", TaggedMsgQuery{Tags: []string{"rare"}}},
		{"rare, the busiest box locked", 10, 0, "box-a", TaggedMsgQuery{Tags: []string{"rare"}}},
		{"common", 500, 51, "box-own", TaggedMsgQuery{Tags: []string{"common"}}},
		{"common, from the middle", 500, 51, "box-own", TaggedMsgQuery{Tags: []string{"common"}, AfterAt: now.Add(-31 * 24 * time.Hour), AfterID: uuid4()}},
	}
}

// staleTagStats makes the planner believe, until tx ends, that messages has
// one msg_id and the given number of topics (200 is what it assumes of a
// column no ANALYZE has read): any id then looks like a match for every
// message, and walking the workspace until a match looks cheapest.
func staleTagStats(topics int) func(context.Context, pgx.Tx) error {
	return func(ctx context.Context, tx pgx.Tx) error {
		for _, sql := range []string{
			`ALTER TABLE messages ALTER COLUMN msg_id SET (n_distinct = 1), ALTER COLUMN task_id SET (n_distinct = ` + strconv.Itoa(topics) + `)`,
			`ANALYZE messages (msg_id, task_id)`,
		} {
			if _, err := tx.Exec(ctx, sql); err != nil {
				return err
			}
		}
		return nil
	}
}

// A page reads the messages that carry the tag, by key, and the topics they
// are in, never the workspace: neither the page walk nor the box lock,
// whatever the statistics say. The analysed case runs as the hub's runtime
// role, the stale ones as the owner (they alter the table and roll back); row
// level security binds both. With SPOOL_TEST_TAG_PLAN_N (the review's 60000)
// it also logs each plan.
// RED CONTROL: page() with "m.msg_id = ANY(ARRAY(..))" on a plain messages m
// and the lock as a NOT EXISTS the planner may turn round -> with stale
// statistics the rare tag reads every message. matches() without its OFFSET 0
// -> the same, once per tagged message.
func TestTaggedMessagesPlan(t *testing.T) {
	n, show := 5000, false
	if v, err := strconv.Atoi(os.Getenv("SPOOL_TEST_TAG_PLAN_N")); err == nil {
		n, show = v, true
	}
	own, rt, tid, now := tagPlanRig(t, n)
	ctx := context.Background()
	for _, st := range []struct {
		name  string
		s     *Postgres
		stats func(context.Context, pgx.Tx) error
	}{{"analysed", rt, nil}, {"stale statistics", own, staleTagStats(200)}, {"stale statistics, one topic", own, staleTagStats(1)}} {
		t.Run(st.name, func(t *testing.T) {
			tx, err := st.s.pool.Begin(ctx)
			if err != nil {
				t.Fatal(err)
			}
			defer tx.Rollback(ctx) //nolint:errcheck
			if st.stats != nil {
				if err := st.stats(ctx, tx); err != nil {
					t.Fatal(err)
				}
			}
			if _, err := tx.Exec(ctx, pgScopeTenantTagged, tid); err != nil {
				t.Fatal(err)
			}
			for _, c := range tagPlanCases(now) {
				q := c.q
				q.Reader, q.HideBoxes, q.Lobby, q.Limit, q.Now = "HUM-1", []string{c.lock}, uuid4(), 51, now
				if show {
					t.Logf("%s, %d messages:\n%s", c.name, n, tagPlan(t, tx, tid, q, "ANALYZE, BUFFERS"))
				}
				var plan []struct{ Plan tagPlanNode }
				if err := json.Unmarshal([]byte(tagPlan(t, tx, tid, q, "ANALYZE, FORMAT JSON")), &plan); err != nil {
					t.Fatal(err)
				}
				rows, seq := plan[0].Plan.messagesRead()
				t.Logf("%s: %.0f rows of messages read, %d full scans", c.name, rows, seq)
				if got := plan[0].Plan.Rows; got != c.page {
					t.Errorf("%s: a page of %.0f messages, want %.0f", c.name, got, c.page)
				}
				// each tagged message once, its topic of 20 at most twice (lock, archive)
				if want := c.tagged * 41; rows > want || seq > 0 {
					t.Errorf("%s: the page read %.0f rows of messages (%d full scans), want at most %.0f and none", c.name, rows, seq, want)
				}
			}
		})
	}
}

// tagPlan is EXPLAIN (opts) of q's page.
func tagPlan(t *testing.T, tx pgx.Tx, tid string, q TaggedMsgQuery, opts string) string {
	t.Helper()
	b, out := newTaggedSQL(tid, q), []string{}
	sql := b.page()
	if err := eachRow(context.Background(), tx, "EXPLAIN ("+opts+") "+sql, b.c.args, func(rows pgx.Rows) error {
		var line string
		err := rows.Scan(&line)
		out = append(out, line)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	return strings.Join(out, "\n")
}
