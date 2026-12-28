#!/usr/bin/env bash
# shellcheck disable=SC2319 # ok reads the $? of the condition before it, on purpose
# shellcheck disable=SC2016 # the runner's snippet expands in the child shell, on purpose
#------------------------------------------------------------------------------
# Purpose: the rows of do_spl_workspace_delete_drill_seed (spec 203 row B8,
#          SPL-9513) against a REAL throwaway Postgres with every migration of
#          csi-spl-rdb, as the hub's NON-owner login, so row level security
#          and the triggers bind. spl-workspace-delete-drill-seed.tst.sh stubs
#          the DB, so a wrong column would pass it.
#   1. every table of the drill has a row, counted by the deletion's own
#      counter; both docs (one locked to its person), four sections, one key
#   2. a second run writes nothing twice; a sibling workspace is untouched
#   3. an unknown workspace is refused and no row is left
#   4. RED CONTROLS: without the person's scope the locked doc is refused,
#      without the workspace scope the vendor key is, and a table that is no
#      longer written is named
#   No SKIP: where no Postgres can start this FAILS (CI: the orc-suite job).
#------------------------------------------------------------------------------
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ_ROOT="$(cd "$HERE/../../.." && pwd)"; APP_ROOT="$(cd "$PROJ_ROOT/.." && pwd)"
FUNC="$PROJ_ROOT/src/bash/run/spl-workspace-delete-drill-seed.func.sh"
T="$(mktemp -d)"; fails=0
cleanup() { [[ -n "${PG_CTR:-}" ]] && docker rm -fv "$PG_CTR" >/dev/null 2>&1; rm -rf "$T"; }
trap cleanup EXIT
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }

PG_IMAGE="${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}"
miss=""
command -v docker >/dev/null || miss+=" docker"
command -v psql >/dev/null || miss+=" psql"
[[ -n "$miss" ]] || docker image inspect "$PG_IMAGE" >/dev/null 2>&1 || miss+=" a cached $PG_IMAGE image"
if [[ -n "$miss" ]]; then
  echo "FAIL: no real Postgres can start here (missing:$miss); this test never skips: run it where one can (CI: the wf 10 orc-suite job)"
  exit 1
