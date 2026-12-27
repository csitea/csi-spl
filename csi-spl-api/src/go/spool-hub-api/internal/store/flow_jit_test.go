package store

import (
	"context"
	"encoding/json"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// SPL-9745: the Flow counts hold hundreds of expressions, and once the
// planner's estimate passed jit_above_cost Postgres compiled all of them on
// every read. Seeded Postgres 16.16, 320k messages, 6 512 read marks, n=5:
// p50 7 509 ms with JIT (6 567 of one run's 7 422 ms compiled 530 functions),
// 831 ms without: past or under the hub's 5 s view limit.

// batchKeeper keeps the statements of every batch a store sends.
type batchKeeper struct{ batches [][]*pgx.QueuedQuery }

func (k *batchKeeper) TraceQueryStart(ctx context.Context, _ *pgx.Conn, _ pgx.TraceQueryStartData) context.Context {
	return ctx
}
func (k *batchKeeper) TraceQueryEnd(context.Context, *pgx.Conn, pgx.TraceQueryEndData) {}
func (k *batchKeeper) TraceBatchStart(ctx context.Context, _ *pgx.Conn, d pgx.TraceBatchStartData) context.Context {
	k.batches = append(k.batches, d.Batch.QueuedQueries)
	return ctx
}
func (k *batchKeeper) TraceBatchQuery(context.Context, *pgx.Conn, pgx.TraceBatchQueryData) {}
func (k *batchKeeper) TraceBatchEnd(context.Context, *pgx.Conn, pgx.TraceBatchEndData)     {}

// jitPlanned: under the batch header scope, with every estimate past the JIT
// threshold, Postgres would compile sql.
func jitPlanned(t *testing.T, pg *Postgres, scope, tenant, sql string, args []any) bool {
	t.Helper()
	ctx := context.Background()
	tx, err := pg.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	if _, err := tx.Exec(ctx, `SELECT set_config('jit', 'on', true), set_config('jit_above_cost', '0', true)`); err != nil {
		t.Fatal(err)
	}
	if _, err := tx.Exec(ctx, scope, tenant); err != nil {
		t.Fatal(err)
	}
	var raw []byte
	if err := tx.QueryRow(ctx, `EXPLAIN (FORMAT JSON) `+sql, args...).Scan(&raw); err != nil {
		t.Fatal(err)
	}
	var doc []map[string]json.RawMessage
	if err := json.Unmarshal(raw, &doc); err != nil || len(doc) != 1 {
		t.Fatalf("plan: %v", err)
	}
	_, ok := doc[0]["JIT"]
	return ok
}

// TestFlowReadsNeverJIT: the statements of the badge count, the raw page, the
// folded page and the live push, as the store sends them, are not compiled.
// CONTROL: the same statements under the plain tenant scope are.
func TestFlowReadsNeverJIT(t *testing.T) {
	base := pgOnly(t)
	ctx := context.Background()
	cfg, err := pgxpool.ParseConfig(os.Getenv("SPOOL_TEST_PG_DSN"))
	if err != nil {
		t.Fatal(err)
	}
	keep := &batchKeeper{}
	cfg.ConnConfig.Tracer = keep
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	pg := &Postgres{pool: pool}

	tid, lobby, now := newTenant(t, base), uuid4(), time.Now().UTC()
	m := msgFor(tid, uuid4(), "box-a", now, now, "env-"+uuid4())
	m.FromID, m.FromBox, m.Channel, m.Body = "c-034", "box-a", "lobby", "@HUM-1 card"
	if _, err := base.InsertMessage(ctx, m); err != nil {
		t.Fatal(err)
	}
	q := FlowQuery{Tenant: tid, Member: "HUM-1", Now: now, Lobby: lobby}
	page := q
	page.Limit = 10
	for _, r := range []struct {
		name string
		stmt int // Flow statements it sends
		read func() error
	}{
		{"counts", 1, func() error { _, err := pg.FlowRead(ctx, q); return err }},
		{"page", 2, func() error { _, err := pg.FlowRead(ctx, page); return err }},
		{"fold", 2, func() error { _, err := pg.FlowFoldRead(ctx, page); return err }},
		{"push", 1, func() error {
			_, err := pg.FlowFanout(ctx, tid, m.MsgID, []string{"HUM-1"}, now, lobby)
			return err
		}},
	} {
		t.Run(r.name, func(t *testing.T) {
			keep.batches = nil
			if err := r.read(); err != nil {
				t.Fatal(err)
			}
			seen := 0
			for _, b := range keep.batches {
				for _, s := range b[1:] {
					if !strings.Contains(s.SQL, "flow_events") {
						continue
					}
					seen++
					if !jitPlanned(t, base, pgScopeTenant, tid, s.SQL, s.Arguments) {
						t.Errorf("CONTROL: statement %d is not compiled under the plain tenant scope either", seen)
					}
					if jitPlanned(t, base, b[0].SQL, tid, s.SQL, s.Arguments) {
						t.Errorf("statement %d is JIT compiled under its header %q", seen, b[0].SQL)
					}
				}
			}
			if seen != r.stmt {
				t.Fatalf("%d Flow statements seen, want %d", seen, r.stmt)
			}
		})
	}
}
