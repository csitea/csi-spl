package store

import (
	"context"
	"encoding/json"
	"fmt"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// SPL-9749 (prd 2026-12-27, 503 view_timeout): two reads behind the channel
// page did work that grew with the workspace, not with the answer. The since=
// read (ViewChanges) hashed every message of the tenant and read every new one,
// though the hub drops an answer of deltaMaxChanges rows; the channel counts
// sorted every channel line for count(DISTINCT from_id).

// readPlanNode is what the tests read of an EXPLAIN (ANALYZE, FORMAT JSON).
type readPlanNode struct {
	Type     string         `json:"Node Type"`
	Relation string         `json:"Relation Name"`
	Rows     float64        `json:"Actual Rows"`
	Loops    float64        `json:"Actual Loops"`
	Plans    []readPlanNode `json:"Plans"`
}

// readPlan runs sql's EXPLAIN under scope and calls each per node.
func readPlan(t *testing.T, pg *Postgres, scope, tenant, sql string, args []any, each func(readPlanNode)) {
	t.Helper()
	var raw []byte
	err := pg.queryTenantUnder(context.Background(), scope, tenant, `EXPLAIN (ANALYZE, FORMAT JSON) `+sql, args,
		func(r pgx.Rows) error { return r.Scan(&raw) })
	if err != nil {
		t.Fatal(err)
	}
	var doc []struct {
		Plan readPlanNode `json:"Plan"`
	}
	if err := json.Unmarshal(raw, &doc); err != nil || len(doc) != 1 {
		t.Fatalf("plan: %v", err)
	}
	var walk func(readPlanNode)
	walk = func(n readPlanNode) {
		each(n)
		for _, c := range n.Plans {
			walk(c)
		}
	}
	walk(doc[0].Plan)
}

// viewChangesOracle is the statement before SPL-9749, kept as the oracle: the
// "new" branch without its limit and the plain join.
func viewChangesOracle(t *testing.T) string {
	t.Helper()
	s := strings.Replace(viewChangesSQL, `n.msg_id FROM (SELECT msg_id FROM messages
			WHERE tenant_id = $1 AND received_at > $2 AND expires_at > $5 AND loop_id IS NULL
			ORDER BY received_at, msg_id LIMIT $6) n`, `msg_id FROM messages WHERE tenant_id = $1 AND received_at > $2`, 1)
	if a, b := strings.Index(s, "CROSS JOIN LATERAL"), strings.Index(s, "ORDER BY c.o"); a >= 0 && a < b {
		s = s[:a] + "JOIN messages m ON m.tenant_id = $1 AND m.msg_id = c.msg_id AND m.expires_at > $5 AND m.loop_id IS NULL\n\t" + s[b:]
	}
	if strings.Contains(s, "LATERAL") || strings.Count(s, "LIMIT $6") != 1 {
		t.Fatalf("the oracle is not the old statement:\n%s", s)
	}
	return s
}

// seedChanges gives tn every kind of change after since on top of seedTopics'
// new messages, deletes some, and gives the second tenant other the same
// msg_ids with changes of its own.
func seedChanges(t *testing.T, pg *Postgres, tn, other string, at time.Time) {
	t.Helper()
	ctx := context.Background()
	err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `CREATE TEMP TABLE pick ON COMMIT DROP AS SELECT msg_id, task_id, row_number() OVER (ORDER BY msg_id) AS k
			FROM messages WHERE tenant_id = $1 ORDER BY msg_id LIMIT 700`, tn); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `INSERT INTO messages (tenant_id, msg_id, task_id, channel, ts, from_box, from_id, to_box, to_id, kind, body, files, msg, env_sig, env, received_at, expires_at)
			SELECT $2, msg_id, task_id, 'other', ts, from_box, 'OTHER', to_box, to_id, kind, body, files, msg, env_sig, env, received_at, expires_at
			FROM messages JOIN pick USING (msg_id, task_id) WHERE tenant_id = $1`, tn, other); err != nil {
			return err
		}
		for _, sql := range []string{
			`UPDATE messages SET archived_at = $2 WHERE tenant_id = $1 AND msg_id IN (SELECT msg_id FROM pick WHERE k <= 100)`,
			`UPDATE messages SET moved_at = $2, moved_from_channel = 'c9', moved_from_task = gen_random_uuid() WHERE tenant_id = $1 AND msg_id IN (SELECT msg_id FROM pick WHERE k BETWEEN 51 AND 150)`,
			`INSERT INTO message_revisions (tenant_id, msg_id, revision, body, edited_by, edited_at) SELECT $1, msg_id, r, 'b', 'HUM-1', $2 FROM pick, generate_series(1, 3) r WHERE k BETWEEN 151 AND 250`,
			`INSERT INTO message_kind_changes (tenant_id, msg_id, seq, kind_from, kind_to, set_by, set_at) SELECT $1, msg_id, 1, 'note', 'task', 'HUM-1', $2 FROM pick WHERE k BETWEEN 201 AND 300`,
			`INSERT INTO message_reactions (tenant_id, msg_id, actor, emoji, created_at) SELECT $1, msg_id, 'HUM-1', 'x', $2 FROM pick WHERE k BETWEEN 251 AND 350`,
			`INSERT INTO topic_priorities (tenant_id, task_id, priority, set_by, set_at) SELECT DISTINCT $1, task_id, 1, 'HUM-1', $2::timestamptz FROM pick WHERE k BETWEEN 351 AND 400`,
			`INSERT INTO topic_tag_stamps (tenant_id, task_id, updated_at) SELECT DISTINCT $1, task_id, $2::timestamptz FROM pick WHERE k BETWEEN 401 AND 450`,
		} {
			for _, id := range []string{tn, other} {
				if _, err := tx.Exec(ctx, sql, id, at); err != nil {
					return fmt.Errorf("%s: %w", sql, err)
				}
			}
		}
		_, err := tx.Exec(ctx, `DELETE FROM messages WHERE tenant_id = $1 AND msg_id IN (SELECT msg_id FROM pick WHERE k % 7 = 0)`, tn)
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
}

