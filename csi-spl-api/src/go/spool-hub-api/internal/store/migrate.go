package store

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// migrateLockKey serialises concurrent migrators (pg_advisory_lock).
const migrateLockKey = 0x5b001

// Applied is one migration the runner applied or skipped. In a dry run an
// entry that is not Skipped is pending: it ran inside a transaction that was
// rolled back, and was not applied.
type Applied struct {
	File    string
	Skipped bool   // already applied with the same sha256
	SHA256  string // hex sha256 of the file's bytes
}

// MigrateOption changes how Migrate runs.
type MigrateOption int

// DryRun is Migrate's pre-upgrade check (spool migrate --dry-run, SPL-2166).
// It takes and releases the same advisory lock and verifies the sha256 pin
// of every applied file. It then runs the pending files, in filename order,
// inside ONE transaction that it always rolls back, so a file that does not
// parse or does not apply on this schema is reported by name. It creates no
// ledger table and records nothing. A noTxMarker file is reported pending
// but not tried (a transaction refuses it). Until the rollback, the pending DDL holds
// the same table locks that a real run would take.
const DryRun MigrateOption = 1

// Migrate applies every *.sql file in dir to the database, in filename order,
// each in its own transaction (a noTxMarker file outside one), recording (filename, sha256) in
// spool_schema_migrations. An applied file whose bytes changed is a hard
// error (forward-only). Re-running is a no-op. The SQL source of truth is
// csi-spl-rdb/src/sql/postgres/spool-hub/, read at runtime (go:embed cannot
// reach outside the Go module).
func Migrate(ctx context.Context, pool *pgxpool.Pool, dir string, opts ...MigrateOption) ([]Applied, error) {
	dryRun := slices.Contains(opts, DryRun)
	files, err := filepath.Glob(filepath.Join(dir, "*.sql"))
	if err != nil {
		return nil, err
	}
	if len(files) == 0 {
		return nil, fmt.Errorf("no *.sql migrations in %s", dir)
	}
	sort.Strings(files)

	conn, err := pool.Acquire(ctx)
	if err != nil {
		return nil, err
	}
	defer conn.Release()
	if _, err := conn.Exec(ctx, `SELECT pg_advisory_lock($1)`, migrateLockKey); err != nil {
		return nil, err
	}
	defer func() {
		// The unlock must survive a cancelled ctx (or the lock outlives the run
		// on a pooled conn), but bounded: a dead DB must not hang the caller.
		uctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 10*time.Second)
		defer cancel()
		conn.Exec(uctx, `SELECT pg_advisory_unlock($1)`, migrateLockKey) //nolint:errcheck
	}()
	ledger, err := migrationLedger(ctx, conn, dryRun)
	if err != nil {
		return nil, err
	}

	// A data migration sees every tenant (rdb 0014 RLS); the scope is
	// transaction-local, like store.asOperator's.
	scope := pgScopeOperator
	var out []Applied
	var pending []pendingFile
	for _, f := range files {
		a, raw, err := checkMigrationPin(ctx, conn, ledger, f)
		if err != nil {
			return out, err
		}
		switch {
		case a.Skipped:
		case dryRun && strings.HasPrefix(raw, noTxMarker):
			// Reported pending, not tried: it cannot run in the dry run's transaction.
		case dryRun:
			pending = append(pending, pendingFile{name: a.File, sql: raw})
		default:
			if err := applyMigration(ctx, conn, scope, a, raw); err != nil {
				return out, err
			}
		}
		out = append(out, a)
	}
	if len(pending) > 0 {
		return out, tryPending(ctx, conn, scope, pending)
	}
	return out, nil
}

// migrationLedger makes sure spool_schema_migrations exists and reports
// whether it does. A dry run creates nothing: with no ledger table every
// file is pending.
func migrationLedger(ctx context.Context, conn *pgxpool.Conn, dryRun bool) (bool, error) {
	if dryRun {
		var ok bool
		err := conn.QueryRow(ctx, `SELECT to_regclass('spool_schema_migrations') IS NOT NULL`).Scan(&ok)
		return ok, err
	}
	_, err := conn.Exec(ctx, `CREATE TABLE IF NOT EXISTS spool_schema_migrations (
		filename   text        PRIMARY KEY,
		sha256     text        NOT NULL,
		applied_at timestamptz NOT NULL DEFAULT now())`)
	return err == nil, err
}

