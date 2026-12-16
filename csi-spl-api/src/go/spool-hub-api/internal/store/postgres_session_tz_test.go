package store

import (
	"context"
	"os"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5"
)

// SPL-8166: every store connection runs its session in UTC, whatever the
// server's default or the DSN asks, so a timestamptz bucket is the same on a
// Helsinki, an Amsterdam and a UTC box. The DSN below asks for Helsinki,
// whose 1500 offset (LMT +1:39:49) is not a whole minute: date_trunc of a
// UTC minute in that session is not the minute (rdb 0199's minute_bucket
// CHECK). RED CONTROL: without pinSessionUTC in OpenPostgres the session
// reads Europe/Helsinki and the bucket check is false.
func TestPostgresSessionUTC(t *testing.T) {
	cc, err := pgx.ParseConfig("postgres://u@localhost/db?TimeZone=Europe/Helsinki")
	if err != nil {
		t.Fatal(err)
	}
	pinSessionUTC(cc)
	if len(cc.RuntimeParams) != 1 || cc.RuntimeParams["timezone"] != "UTC" {
		t.Fatalf("runtime params %v, want only timezone=UTC", cc.RuntimeParams)
	}
	dsn := os.Getenv("SPOOL_TEST_PG_DSN")
	if dsn == "" {
		t.Skip("SPOOL_TEST_PG_DSN unset")
	}
	sep := "?"
	if strings.Contains(dsn, "?") {
		sep = "&"
	}
	ctx := context.Background()
	pg, err := OpenPostgres(ctx, dsn+sep+"timezone=Europe/Helsinki")
	if err != nil {
		t.Fatal(err)
	}
	defer pg.Close()
	copied, err := pgx.ConnectConfig(ctx, pg.pool.Config().ConnConfig.Copy())
	if err != nil {
		t.Fatal(err)
	}
	defer copied.Close(ctx)
	for name, q := range map[string]interface {
		QueryRow(context.Context, string, ...any) pgx.Row
	}{"pool": pg.pool, "copied conn": copied} {
		var zone string
		var whole bool
		if err := q.QueryRow(ctx, `SELECT current_setting('TimeZone'),
			date_trunc('minute', '1500-07-01 10:00:00+00'::timestamptz) = '1500-07-01 10:00:00+00'::timestamptz`).Scan(&zone, &whole); err != nil {
			t.Fatal(err)
		}
		if zone != "UTC" || !whole {
			t.Fatalf("%s: session zone %q, UTC minute is a whole minute: %v; want UTC, true", name, zone, whole)
		}
	}
}