// pgScopeOneChannel is a reader bound to #c1 (rdb 0169, embed visitors).
const pgScopeOneChannel = `SELECT set_config('app.tenant_id', $1, true), set_config('app.channel_scope', 'c1', true)`

// TestViewChangesReadsOnlyItsAnswer: the bounded statement gives the old
// one's rows, every column, in its order - at limits around the number of new
// messages and of all changes, with no change in the gap, in two workspaces
// that share msg_ids, and for a reader who sees one channel - and its scans of
// messages stay near the limit. CONTROL: the old statement's do not.
func TestViewChangesReadsOnlyItsAnswer(t *testing.T) {
	pg := pgOnly(t)
	now := time.Now().UTC().Truncate(time.Millisecond)
	tn, other := newTenant(t, pg), newTenant(t, pg)
	seedTopics(t, pg, tn, 9000, 1500, now, 0.21) // every 20th line has expired
	seedChanges(t, pg, tn, other, now.Add(-time.Hour))
	if _, err := pg.pool.Exec(context.Background(), `ANALYZE messages`); err != nil {
		t.Fatal(err)
	}
	gap := now.Add(-20 * 24 * time.Hour)
	args := func(tenant string, since time.Time, limit int) []any {
		return []any{tenant, since, []string{}, []int64{}, now, limit}
	}
	read := func(sql, scope, tenant string, since time.Time, limit int) (out []string) {
		t.Helper()
		err := pg.queryTenantUnder(context.Background(), scope, tenant, sql, args(tenant, since, limit), func(r pgx.Rows) error {
			v, err := r.Values()
			out = append(out, fmt.Sprint(v...))
			return err
		})
		if err != nil {
			t.Fatal(err)
		}
		return out
	}
	oracle := viewChangesOracle(t)
	for _, c := range []struct{ scope, tenant string }{{pgScopeTenant, tn}, {pgScopeTenant, other}, {pgScopeOneChannel, tn}} {
		all := read(oracle, c.scope, c.tenant, gap, 1<<30)
		news := 0
		for _, r := range all {
			if strings.HasPrefix(r, "new") {
				news++
			}
		}
		if news == 0 || news == len(all) {
			t.Fatalf("%+v: %d new of %d changes, the seed shows nothing", c, news, len(all))
		}
		for _, limit := range []int{1, news - 1, news, news + 1, len(all) - 1, len(all), len(all) + 1} {
			got, want := read(viewChangesSQL, c.scope, c.tenant, gap, limit), all[:min(limit, len(all))]
			if !reflect.DeepEqual(got, want) {
				t.Errorf("%+v limit %d: %d rows, want the first %d of the unbounded statement in its order", c, limit, len(got), len(want))
			}
		}
		if got := read(viewChangesSQL, c.scope, c.tenant, now, 500); len(got) != 0 {
			t.Errorf("%+v: %d changes in a gap without one", c, len(got))
		}
	}
	const limit = 100
	most := func(sql string) (n float64) {
		readPlan(t, pg, pgScopeTenant, tn, sql, args(tn, gap, limit), func(p readPlanNode) {
			if p.Relation == "messages" {
				n = max(n, p.Rows*p.Loops)
			}
		})
		return n
	}
	// The other kinds' changes (under 1000 here) are each looked up once.
	if n := most(viewChangesSQL); n > 1000 {
		t.Errorf("a scan of messages gave %.0f rows for an answer of %d, want at most 1000", n, limit)
	}
	if n := most(oracle); n <= 2000 { // CONTROL
		t.Errorf("CONTROL: the old statement read %.0f rows, the test cannot see it", n)
	}
}

func TestChannelCountsSortNoMessages(t *testing.T) {
	pg := pgOnly(t)
	now := time.Now().UTC().Truncate(time.Millisecond)
	tn := newTenant(t, pg)
	seedTopics(t, pg, tn, 9000, 1500, now, 0.21) // 6 posters, 5 channels
	r := newChannelStats(tn).countsRead(now, "HUM-1")
	aggs := 0
	readPlan(t, pg, pgScopeTenant, tn, r.sql, r.args, func(p readPlanNode) {
		if strings.HasSuffix(p.Type, "Aggregate") {
			aggs++
		}
		if strings.HasSuffix(p.Type, "Sort") && p.Rows*p.Loops > 100 {
			t.Errorf("a %s of %.0f rows: the counts sort the channel lines", p.Type, p.Rows*p.Loops)
		}
	})
	if aggs != 2 {
		t.Errorf("%d aggregate steps, want 2 (per poster, per channel)", aggs)
	}
}
