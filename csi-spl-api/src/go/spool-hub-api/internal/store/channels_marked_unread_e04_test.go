package store

import (
	"context"
	"encoding/json"
	"fmt"
	"math"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// TestMarkedUnreadRangesFromTheMark pins the shape measured on prd t1 (perf
// edition 20261004, E04). Without a received_at range, each mark scans its
// whole channel. Planting the old predicate fails this test.
func TestMarkedUnreadRangesFromTheMark(t *testing.T) {
	sql := newChannelStats("t1").markedUnreadRead(nil, time.Now(), "HUM-1", "00000000-0000-4000-8000-000000000001").sql
	if !strings.Contains(sql, "m.received_at >= mk.at") {
		t.Fatal("marked unread has no received_at range, so each mark scans the whole channel")
	}
}

// markedUnreadLines is one channel, almost all of it already read.
// markedUnreadRowBudget is the ceiling of lines the count reads from messages:
// the markedUnreadTail lines after the mark, the mark's own line and room for
// a few more. It does not depend on which index ranges the read, nor on the
// cache. The planner's statistics are table-wide, so the plan followed what
// else was in the shared test database (SPL-8952, testkit postgres:16):
//   - this tenant alone: messages_received, 21 rows, 47..48 shared buffers;
//   - next to tenants with archived lines: messages_channel, 21 rows, 226
//     buffers, 180 of them the archived-hide anti join probing once per line.
//
// Both range from the mark; the buffers moved with the anti join, not the
// range, and the old 200-buffer budget sat between them. The planted read
// with no received_at range reads the whole channel, 5 000 rows.
const (
	markedUnreadLines     = 5000
	markedUnreadTail      = 20
	markedUnreadRowBudget = 2 * markedUnreadTail
)

// TestMarkedUnreadBufferBudget (Postgres): the count after a mark near the
// end of a long channel reads only the tail from messages, at most
// markedUnreadRowBudget lines, whichever index the planner picks.
func TestMarkedUnreadBufferBudget(t *testing.T) {
	pg := perfStore(t, "")
	ctx := context.Background()
	tid := perfTenant(t, pg)
	t.Cleanup(func() {
		_ = pg.asOperator(ctx, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, `DELETE FROM tenants WHERE tenant_id = $1`, tid)
			return err
		})
	})
	base := time.Now().UTC().Add(-3 * time.Hour).Truncate(time.Second)
	markN := markedUnreadLines - markedUnreadTail
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO messages (tenant_id, msg_id, task_id, channel, ts, from_box, from_id,
			to_box, to_id, kind, body, msg, env_sig, env, received_at, expires_at)
			SELECT $1,
				('20000000-0000-4000-8000-' || lpad(to_hex(g), 12, '0'))::uuid,
				('20000000-0000-4000-8000-' || lpad(to_hex(g), 12, '0'))::uuid,
				'bulk', $2::timestamptz, 'box-a', 'CLE-01', 'box-b', 'HUM-2', 'note', 'b', '{"v":1}', 'sig',
				convert_to('x', 'UTF8'), $2::timestamptz + (g || ' seconds')::interval, $3::timestamptz
			FROM generate_series(1, $4) g`, tid, base, base.Add(30*24*time.Hour), markedUnreadLines)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.pool.Exec(ctx, `ANALYZE messages`); err != nil {
		t.Fatal(err)
	}
	markID := fmt.Sprintf("20000000-0000-4000-8000-%012x", markN)
	reads := map[string]ReadMark{"bulk": {At: base.Add(time.Duration(markN) * time.Second), MsgID: markID}}
	cs := newChannelStats(tid)
	r := cs.markedUnreadRead(reads, time.Now().UTC(), "HUM-1", "00000000-0000-4000-8000-0000000000aa")
	var sum int
	if err := pg.queryTenant(ctx, tid, r.sql, r.args, func(rows pgx.Rows) error {
		var ch string
		var n int
		if err := rows.Scan(&ch, &n); err != nil {
			return err
		}
		if ch == "bulk" {
			sum = n
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if sum != markedUnreadTail {
		t.Fatalf("unread after the mark = %d, want %d", sum, markedUnreadTail)
	}
	indexes, buffers, ms := explainUnread(t, pg, tid, r.sql, r.args)
	read := explainRowsRead(t, pg, tid, r.sql, r.args, "messages", "m")
	t.Logf("PERF marked unread: lines=%d tail=%d rows read=%d shared buffers=%d exec=%.2f ms indexes=%v", markedUnreadLines, markedUnreadTail, read, buffers, ms, indexes)
	if read > markedUnreadRowBudget {
		t.Fatalf("marked unread read %d lines of messages for a tail of %d, budget %d: the mark is no range", read, markedUnreadTail, markedUnreadRowBudget)
	}
}

// explainRowsRead runs EXPLAIN (ANALYZE, FORMAT JSON) of sql in the tenant
// scope and returns the rows the scans of relation as alias fetched: the rows
// they returned plus those their filter and recheck threw away, over every
// loop.
func explainRowsRead(t *testing.T, pg *Postgres, tenant, sql string, args []any, relation, alias string) int {
	t.Helper()
	ctx := context.Background()
	var raw []byte
	if err := pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SET LOCAL statement_timeout = '20s'`); err != nil {
			return err
		}
		return tx.QueryRow(ctx, `EXPLAIN (ANALYZE, FORMAT JSON) `+sql, args...).Scan(&raw)
	}); err != nil {
		t.Fatal(err)
	}
	var doc []struct {
		Plan json.RawMessage `json:"Plan"`
	}
	if err := json.Unmarshal(raw, &doc); err != nil || len(doc) == 0 {
		t.Fatalf("explain json: %v", err)
	}
	read := 0.0
	var walk func(node json.RawMessage)
	walk = func(node json.RawMessage) {
		var n struct {
			Relation string            `json:"Relation Name"`
			Alias    string            `json:"Alias"`
			Rows     float64           `json:"Actual Rows"`
			Loops    float64           `json:"Actual Loops"`
			Filtered float64           `json:"Rows Removed by Filter"`
			Recheck  float64           `json:"Rows Removed by Index Recheck"`
			Plans    []json.RawMessage `json:"Plans"`
		}
		if err := json.Unmarshal(node, &n); err != nil {
			t.Fatal(err)
		}
		if n.Relation == relation && n.Alias == alias {
			read += (n.Rows + n.Filtered + n.Recheck) * n.Loops
		}
		for _, c := range n.Plans {
			walk(c)
		}
	}
	walk(doc[0].Plan)
	return int(math.Round(read))
}
