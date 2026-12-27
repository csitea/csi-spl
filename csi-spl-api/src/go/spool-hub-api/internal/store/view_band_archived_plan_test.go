package store

import (
	"context"
	"encoding/json"
	"fmt"
	"reflect"
	"regexp"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// SPL-9757: a set priority band's page (banded(), SPL-9668) read every
// archived row of the tenant once per topic of the band, because the archived
// rule was one OR with no index range (bitmap scans are off for the walk).

// readPlanNode is what the test reads of an EXPLAIN (ANALYZE, FORMAT JSON).
type readPlanNode struct {
	Type     string         `json:"Node Type"`
	Relation string         `json:"Relation Name"`
	Alias    string         `json:"Alias"`
	Rows     float64        `json:"Actual Rows"`
	Loops    float64        `json:"Actual Loops"`
	Removed  float64        `json:"Rows Removed by Filter"`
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

// walkArchivedRe finds walkArchived's two probes; 1 = tenant, 2 = lobby.
var walkArchivedRe = regexp.MustCompile(` AND \(SELECT true FROM messages z WHERE z\.tenant_id = (\$\d+) AND z\.archived_at IS NOT NULL AND z\.msg_id = l\.task_id LIMIT 1\) IS NULL` +
	` AND \(SELECT true FROM messages z WHERE z\.tenant_id = \$\d+ AND z\.archived_at IS NOT NULL AND z\.task_id = l\.task_id AND l\.task_id::text <> (\$\d+) LIMIT 1\) IS NULL`)

func TestPriorityBandProbesArchivedPerTopic(t *testing.T) {
	pg := pgOnly(t)
	ctx := context.Background()
	now := time.Now().UTC().Truncate(time.Millisecond)
	tn := newTenant(t, pg)
	seedTopics(t, pg, tn, 9000, 1500, now, 0.21)
	var lobby, moved string // band 1 topics: one read as the lobby, one whose card left it
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `INSERT INTO topic_priorities (tenant_id, task_id, priority, set_by, set_at)
			SELECT $1, d.task_id, CASE WHEN row_number() OVER (ORDER BY d.task_id) % 5 = 0 THEN 1 ELSE 2 END, 'HUM-1', $2
			FROM (SELECT DISTINCT task_id FROM messages WHERE tenant_id = $1) d`, tn, now); err != nil {
			return err
		}
		// One row of every fourth topic is archived.
		if _, err := tx.Exec(ctx, `UPDATE messages SET archived_at = $2 WHERE tenant_id = $1 AND msg_id IN (
			SELECT DISTINCT ON (task_id) msg_id FROM messages
			WHERE tenant_id = $1 AND get_byte(uuid_send(task_id), 15) < 64 ORDER BY task_id, msg_id)`, tn, now); err != nil {
			return err
		}
		if err := tx.QueryRow(ctx, `SELECT m.task_id::text FROM messages m JOIN topic_priorities p USING (tenant_id, task_id)
			WHERE m.tenant_id = $1 AND p.priority = 1 AND m.archived_at IS NOT NULL AND m.channel = 'c1' LIMIT 1`, tn).Scan(&lobby); err != nil {
			return err
		}
		if err := tx.QueryRow(ctx, `SELECT p.task_id::text FROM topic_priorities p WHERE p.tenant_id = $1 AND p.priority = 1
			AND EXISTS (SELECT 1 FROM messages m WHERE m.tenant_id = $1 AND m.task_id = p.task_id AND m.channel = 'c1' AND m.expires_at > $2)
			AND NOT EXISTS (SELECT 1 FROM messages m WHERE m.tenant_id = $1 AND m.task_id = p.task_id AND m.archived_at IS NOT NULL) LIMIT 1`, tn, now).Scan(&moved); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `UPDATE messages SET msg_id = $2::uuid WHERE tenant_id = $1 AND msg_id = (
			SELECT msg_id FROM messages WHERE tenant_id = $1 AND archived_at IS NOT NULL AND task_id <> $3::uuid ORDER BY msg_id LIMIT 1)`, tn, moved, lobby)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.pool.Exec(ctx, `ANALYZE messages, topic_priorities`); err != nil {
		t.Fatal(err)
	}
	q := TopicQuery{Reader: "HUM-1", ReaderChannels: []string{"c1", "c2"}, Limit: 1000, Now: now, PriorityBand: 1, Lobby: lobby}
	sql, args := viewTopicsSQL(tn, q)
	m := walkArchivedRe.FindStringSubmatch(sql)
	old := sql
	if m == nil {
		t.Error("the walk does not probe the archived rows by topic")
	} else {
		old = strings.Replace(sql, m[0], archivedTopicHideSQL("l", m[1], m[2]), 1)
	}
	read := func(sql string) (out []string) {
		t.Helper()
		if err := pg.queryTenantNoJIT(ctx, tn, sql, args, func(r pgx.Rows) error {
			v, err := r.Values()
			if err == nil {
				out = append(out, fmt.Sprint(v[0]))
			}
			return err
		}); err != nil {
			t.Fatal(err)
		}
		return out
	}
	got, want := read(sql), read(old)
	if len(want) == 0 || !reflect.DeepEqual(got, want) {
		t.Fatalf("%d topics, want the %d of the one-OR form in its order", len(got), len(want))
	}
	if !slices.Contains(got, lobby) {
		t.Error("the lobby is hidden by an archived reply")
	}
	if slices.Contains(got, moved) {
		t.Error("a topic whose archived card left it is listed")
	}
	var band float64
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, `SELECT count(*) FROM topic_priorities WHERE tenant_id = $1 AND priority = 1`, tn).Scan(&band)
	}); err != nil {
		t.Fatal(err)
	}
	archivedRows := func(sql string) (n float64) {
		readPlan(t, pg, pgScopeTenantNoJIT, tn, sql, args, func(p readPlanNode) {
			if p.Alias == "z" {
				n += (p.Rows + p.Removed) * p.Loops // read, kept or not
			}
		})
		return n
	}
	if n := archivedRows(sql); n > 2*band {
		t.Errorf("%.0f archived rows read for a band of %.0f topics, want at most 2 a topic", n, band)
	}
	n := archivedRows(old)
	t.Logf("band of %.0f topics: %.0f archived rows read, the one-OR form %.0f", band, archivedRows(sql), n)
	if n <= 2*band { // CONTROL
		t.Errorf("CONTROL: the one-OR form read %.0f archived rows, the test cannot see it", n)
	}
}
