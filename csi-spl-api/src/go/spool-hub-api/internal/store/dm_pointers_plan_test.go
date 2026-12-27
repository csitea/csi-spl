package store

import (
	"context"
	"fmt"
	"os"
	"slices"
	"sort"
	"strconv"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/jackc/pgx/v5"
)

// SPL-9749 part 3: the DM pointer read costs the page, not the pair's
// history. prd 2026-12-27 16:13Z..19:00Z, "topics dm pointers" was the most
// frequent 503 at the 5 s view limit, on HUM-10's direct message with one
// agent: the read materialized every channel line of the pair, then sorted
// it. The fixture: a pair with n channel lines (plus 2n/5 DM lines between
// them and n lines between the viewer and other agents), a pair with 3
// lines, a pair that never met. Each read stays under a buffer budget
// that a whole-history read cannot meet.
func TestDMPointersReadCostsThePage(t *testing.T) {
	pg := perfStore(t, "")
	ctx := context.Background()
	tid := perfTenant(t, pg)
	t.Cleanup(func() {
		_ = pg.asOperator(ctx, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, `DELETE FROM tenants WHERE tenant_id = $1`, tid)
			return err
		})
	})
	now := time.Now().UTC().Truncate(time.Second)
	seedDMPointerPairs(t, pg, tid, now)
	const budget = 400 // shared buffers; the whole-history read needs thousands
	for _, c := range []struct {
		agent string
		rows  int
	}{{"CLE-07", DMPointerMax}, {"CLE-08", 3}, {"CLE-09", 0}} {
		for _, door := range []bool{false, true} {
			q := DMPointerQuery{Viewer: "HUM-10", Agent: c.agent, Lobby: uuid4(), Now: now}
			args := []any{tid, now, q.Viewer, q.Agent, "", msg.PeersToBox, q.Lobby, DMPointerMax}
			if door {
				q.Reader = q.Viewer
				args = append(args, PublicChannels, []string{})
			}
			rows, err := pg.ViewDMPointers(ctx, tid, q)
			if err != nil || len(rows) != c.rows {
				t.Fatalf("%s door=%v: %d rows %v, want %d", c.agent, door, len(rows), err, c.rows)
			}
			got := make([]string, 0, len(rows))
			for _, r := range rows {
				got = append(got, r.MsgID)
			}
			if want := dmPointersNewest(t, pg, tid, c.agent, now); !slices.Equal(got, want) {
				t.Fatalf("%s door=%v: page %v, want the pair's newest lines in (received_at, msg_id) order %v", c.agent, door, got, want)
			}
			ms, buffers := make([]float64, 0, 5), 0
			for i := 0; i < 5; i++ {
				_, b, m := explainPlan(t, pg, tid, dmPointersSQL(door), args)
				ms, buffers = append(ms, m), b
			}
			sort.Float64s(ms)
			t.Logf("PERF %s door=%v: rows=%d shared buffers=%d exec ms min=%.2f median=%.2f max=%.2f (n=5)",
				c.agent, door, len(rows), buffers, ms[0], ms[2], ms[4])
			if buffers > budget {
				t.Logf("plan:\n%s", dmPointersPlanText(t, pg, tid, dmPointersSQL(door), args))
				t.Fatalf("%s door=%v: %d shared buffers, want <= %d: the read walks the pair's history, not the page", c.agent, door, buffers, budget)
			}
		}
	}
}

// seedDMPointerPairs writes the fixture of TestDMPointersReadCostsThePage and
// analyzes it. Each set's lines alternate direction (viewer on box-wui, agent
// on box-a), older than now, two at each instant: one per direction, so
// the page's order across the arms rests on the msg_id tie-break.
func seedDMPointerPairs(t *testing.T, pg *Postgres, tid string, now time.Time) {
	t.Helper()
	ctx := context.Background()
	n := 8000 // SPL_DM_PLAN_LINES=50000 for the spec 175 measurement (some 5 min to seed)
	if v, err := strconv.Atoi(os.Getenv("SPL_DM_PLAN_LINES")); err == nil && v > 0 {
		n = v
	}
	if err := pg.PutPin(ctx, tid, "box-a", pubkey(), false, now, now); err != nil {
		t.Fatal(err)
	}
	ins := `INSERT INTO messages (tenant_id, msg_id, task_id, channel, ts, from_box, from_id,
		to_box, to_id, kind, body, msg, env_sig, env, received_at, expires_at)
		SELECT $1, gen_random_uuid(), gen_random_uuid(), %[1]s, $2::timestamptz - g * interval '1 second',
			CASE WHEN g %% 2 = 0 THEN 'box-wui' ELSE 'box-a' END, CASE WHEN g %% 2 = 0 THEN $4 ELSE %[2]s END,
			CASE WHEN g %% 2 = 0 THEN 'box-a' ELSE 'box-wui' END, CASE WHEN g %% 2 = 0 THEN %[2]s ELSE $4 END,
			'note', 'line ' || g, '{"v":1}', 'sig', convert_to(repeat('x', 200) || g, 'UTF8'),
			$2::timestamptz - (g / 2) * interval '1 second', $3
		FROM generate_series(1, $5) g`
	for _, s := range []struct {
		channel, viewer, agent string
		n                      int
	}{
		{"'lobby'", "HUM-10", "'CLE-07'", n},
		{"NULL", "HUM-10", "'CLE-07'", 2 * n / 5}, // the DM lines themselves
		{"'lobby'", "HUM-10", "'CLE-08'", 3},
		{"'lobby'", "HUM-10", "'CLE-' || (100 + g % 50)", n}, // the viewer with other agents
		{"'lobby'", "CLE-01", "'CLE-09'", n / 10},            // CLE-09 talks, never with HUM-10
	} {
		q := fmt.Sprintf(ins, s.channel, s.agent)
		if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, q, tid, now.Add(-time.Minute), now.Add(30*24*time.Hour), s.viewer, s.n)
			return err
		}); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := pg.pool.Exec(ctx, `ANALYZE messages`); err != nil {
		t.Fatal(err)
	}
}

// dmPointersPlanText is the read's EXPLAIN (ANALYZE, BUFFERS) as text, for
// the failure message.
func dmPointersPlanText(t *testing.T, pg *Postgres, tid, sql string, args []any) string {
	t.Helper()
	ctx := context.Background()
	out := ""
	if err := pg.inTenant(ctx, tid, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `EXPLAIN (ANALYZE, BUFFERS) `+sql, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var line string
			if err := rows.Scan(&line); err != nil {
				return err
			}
			out += line + "\n"
		}
		return rows.Err()
	}); err != nil {
		t.Fatal(err)
	}
	return out
}

// dmPointersNewest is the reference page: the pair's live channel lines,
// newest first, msg_id text breaking a tie, read with no index trick.
func dmPointersNewest(t *testing.T, pg *Postgres, tid, agent string, now time.Time) []string {
	t.Helper()
	ctx := context.Background()
	var ids []string
	if err := pg.inTenant(ctx, tid, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `SELECT msg_id::text FROM messages WHERE tenant_id = $1 AND channel IS NOT NULL
			AND expires_at > $2 AND ((from_id = 'HUM-10' AND to_id = $3) OR (from_id = $3 AND to_id = 'HUM-10'))
			ORDER BY received_at DESC, msg_id::text DESC LIMIT $4`, tid, now, agent, DMPointerMax)
		if err != nil {
			return err
		}
		ids, err = pgx.CollectRows(rows, pgx.RowTo[string])
		return err
	}); err != nil {
		t.Fatal(err)
	}
	return ids
}