fi
export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
# shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
spl_export_go_path || { echo "FAIL: no go toolchain"; exit 1; }
BIN="$T/spool"
(cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$BIN" ./cmd/spool) || { fail "spool build"; exit 1; }
PG_CTR="spl-wdds-pg-$$"
docker run -d --rm --pull never --name "$PG_CTR" -e POSTGRES_USER=spool -e POSTGRES_PASSWORD=spool \
  -e POSTGRES_DB=spool_hub -p 127.0.0.1::5432 "$PG_IMAGE" >/dev/null
# shellcheck source=pg-throwaway.inc.sh
source "$HERE/pg-throwaway.inc.sh"
PGPORT="$(pg_throwaway_port "$PG_CTR")" || exit 1
for _ in $(seq 1 60); do docker exec "$PG_CTR" pg_isready -U spool -d spool_hub -h 127.0.0.1 >/dev/null 2>&1 && break; sleep 0.5; done
OWNER_DSN="postgres://spool:spool@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
RT_DSN="postgres://spool_rt:rt@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
"$BIN" migrate --db "$OWNER_DSN" --sql-dir "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub" >/dev/null || { fail "migrate"; exit 1; }
psql_owner() { psql -X -q -v ON_ERROR_STOP=1 -At "$OWNER_DSN" "$@"; }
# A NON-owner, non-superuser login: only then does FORCE ROW LEVEL SECURITY bind.
psql_owner -c "CREATE ROLE spool_rt LOGIN NOCREATEDB NOCREATEROLE PASSWORD 'rt'" >/dev/null
psql_owner -v runtime_role=spool_rt -f "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql" >/dev/null || { fail "grants"; exit 1; }

for t in e2e-del-0a1b2c3d e2e-del-0a1b2c3e wsb; do
  psql_owner -c "INSERT INTO tenants (tenant_id, root_pubkey) VALUES ('$t', decode(repeat('ab', 32), 'hex'))" >/dev/null || fail "seed $t"
done

# rows <func file> <workspace>: _spl_wdds_rows of that file; sets out and rc
rows() {
  out=$(env R="$PROJ_ROOT" F="$1" WS="$2" RT_DSN="$RT_DSN" OWNER_DSN="$OWNER_DSN" ENV=dev bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in "$R"/lib/bash/funcs/*.func.sh; do source "$f"; done
    source "$F"
    do_spl_cloud_dispatch() { if [[ "$3" == owner ]]; then echo "$OWNER_DSN"; else echo "$RT_DSN"; fi; }
    spl_via_proxy() { local d; d="$(spl_read_dsn)"; SPL_PROXY_DSN="$d" "$@"; }
    _spl_wdds_rows "$WS" "csitea/$WS"' 2>&1 </dev/null); rc=$?
}
# counts <workspace>: "<table> <n>" per table that has rows of it
counts() {
  psql_owner -c "BEGIN; SET LOCAL app.rls_scope = 'operator';
    SELECT table_name || ' ' || row_count FROM spool_workspace_table_counts('$1') WHERE row_count > 0 ORDER BY 1; COMMIT;"
}
ok() { if (($2 == 0)); then pass "$1"; else fail "$1: rc=$rc $(tail -4 <<<"$out" | tr '\n' ';')"; fi; }
WS=e2e-del-0a1b2c3d WS2=e2e-del-0a1b2c3e
sib="$(counts wsb)"

rows "$FUNC" "$WS"; [[ $rc == 0 && "$out" == "OK rows of '$WS' in all "* ]]; ok "1. every table of the drill has a row" $?
one="$(counts "$WS")"
for w in 'workspace_doc 2' 'workspace_doc_item 4' 'workspace_vendor_keys 1' 'messages 2' 'public_export_workspace.workspace_id 1' 'scheduled_tasks.instance_tenants 1'; do
  grep -x "$w" <<<"$one" >/dev/null; ok "1. counted: $w" $?
done
[[ "$(psql_owner -c "SELECT count(*) FROM messages WHERE tenant_id = '$WS' AND has_poll")" == 1 ]]; ok "1. one message is a poll" $?
[[ "$(psql_owner -c "SELECT count(*) FROM scheduled_tasks WHERE '$WS' = ANY (instance_tenants) AND state <> 'paused'")$(
  psql_owner -c "SELECT count(*) FROM repo_doc_edits WHERE tenant_id = '$WS' AND status <> 'superseded'")" == 00 ]]; ok "1. nothing a hub worker would pick up" $?

rows "$FUNC" "$WS"; [[ $rc == 0 && "$(counts "$WS")" == "$one" ]]; ok "2. a second run writes nothing twice" $?
[[ -n "$sib" && "$(counts wsb)" == "$sib" ]]; ok "2. the sibling workspace is untouched" $?

rows "$FUNC" e2e-del-ffffffff
[[ $rc != 0 && -z "$(counts e2e-del-ffffffff)" ]] && grep 'no such workspace' <<<"$out" >/dev/null; ok "3. an unknown workspace is refused" $?

# control <name> <sed expr> <text the failure holds>: on a workspace not seeded yet
control() {
  local m="$T/$1/seed.func.sh" sql=assets/spl-workspace-delete-drill-seed.sql
  mkdir -p "$T/$1/assets"; cp "$FUNC" "$m"; sed "$2" "${FUNC%/*}/$sql" >"$T/$1/$sql"
  if cmp -s "${FUNC%/*}/$sql" "$T/$1/$sql"; then fail "4. CONTROL $1: the sed changed nothing"; return; fi
  rows "$m" "$WS2"; [[ $rc != 0 ]] && grep -F "$3" <<<"$out" >/dev/null; ok "4. CONTROL $1: refused ($(tail -1 <<<"$out" | cut -c1-90))" $?
}
control no-person-scope "/set_config('app.doc_human_id'/d" 'workspace_doc'
control no-workspace-scope "/set_config('app.tenant_id'/d" 'workspace_vendor_keys'
control table-not-written '/INSERT INTO auth_replica_audit/d' 'in: auth_replica_audit'

echo "---"; (( fails == 0 )) && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
