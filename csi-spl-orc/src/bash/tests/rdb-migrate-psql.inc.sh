#!/usr/bin/env bash
#------------------------------------------------------------------------------
# The rdb migrations applied by psql, for a test that needs the real schema
# but not a `go build` of the whole hub to reach `spool migrate`
# (store.Migrate, csi-spl-api internal/store/migrate.go). The same schema and
# the same ledger rows (SPL-9749). The ONE copy of that runner in shell: a
# test that applies the whole migration folder without the binary uses it.
#   source "$HERE/rdb-migrate-psql.inc.sh"
#   rdb_migrate_sql "$MIG_DIR" >"$T/migrate.sql" && psql -X -q -f "$T/migrate.sql" "$DSN"
# Not taken over from store.Migrate: the advisory lock, the dry run, the time
# bound of a marker file, and the drop of an INVALID index right after a failed
# build (the next run drops it).
# Test: box-purge.tst.sh.
#------------------------------------------------------------------------------

# noTxMarker of migrate.go: a file that opens with it holds one statement and
# runs outside a transaction (CREATE INDEX CONCURRENTLY).
RDB_NO_TX_MARKER='-- spool:migrate no-transaction'

# rdb_migrate_sql <dir> - the psql script on stdout: every *.sql of <dir> in
# filename (byte) order, each in its own transaction under the operator RLS
# scope, a marker file outside one, each recorded with its sha256. A recorded
# file is skipped, or stops the run when its bytes changed. The script stops
# at the first error. Returns 1 when <dir> holds no migration.
rdb_migrate_sql() {
  local dir sums sum f first
  dir="$(cd "$1" && pwd)" && sums="$(cd "$dir" && LC_ALL=C sha256sum -- *.sql)" ||
    { echo "FAIL: no *.sql migrations in $1" >&2; return 1; }
  cat <<'SQL'
\set ON_ERROR_STOP on
SET client_min_messages = warning;
CREATE TABLE IF NOT EXISTS spool_schema_migrations (filename text PRIMARY KEY, sha256 text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now());
SQL
  while read -r sum f; do
    first=''; IFS= read -r first <"$dir/$f"
    printf "\\\\set mig_file '%s'\n\\\\set mig_sum '%s'\n" "$f" "$sum"
    cat <<'SQL'
SELECT count(*) = 0 AS mig_pending, coalesce(bool_or(sha256 <> :'mig_sum'), false) AS mig_changed
  FROM spool_schema_migrations WHERE filename = :'mig_file' \gset
\if :mig_changed
\warn migration :mig_file was applied with another sha256 (forward-only)
DO $$ BEGIN RAISE EXCEPTION 'an applied migration changed'; END $$;
\endif
\if :mig_pending
SQL
    if [[ "$first" == "$RDB_NO_TX_MARKER"* ]]; then
      # The INVALID index of a failed build: IF NOT EXISTS would keep it.
      # Only the index the CREATE INDEX statement names, unquoted.
      printf "\\\\set mig_index '%s'\n" "$(sed 's/--.*//' "$dir/$f" | tr '\n' ' ' |
        sed -nE 's/^ *CREATE +(UNIQUE +)?INDEX +CONCURRENTLY +(IF +NOT +EXISTS +)?([a-z_][a-z0-9_]*) +ON .*/\3/Ip' | tr '[:upper:]' '[:lower:]')"
      cat <<'SQL'
SELECT format('DROP INDEX CONCURRENTLY IF EXISTS public.%I', c.relname)
  FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE NOT i.indisvalid AND n.nspname = 'public' AND c.relname = :'mig_index' \gexec
SQL
      printf "\\\\i '%s'\n" "$dir/$f"
      echo "INSERT INTO spool_schema_migrations (filename, sha256) VALUES (:'mig_file', :'mig_sum');"
    else
      printf "BEGIN;\nSELECT set_config('app.rls_scope', 'operator', true);\n\\\\i '%s'\n" "$dir/$f"
      printf "INSERT INTO spool_schema_migrations (filename, sha256) VALUES (:'mig_file', :'mig_sum');\nCOMMIT;\n"
    fi
    printf '\\endif\n'
  done < <(LC_ALL=C sort -k2 <<<"$sums")
}
