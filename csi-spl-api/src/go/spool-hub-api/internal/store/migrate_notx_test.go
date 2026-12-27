package store

import (
	"context"
	"strings"
	"testing"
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