// checkMigrationPin reads one file and compares its sha256 with the ledger:
// Skipped when applied with the same bytes, an error when the bytes changed
// (forward-only) or the file is empty, else a pending entry and its SQL.
func checkMigrationPin(ctx context.Context, conn *pgxpool.Conn, ledger bool, path string) (Applied, string, error) {
	name := filepath.Base(path)
	raw, err := os.ReadFile(path)
	if err != nil {
		return Applied{}, "", err
	}
	sum := sha256.Sum256(raw)
	a := Applied{File: name, SHA256: hex.EncodeToString(sum[:])}

	var have string
	err = pgx.ErrNoRows
	if ledger {
		err = conn.QueryRow(ctx, `SELECT sha256 FROM spool_schema_migrations WHERE filename = $1`, name).Scan(&have)
	}
	switch {
	case err == nil && have == a.SHA256:
		a.Skipped = true
		return a, "", nil
	case err == nil:
		return a, "", fmt.Errorf("migration %s was applied with sha256 %s but the file now hashes %s (forward-only: add a new file instead)", name, have, a.SHA256)
	case err != pgx.ErrNoRows:
		return a, "", err
	}
	if strings.TrimSpace(string(raw)) == "" {
		return a, "", fmt.Errorf("migration %s is empty", name)
	}
	return a, string(raw), nil
}

// noTxMarker opens a file that runs outside a transaction: CREATE INDEX
// CONCURRENTLY, which a transaction refuses, builds without blocking writes
// (SPL-9749 part 3). Such a file holds ONE statement (several in one query
// are one implicit transaction) and needs no tenant scope. A failed
// concurrent build leaves an INVALID index that IF NOT EXISTS would skip on
// the next run, so the index the statement names is dropped, when invalid,
// before the statement and after a failure. Two runners know the marker: this
// one, and the tests' psql runner
// csi-spl-orc/src/bash/tests/rdb-migrate-psql.inc.sh.
const noTxMarker = "-- spool:migrate no-transaction"

// A concurrent build waits for every open writer of its table. noTxTimeout
// ends the statement of a noTxMarker file, and the drop before it, with an
// error: the deploy job (workflow 20) is cut at 30 min, so the worst case
// here (two statements and the clean-up, 10.5 min) fails the migrate step
// with its reason and leaves the job time to end by itself.
// noTxCleanupTimeout ends the drop after a failure. Vars for the tests.
var noTxTimeout, noTxCleanupTimeout = 5 * time.Minute, 30 * time.Second

// applyMigration applies one file and records it, in one transaction, or for
// a noTxMarker file the statement alone and then the record.
func applyMigration(ctx context.Context, conn *pgxpool.Conn, scope string, a Applied, sql string) error {
	if strings.HasPrefix(sql, noTxMarker) {
		index := noTxIndexName(sql)
		if err := dropInvalidIndex(ctx, conn, index, noTxTimeout); err != nil {
			return err
		}
		if err := execBounded(ctx, conn, sql, noTxTimeout); err != nil {
			// Its own context: a cancelled run cleans up too.
			return errors.Join(fmt.Errorf("apply %s: %w", a.File, err),
				dropInvalidIndex(context.WithoutCancel(ctx), conn, index, noTxCleanupTimeout))
		}
		_, err := conn.Exec(ctx, `INSERT INTO spool_schema_migrations (filename, sha256) VALUES ($1, $2)`, a.File, a.SHA256)
		return err
	}
	return pgx.BeginFunc(ctx, conn, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, scope); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, sql); err != nil {
			return fmt.Errorf("apply %s: %w", a.File, err)
		}
		_, err := tx.Exec(ctx, `INSERT INTO spool_schema_migrations (filename, sha256) VALUES ($1, $2)`, a.File, a.SHA256)
		return err
	})
}

