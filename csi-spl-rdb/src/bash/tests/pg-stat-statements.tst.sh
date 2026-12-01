#!/usr/bin/env bash
# rdb NNNN_pg_stat_statements.sql (spec 027 R2, SPL-6999): on a throwaway
# Postgres that preloads pg_stat_statements (as Cloud SQL does), migrate with
# the real `spool migrate` as a PLAIN owner (the tests' path: it must pass and
# create nothing, since the extension is not trusted), then apply the file as
# a superuser (the managed admin path: it creates the extension), twice, and
# check a plain runtime-like login counts rows of pg_stat_statements but may
# not reset it.
# RED CONTROLS: without the file `ls *_pg_stat_statements.sql` finds nothing,
# the script prints FAIL and exits 1; with SPOOL_TEST_SQL_DIR pointing at a
# copy whose file is a bare CREATE EXTENSION (no guard), the plain-owner
# migrate fails and the script prints FAIL and exits 1.
# Postgres: a locally CACHED postgres image (never pulled; it carries the
# contrib extensions), else local server binaries that ship
# pg_stat_statements; with neither it skips (exit 0), the
# messages-mc-id.tst.sh shape. The spool binary: $SPOOL_BIN, else built from
# csi-spl-api.
# Usage: bash csi-spl-rdb/src/bash/tests/pg-stat-statements.tst.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../../../.." && pwd)"
SQL_DIR="${SPOOL_TEST_SQL_DIR:-$ROOT/csi-spl-rdb/src/sql/postgres/spool-hub}"
MIG="$(cd "$SQL_DIR" && ls -- *_pg_stat_statements.sql 2>/dev/null || true)"
[ -n "$MIG" ] || { echo "FAIL - no *_pg_stat_statements.sql in $SQL_DIR: the extension is never created"; exit 1; }
PG_IMAGE="${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}"
OWNER=spool_app
READER=spool_rt

