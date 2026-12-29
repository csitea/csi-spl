#!/usr/bin/env bash
# shellcheck disable=SC2319 # ok reads the $? of the condition before it, on purpose
# shellcheck disable=SC2016 # run_fn's snippet expands in the child shell, on purpose
#------------------------------------------------------------------------------
# Purpose: the two statements of do_spl_workspace_offsite_scrub (spec 203 row
#          B10), _spl_wos_due and _spl_wos_mark, run as they are against a REAL
#          throwaway Postgres with every migration of csi-spl-rdb, as a
#          NON-owner login, so row level security binds. The offline test
#          stubs the DB, so which rows are due is proven only here.
#   1. due: only this env's rows past their date and not scrubbed; not one
#      whose workspace was deleted again later and is not due for that; a
#      workspace that exists again says live; an id with a newline or a quote
#      stays on its own line
#   2. mark: that row only, once; a second mark keeps the first time; another
#      env's row is not marked
#   3. RED CONTROLS: without the due date, the scrubbed check, the env, the
#      newer row, the tenants read or the operator scope, 1 does not pass
#   No SKIP: where no Postgres can start this FAILS (CI: the orc-suite job).
#------------------------------------------------------------------------------
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ_ROOT="$(cd "$HERE/../../.." && pwd)"; APP_ROOT="$(cd "$PROJ_ROOT/.." && pwd)"
FUNC="$PROJ_ROOT/lib/bash/funcs/spl-workspace-offsite-journal.func.sh"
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
PG_CTR="spl-wos-pg-$$"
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

uid() { printf '%s0000000-0000-4000-8000-000000000000' "$1"; }
# row <n> <tenant> <env> <due, days from now> [scrubbed_at]
row() {
  psql_owner -v id="$(uid "$1")" -v t="$2" -v e="$3" -v d="$4" -v s="${5:-}" >/dev/null <<'SQL' || fail "seed $1"
SET app.rls_scope = 'operator';
INSERT INTO workspace_deletion_journal (deletion_id, tenant_id, env, started_at, offsite_scrub_due_at, offsite_scrubbed_at, actor, status)
VALUES (:'id', :'t', :'e', now() + (:'d' || ' days')::interval - interval '30 days', now() + (:'d' || ' days')::interval, NULLIF(:'s', '')::timestamptz, 'x', 'verified_zero');
SQL
}
row 1 due1 dev -1
row 2 later dev 1
row 3 done1 dev -9 2026-12-01T00:00:00Z
row 4 due1 prd -1
row 5 again dev -5; row 6 again dev 20
row 7 back dev -3
row 8 $'a"b\nc' dev -2
psql_owner -c "SET session_replication_role = replica; INSERT INTO tenants (tenant_id, root_pubkey) VALUES ('back', decode(repeat('ab', 32), 'hex'))" >/dev/null || fail "seed tenant"

# run_fn <func file> <snippet>: sets out and rc
run_fn() {
  out=$(env R="$PROJ_ROOT" F="$1" SPL_PROXY_DSN="$RT_DSN" ENV=dev SN="$2" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$R/lib/bash/funcs/spl-cloud-cnf.func.sh"; source "$F"
    eval "$SN"' 2>&1 </dev/null); rc=$?
}
ok() { if (($2 == 0)); then pass "$1"; else fail "$1: rc=$rc $(tail -8 <<<"$out" | tr '\n' ';')"; fi; }
WANT="$(uid 7) back true
$(uid 8) a\"b\\nc false
$(uid 1) due1 false"
due_green() { # <func file>
  run_fn "$1" _spl_wos_due
  [[ $rc == 0 && "$(tail -n 1 <<<"$out")" == wos-end ]] &&
    [[ "$(sed '$d' <<<"$out" | jq -r '"\(.id) \(.ws | gsub("\n"; "\\n")) \(.live)"')" == "$WANT" ]]
}
due_green "$FUNC"; ok "1. due: the three rows of dev that are due, oldest first, live told" $?

at() { psql_owner -c "SET app.rls_scope = 'operator'; SELECT count(*) || ' ' || COALESCE(max(offsite_scrubbed_at)::text, '-') FROM workspace_deletion_journal WHERE offsite_scrubbed_at IS NOT NULL AND deletion_id = '$(uid "$1")'"; }
# controls first: they need row 1 still due
control() { # <name> <sed expr>
  local m="$T/$1.func.sh"; sed "$2" "$FUNC" >"$m"
  if cmp -s "$FUNC" "$m"; then fail "3. CONTROL $1: the sed changed nothing"; return; fi
  ! due_green "$m"; ok "3. CONTROL $1: the read does not pass (rc=$rc)" $?
}
control no-due-date 's/ AND j\.offsite_scrub_due_at <= now()//'
control no-scrubbed-check 's/j\.offsite_scrubbed_at IS NULL AND//'
control no-env "s/j\.env = :'env' AND//"
control no-newer-row 's/n\.offsite_scrub_due_at > now()/false/'
control wrong-tenant-read 's/t\.tenant_id = j\.tenant_id/false/'
control no-operator-scope "s/SET LOCAL app.rls_scope = 'operator';//"

run_fn "$FUNC" "_spl_wos_mark $(uid 1)"
[[ $rc == 0 && "$out" == "$(uid 1)" ]]; ok "2. mark: prints the id" $?
first="$(at 1)"
[[ "$first" == "1 "2* && "$(at 2)$(at 5)$(at 7)" == "0 -0 -0 -" ]]; ok "2. that row only is marked" $?
run_fn "$FUNC" "_spl_wos_mark $(uid 1)"
[[ $rc == 0 && "$out" == "$(uid 1)" && "$(at 1)" == "$first" ]]; ok "2. a second mark keeps the first time" $?
run_fn "$FUNC" "_spl_wos_mark $(uid 4)"
[[ -z "$out" && "$(at 4)" == "0 -" ]]; ok "2. a row of another env is not marked" $?
run_fn "$FUNC" _spl_wos_due
[[ $rc == 0 && "$out" != *"$(uid 1)"* && "$out" == *"$(uid 7)"* ]]; ok "2. a marked row is not due again" $?

echo "---"; (( fails == 0 )) && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
