package store

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// SPL-9749 part 3: a file that opens with noTxMarker runs outside a
// transaction, so CREATE INDEX CONCURRENTLY applies (a transaction refuses
// it); a failed concurrent build leaves no INVALID index and no ledger row,
// and the next run builds it; the dry run reports the file pending without
// trying it. Control: without the marker the same file fails "cannot run
// inside a transaction block".
func TestMigrateNoTransactionFile(t *testing.T) {
	pg := dryRunDB(t)
	ctx := context.Background()
	probe := uid("notx_probe_")
	if _, err := pg.Pool().Exec(ctx, `CREATE TABLE `+probe+` (id int); INSERT INTO `+probe+` VALUES (1), (1)`); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _, _ = pg.Pool().Exec(context.Background(), `DROP TABLE IF EXISTS `+probe) })
	build := "CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS " + probe + "_ix ON " + probe + " (id);\n"
	plain := dryRunDir(t, map[string]string{"9992_" + probe + ".sql": build})
	if _, err := Migrate(ctx, pg.Pool(), plain); err == nil || !strings.Contains(err.Error(), "transaction block") {
		t.Fatalf("no marker: %v, want the transaction refusal", err)
	}
	name := "9993_" + probe + ".sql"
	dir := dryRunDir(t, map[string]string{name: noTxMarker + "\n" + build})
	res, err := Migrate(ctx, pg.Pool(), dir, DryRun)
	if err != nil || len(res) == 0 || res[len(res)-1].File != name || res[len(res)-1].Skipped {
		t.Fatalf("dry run: %v, want %s pending and nothing tried", err, name)
	}
	if _, err := Migrate(ctx, pg.Pool(), dir); err == nil {
		t.Fatal("duplicate keys: the unique build applied")
	}
	if n := notxCount(t, pg, `SELECT count(*) FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid WHERE c.relname = $1`, probe+"_ix"); n != 0 {
		t.Fatalf("failed build left %d index(es) named %s_ix, want none (an INVALID one is skipped by IF NOT EXISTS)", n, probe)
	}
	if n := notxCount(t, pg, `SELECT count(*) FROM spool_schema_migrations WHERE filename = $1`, name); n != 0 {
		t.Fatalf("failed build recorded %s", name)
	}
	if _, err := pg.Pool().Exec(ctx, `DELETE FROM `+probe+` WHERE ctid = (SELECT max(ctid) FROM `+probe+`)`); err != nil {
		t.Fatal(err)
	}
	if _, err := Migrate(ctx, pg.Pool(), dir); err != nil {
		t.Fatalf("rerun: %v", err)
	}
	if n := notxCount(t, pg, `SELECT count(*) FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid WHERE c.relname = $1 AND i.indisvalid`, probe+"_ix"); n != 1 {
		t.Fatalf("rerun: %d valid %s_ix, want 1", n, probe)
	}
	if n := notxCount(t, pg, `SELECT count(*) FROM spool_schema_migrations WHERE filename = $1`, name); n != 1 {
		t.Fatalf("rerun did not record %s", name)
	}
}

func notxCount(t *testing.T, pg *Postgres, sql, arg string) int {
	t.Helper()
	var n int
	if err := pg.Pool().QueryRow(context.Background(), sql, arg).Scan(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

const pairChannelFile = "0433_messages_pair_channel.sql"

// pairChannelPending takes rdb 0433 back (its index and its ledger row), so
// the next Migrate builds it, and returns a writer: an open transaction that
// holds the lock an INSERT on messages takes, which the build waits for.
func pairChannelPending(t *testing.T, pg *Postgres) pgx.Tx {
	t.Helper()
	ctx := context.Background()
	for _, q := range []string{`DROP INDEX CONCURRENTLY IF EXISTS messages_pair_channel`,
		`DELETE FROM spool_schema_migrations WHERE filename = '` + pairChannelFile + `'`} {
		if _, err := pg.Pool().Exec(ctx, q); err != nil {
			t.Fatal(err)
		}
	}
	t.Cleanup(func() { _, _ = Migrate(context.Background(), pg.Pool(), sqlDir(t)) })
	w, err := pg.Pool().Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = w.Rollback(context.Background()) })
	if _, err := w.Exec(ctx, `LOCK TABLE messages IN ROW EXCLUSIVE MODE`); err != nil {
		t.Fatal(err)
	}
	return w
}

// setNoTxBounds shortens the two bounds for one test.
func setNoTxBounds(t *testing.T, build, cleanup time.Duration) {
	b, c := noTxTimeout, noTxCleanupTimeout
	noTxTimeout, noTxCleanupTimeout = build, cleanup
	t.Cleanup(func() { noTxTimeout, noTxCleanupTimeout = b, c })
}

const (
	pairIndexSQL  = `SELECT count(*) FROM pg_index WHERE indexrelid = to_regclass($1)`
	pairValidSQL  = pairIndexSQL + ` AND indisvalid`
	pairLedgerSQL = `SELECT count(*) FROM spool_schema_migrations WHERE filename = $1`
)