WORK="$(mktemp -d)"
PG_BIN="${PG_BIN:-$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -1 || true)}"
PG_CTR=""
cleanup() {
  [ -x "${PG_BIN:-/nonexistent}/pg_ctl" ] && "$PG_BIN/pg_ctl" -D "$WORK/pgdata" -m immediate stop >/dev/null 2>&1 || true
  [ -n "$PG_CTR" ] && docker rm -fv "$PG_CTR" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

local_has_pgss() {
  [ -n "$PG_BIN" ] && [ -x "$PG_BIN/initdb" ] && [ -x "$PG_BIN/pg_config" ] &&
    [ -f "$("$PG_BIN/pg_config" --sharedir)/extension/pg_stat_statements.control" ]
}

if command -v docker >/dev/null && docker image inspect "$PG_IMAGE" >/dev/null 2>&1; then
  PG_CTR="spool-rdb-pgss-test-$$"
  docker run -d --rm --label "csi-spl.lane=${AGENT_ID:-${SPOOL_AGENT_ID:-}}" --pull never --name "$PG_CTR" \
    -e POSTGRES_USER=spool -e POSTGRES_PASSWORD=spool -e POSTGRES_DB=spool -p 127.0.0.1::5432 "$PG_IMAGE" \
    -c shared_preload_libraries=pg_stat_statements >/dev/null
  PGPORT="$(docker port "$PG_CTR" 5432 | sed -n 1p | sed 's/.*://')"
  for _ in $(seq 1 60); do
    docker exec "$PG_CTR" pg_isready -U spool -h 127.0.0.1 >/dev/null 2>&1 && break
    sleep 0.5
  done
  dsn() { echo "postgres://$OWNER:$OWNER@127.0.0.1:$PGPORT/$1?sslmode=disable"; }
  psql_as() { docker exec -i "$PG_CTR" psql -X -q -v ON_ERROR_STOP=1 "$@"; }
elif local_has_pgss; then
  PG_CTR=""
  PGPORT="$(( 20000 + RANDOM % 20000 ))"
  "$PG_BIN/initdb" -D "$WORK/pgdata" -U spool -A trust >/dev/null
  "$PG_BIN/pg_ctl" -D "$WORK/pgdata" -l "$WORK/pg.log" -w \
    -o "-k $WORK -p $PGPORT -c listen_addresses='' -c shared_preload_libraries=pg_stat_statements" start >/dev/null
  dsn() { echo "postgres://$OWNER@/$1?host=$WORK&port=$PGPORT&sslmode=disable"; }
  psql_as() { "$PG_BIN/psql" -X -q -v ON_ERROR_STOP=1 -h "$WORK" -p "$PGPORT" "$@"; }
else
  echo "skip - no cached $PG_IMAGE image and no local server binaries with pg_stat_statements; $MIG test not run"
  exit 0
fi
echo "ok   - temp Postgres up (shared_preload_libraries=pg_stat_statements)"

BIN="${SPOOL_BIN:-}"
if [ -z "$BIN" ]; then
  BIN="$WORK/spool"
  # shellcheck source=/dev/null
  source "$ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
  spl_export_go_path
  ( cd "$ROOT/csi-spl-api/src/go/spool-hub-api" &&
    GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local go build -o "$BIN" ./cmd/spool )
fi

fails=0
q() { psql_as -U "$1" -d hub -tA -c "$2" 2>&1; }
expect() { # <label> <want> <got>
  if [ "$3" = "$2" ]; then echo "ok   - $1: $3"; else echo "FAIL - $1: want '$2', got '$3'"; fails=$((fails + 1)); fi
}
ext_version() { q spool "SELECT coalesce((SELECT extversion FROM pg_extension WHERE extname = 'pg_stat_statements'), 'none')"; }

psql_as -U spool -d postgres -c "CREATE ROLE $OWNER LOGIN PASSWORD '$OWNER' NOSUPERUSER NOBYPASSRLS CREATEROLE"
psql_as -U spool -d postgres -c "CREATE ROLE $READER LOGIN PASSWORD '$READER' NOSUPERUSER NOBYPASSRLS"
psql_as -U spool -d postgres -c "CREATE DATABASE hub OWNER $OWNER"

# 1. the plain owner (every test Postgres): migrate passes, nothing created
out="$("$BIN" migrate --db "$(dsn hub)" --sql-dir "$SQL_DIR" 2>&1)" ||
  { echo "FAIL - spool migrate as the plain owner $OWNER: $(echo "$out" | tail -3)"; exit 1; }
grep "applied $MIG" <<<"$out" >/dev/null || { echo "FAIL - $MIG not applied: $(echo "$out" | tail -3)"; exit 1; }
echo "ok   - spool migrate as the plain owner applies $MIG"
expect "plain owner: extension not created" none "$(ext_version)"
out="$(q "$OWNER" "CREATE EXTENSION pg_stat_statements" || true)"
expect "plain owner: a bare CREATE EXTENSION is refused (why the file guards it)" 1 \
  "$(grep -c 'permission denied' <<<"$out" || true)"

# 2. the admin path (Cloud SQL's migration login): the file creates it, twice
for n in 1 2; do
  out="$({ echo "BEGIN;"; cat "$SQL_DIR/$MIG"; echo "COMMIT;"; } | psql_as -U spool -d hub -f - 2>&1)" ||
    { echo "FAIL - $MIG as a superuser, apply $n: $out"; exit 1; }
  echo "ok   - $MIG applies as a superuser (apply $n)"
done
expect "admin path: extension installed" "$(q spool "SELECT default_version FROM pg_available_extensions WHERE name = 'pg_stat_statements'")" "$(ext_version)"

# 3. a plain runtime-like login counts rows and may not reset them
q "$READER" "SELECT 1" >/dev/null
expect "plain login: SELECT count(*) FROM pg_stat_statements > 0" t \
  "$(q "$READER" "SELECT count(*) > 0 FROM pg_stat_statements")"
expect "plain login: no EXECUTE on pg_stat_statements_reset" f \
  "$(q spool "SELECT bool_or(has_function_privilege('$READER', p.oid, 'EXECUTE')) FROM pg_proc p WHERE p.proname = 'pg_stat_statements_reset'")"

if [ "$fails" -gt 0 ]; then echo "FAIL: $fails check(s) of $MIG"; exit 1; fi
echo "PASS: all pg-stat-statements.tst.sh assertions"