// execBounded runs one statement outside a transaction under a
// statement_timeout, reset afterwards so the pooled connection does not keep
// it. A cancelled ctx cancels the statement on the server and keeps the
// connection (pgx would close it), so the caller can still clean up on it.
func execBounded(ctx context.Context, conn *pgxpool.Conn, sql string, bound time.Duration) (err error) {
	if err := ctx.Err(); err != nil {
		return err
	}
	// The server ends the statement at bound; octx only covers a dead server.
	octx, stop := context.WithTimeout(context.WithoutCancel(ctx), bound+10*time.Second)
	defer stop()
	if _, err := conn.Exec(octx, fmt.Sprintf(`SET statement_timeout = %d`, bound.Milliseconds())); err != nil {
		return err
	}
	defer func() {
		_, rerr := conn.Exec(octx, `RESET statement_timeout`)
		err = errors.Join(err, rerr)
	}()
	sent := make(chan struct{})
	unwatch := context.AfterFunc(ctx, func() {
		defer close(sent)
		_ = conn.Conn().PgConn().CancelRequest(octx) // a lost cancel ends at bound
	})
	_, err = conn.Exec(octx, sql)
	if !unwatch() {
		<-sent // never let a late cancel hit the next statement
	}
	return err
}

// noTxIndexRx reads the index name of a CREATE INDEX CONCURRENTLY statement
// (quoted or not), noTxCommentRx the comments before and in it.
var (
	noTxCommentRx = regexp.MustCompile(`(?s)--[^\n]*|/\*.*?\*/`)
	noTxIndexRx   = regexp.MustCompile(`(?i)^\s*CREATE\s+(?:UNIQUE\s+)?INDEX\s+CONCURRENTLY\s+(?:IF\s+NOT\s+EXISTS\s+)?(?:"([^"]+)"|([a-z_][a-z0-9_$]*))\s+ON\s`)
)

// noTxIndexName is the index the file's statement builds, "" for none.
func noTxIndexName(sql string) string {
	m := noTxIndexRx.FindStringSubmatch(noTxCommentRx.ReplaceAllString(sql, " "))
	if m == nil {
		return ""
	}
	return m[1] + strings.ToLower(m[2])
}

// dropInvalidIndex drops the public schema's index of exactly that name when
// it is INVALID: what a failed CONCURRENTLY build of it left.
func dropInvalidIndex(ctx context.Context, conn *pgxpool.Conn, name string, bound time.Duration) error {
	qctx, stop := context.WithTimeout(ctx, bound)
	defer stop()
	var invalid bool
	if err := conn.QueryRow(qctx, `SELECT EXISTS (SELECT 1 FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
		JOIN pg_namespace n ON n.oid = c.relnamespace
		WHERE NOT i.indisvalid AND n.nspname = 'public' AND c.relname = $1)`, name).Scan(&invalid); err != nil || !invalid {
		return err
	}
	return execBounded(ctx, conn, `DROP INDEX CONCURRENTLY IF EXISTS public.`+pgx.Identifier{name}.Sanitize(), bound)
}

// pendingFile is one dry-run migration not yet in the ledger.
type pendingFile struct {
	name, sql string
}

// tryPending runs the dry run's pending files in order, in one transaction
// that it always rolls back; each file sees the ones before it, as in a real
// run. The pins were all checked before the first file runs.
func tryPending(ctx context.Context, conn *pgxpool.Conn, scope string, pending []pendingFile) error {
	tx, err := conn.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(context.WithoutCancel(ctx)) //nolint:errcheck
	if _, err := tx.Exec(ctx, scope); err != nil {
		return err
	}
	for _, p := range pending {
		if _, err := tx.Exec(ctx, p.sql); err != nil {
			return fmt.Errorf("dry run: %s does not apply: %w", p.name, err)
		}
	}
	return tx.Rollback(ctx)
}