// A concurrent build behind an open writer ends with an error at the bound,
// the bound does not stay on the pooled connection, and once the writer is
// gone the next run builds the index and records it once.
func TestMigrateNoTransactionBounded(t *testing.T) {
	pg := dryRunDB(t)
	setNoTxBounds(t, time.Second, time.Second)
	w := pairChannelPending(t, pg)
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	_, err := Migrate(ctx, pg.Pool(), sqlDir(t))
	if err == nil || ctx.Err() != nil || !strings.Contains(err.Error(), "statement timeout") {
		t.Fatalf("behind an open writer: err %v, ctx %v, want the statement timeout", err, ctx.Err())
	}
	for _, c := range pg.Pool().AcquireAllIdle(context.Background()) {
		var got, want string
		err := c.QueryRow(context.Background(), `SELECT setting, reset_val FROM pg_settings WHERE name = 'statement_timeout'`).Scan(&got, &want)
		c.Release()
		if err != nil || got != want {
			t.Fatalf("a pooled connection keeps statement_timeout %q (%v), want its default %q", got, err, want)
		}
	}
	if n := notxCount(t, pg, pairLedgerSQL, pairChannelFile); n != 0 {
		t.Fatal("the timed out build is in the ledger")
	}
	if err := w.Rollback(context.Background()); err != nil {
		t.Fatal(err)
	}
	if _, err := Migrate(context.Background(), pg.Pool(), sqlDir(t)); err != nil {
		t.Fatalf("after the writer ended: %v", err)
	}
	if v, l := notxCount(t, pg, pairValidSQL, "messages_pair_channel"), notxCount(t, pg, pairLedgerSQL, pairChannelFile); v != 1 || l != 1 {
		t.Fatalf("after the writer ended: %d valid index(es), %d ledger row(s), want 1 and 1", v, l)
	}
}

// A cancelled run still drops the INVALID index: the clean-up has its own
// context. The writer ends only once the clean-up waits for it.
func TestMigrateNoTransactionCancelCleansUp(t *testing.T) {
	pg := dryRunDB(t)
	setNoTxBounds(t, 20*time.Second, 10*time.Second)
	w := pairChannelPending(t, pg)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	done := make(chan error, 1)
	go func() { _, err := Migrate(ctx, pg.Pool(), sqlDir(t)); done <- err }()
	waiting := `SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock' AND query LIKE $1`
	waitCount := func(q, arg string) bool {
		for end := time.Now().Add(8 * time.Second); time.Now().Before(end); time.Sleep(20 * time.Millisecond) {
			if notxCount(t, pg, q, arg) > 0 {
				return true
			}
		}
		return false
	}
	if !waitCount(waiting, "-- spool:migrate%") {
		t.Fatal("the build never waited for the writer")
	}
	cancel()
	cleaned := waitCount(waiting, "DROP INDEX CONCURRENTLY%")
	if err := w.Rollback(context.Background()); err != nil {
		t.Fatal(err)
	}
	if err := <-done; err == nil {
		t.Fatal("the cancelled run reported success")
	}
	if n := notxCount(t, pg, pairIndexSQL, "messages_pair_channel"); !cleaned || n != 0 {
		t.Fatalf("after a cancel: clean-up ran %v, %d index(es) left, want none", cleaned, n)
	}
	if n := notxCount(t, pg, pairLedgerSQL, pairChannelFile); n != 0 {
		t.Fatal("the cancelled build is in the ledger")
	}
}

// Only the index the CREATE INDEX statement names is dropped: 0433's text
// holds the word channel, and an INVALID index of that name stays.
func TestMigrateNoTransactionKeepsOtherInvalidIndex(t *testing.T) {
	pg := dryRunDB(t)
	ctx := context.Background()
	if err := pairChannelPending(t, pg).Rollback(ctx); err != nil {
		t.Fatal(err)
	}
	probe := uid("notx_other_")
	if _, err := pg.Pool().Exec(ctx, `CREATE TABLE `+probe+` (id int); INSERT INTO `+probe+` VALUES (1), (1)`); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _, _ = pg.Pool().Exec(context.Background(), `DROP TABLE IF EXISTS `+probe) })
	if _, err := pg.Pool().Exec(ctx, `CREATE UNIQUE INDEX CONCURRENTLY channel ON `+probe+` (id)`); err == nil {
		t.Fatal("the duplicate keys built a unique index")
	}
	if _, err := Migrate(ctx, pg.Pool(), sqlDir(t)); err != nil {
		t.Fatal(err)
	}
	if n := notxCount(t, pg, pairIndexSQL, "channel"); n != 1 {
		t.Fatalf("the INVALID index channel of another table: %d left, want 1", n)
	}
}

func TestNoTxIndexName(t *testing.T) {
	for sql, want := range map[string]string{
		noTxMarker + "\nCREATE INDEX CONCURRENTLY IF NOT EXISTS a_b ON t (x);":               "a_b",
		"-- CREATE INDEX CONCURRENTLY no ON t\nCREATE UNIQUE INDEX CONCURRENTLY A1 ON t (x)": "a1",
		"/* CREATE INDEX c1 ON t */ create index concurrently \"Q x\" on t (x)":              "Q x",
		"CREATE INDEX CONCURRENTLY ON t (x)":                                                 "",
		"REINDEX INDEX CONCURRENTLY a_b;":                                                    "",
		"":                                                                                   "",
	} {
		if got := noTxIndexName(sql); got != want {
			t.Errorf("noTxIndexName(%q) = %q, want %q", sql, got, want)
		}
	}
}
