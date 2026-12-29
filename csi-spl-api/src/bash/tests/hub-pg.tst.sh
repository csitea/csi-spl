#!/usr/bin/env bash
# Hub Postgres gate (specs/003 T021, T001b): start a throwaway Postgres in a
# temp dir, run `spool migrate` twice (the second run must be a no-op), run the
# internal/store, hub and auth suites against it under -race (016 T002), then
# drive the M1 demo end to end
# with the real binary: serve, two boxes, cross-box send/recv, queued delivery,
# hub-down pending + flush. spec 072 A45: serve refuses a schema behind its image.
# Postgres comes from local server binaries (initdb) when installed, else from
# a locally CACHED docker image (never pulled); with neither it skips (exit 0),
# or with HUB_PG_REQUIRED=1 fails, rc 127 (the pre-push gate's api-pg part).
# Usage: bash csi-spl-api/src/bash/tests/hub-pg.tst.sh [--have-postgres]
#   --have-postgres: run nothing, rc 0 when one of the two is there, else 1
# SPL-3107: run it, never source it. Sourced, it would run the whole suite in
# the caller's shell (~16 min) and its exit would end that shell. A lane that
# wants a throwaway Postgres DSN runs its command under hub-live-stack.sh,
# which exports SPOOL_TEST_PG_DSN. The guard sits before `set`, so the
# caller's shell options stay untouched.
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  echo "hub-pg.tst.sh: run it with bash, never source it; for a throwaway Postgres DSN run your command under csi-spl-api/src/bash/hub-live-stack.sh, which exports SPOOL_TEST_PG_DSN" >&2
  return 2
fi
set -euo pipefail

# -trimpath (SPL-3171): without it a compile action id holds the package dir,
# so every lane worktree wrote its own copy of each package into the shared
# build cache (sat 2026-10-24: 262 MB per hub-pg compile, 0.45 MB with it,
# n=1); go-test-trimpath.tst.sh holds it. Never for build.sh (main.commit).
export GOFLAGS="-mod=mod -trimpath" GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../use-go-toolchain.sh
source "$HERE/../use-go-toolchain.sh"
spl_export_go_path
# shellcheck source=hub-pg-pool.inc.sh
source "$HERE/hub-pg-pool.inc.sh"
MOD="$HERE/../../go/spool-hub-api"
SQL_DIR="$(cd "$HERE/../../../../csi-spl-rdb/src/sql/postgres/spool-hub" && pwd)"
PG_IMAGE="${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}"
PG_BIN="${PG_BIN:-$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -1 || true)}"
have_pg_bin() { [ -n "$PG_BIN" ] && [ -x "$PG_BIN/initdb" ]; }
have_pg_image() { command -v docker >/dev/null && docker image inspect "$PG_IMAGE" >/dev/null 2>&1; }
if [ "${1:-}" = --have-postgres ]; then
  if have_pg_bin || have_pg_image; then exit 0; fi
  exit 1
fi
pg_box_limits # before the first compile and the local Postgres
echo "limits - at most $HUB_PG_GROUP_JOBS go runs at once, GOMAXPROCS=${GOMAXPROCS:-unset}, nice $(nice)"

WORK="$(mktemp -d)"
PGDATA="$WORK/pgdata"
PG_CTR=""
HUB_PID=""
# A stopped gate (do_stop_pre_push, or its timeout) signals the whole process
# group again while this runs, and killed the docker rm half way: 3 of 6 stops
# left the container up (SPL-9248). So: ignore the repeat, rm in its own session.
cleanup() {
  trap '' TERM INT HUP
  [ -n "$HUB_PID" ] && kill "$HUB_PID" 2>/dev/null || true
  [ -x "${PG_BIN:-/nonexistent}/pg_ctl" ] && "$PG_BIN/pg_ctl" -D "$PGDATA" -m immediate stop >/dev/null 2>&1 || true
  [ -n "$PG_CTR" ] && setsid docker rm -fv "$PG_CTR" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

if have_pg_bin; then
  PGPORT="$(( 20000 + RANDOM % 20000 ))"
  "$PG_BIN/initdb" -D "$PGDATA" -U spool -A trust >/dev/null
  "$PG_BIN/pg_ctl" -D "$PGDATA" -l "$WORK/pg.log" -w \
    -o "-k $WORK -p $PGPORT -c listen_addresses=''" start >/dev/null
  "$PG_BIN/createdb" -h "$WORK" -p "$PGPORT" -U spool spool_hub
  DSN="postgres://spool@/spool_hub?host=$WORK&port=$PGPORT&sslmode=disable"
  echo "ok   - temp Postgres up (local $("$PG_BIN/initdb" --version))"
elif have_pg_image; then
  PG_CTR="spool-hub-pg-test-$$"
  docker run -d --rm --label "csi-spl.lane=${AGENT_ID:-${SPOOL_AGENT_ID:-}}" --pull never --name "$PG_CTR" -e POSTGRES_USER=spool \
    -e POSTGRES_PASSWORD=spool -e POSTGRES_DB=spool_hub -p 127.0.0.1::5432 "$PG_IMAGE" >/dev/null
  PGPORT="$(docker port "$PG_CTR" 5432 | sed -n 1p | sed 's/.*://')"
  for _ in $(seq 1 60); do
    docker exec "$PG_CTR" pg_isready -U spool -d spool_hub -h 127.0.0.1 >/dev/null 2>&1 && break
    sleep 0.5
  done
  DSN="postgres://spool:spool@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
  echo "ok   - temp Postgres up (docker $PG_IMAGE)"
elif [ "${HUB_PG_REQUIRED:-0}" = 1 ]; then
  echo "FAIL - no Postgres server binaries and no cached $PG_IMAGE image: the hub Postgres tests cannot run, and this change needs them (HUB_PG_REQUIRED=1)" >&2
  exit 127
else
  echo "skip - no Postgres server binaries and no cached $PG_IMAGE image; hub Postgres gate not run"
  exit 0
fi

# 017 FR-SEC-013: everything below runs as APP_ROLE, a plain LOGIN role
# that OWNS its databases (so it owns the tables `spool migrate` creates),
# the Cloud SQL hub shape. The bootstrap role above is a superuser, and a
# superuser skips every row level security policy (rdb 0014).
APP_ROLE=spool_app
# SPL-7670 (as SPL-7664 in hub-live-stack.sh): a -c call reads no stdin.
# docker exec -i forwards the caller's terminal; read from a background
# process group (a gate under a pty) it raises SIGTTIN and stops the whole
# gate (STAT T). Only the piped own_sql call below keeps its stdin.
su_sql() {
  if [ -n "$PG_CTR" ]; then docker exec -i "$PG_CTR" psql -q -v ON_ERROR_STOP=1 -U spool -d spool_hub -c "$1" </dev/null
  else "$PG_BIN/psql" -q -v ON_ERROR_STOP=1 -h "$WORK" -p "$PGPORT" -U spool -d spool_hub -c "$1"; fi
}
# CREATEROLE like the Cloud SQL API user that owns the schema there (017
# T029): the owner creates the runtime role below.
su_sql "CREATE ROLE $APP_ROLE LOGIN PASSWORD '$APP_ROLE' NOSUPERUSER NOBYPASSRLS CREATEROLE" >/dev/null
# SPL-4757: temp_file_limit is superuser-only; the grant lets a store test
# open its own pool with a low limit (a DSN runtime parameter) and prove the
# SQL tab's temp-space answer. Nothing else sets it.
su_sql "GRANT SET ON PARAMETER temp_file_limit TO $APP_ROLE" >/dev/null
app_dsn() { # <db>
  if [ -n "$PG_CTR" ]; then echo "postgres://$APP_ROLE:$APP_ROLE@127.0.0.1:$PGPORT/$1?sslmode=disable"
  else echo "postgres://$APP_ROLE@/$1?host=$WORK&port=$PGPORT&sslmode=disable"; fi
}
mkdb() { # <db>: owned by APP_ROLE
  if [ -n "$PG_CTR" ]; then docker exec "$PG_CTR" createdb -U spool -O "$APP_ROLE" "$1"
  else "$PG_BIN/createdb" -h "$WORK" -p "$PGPORT" -U spool -O "$APP_ROLE" "$1"; fi
}
mkdb spool_hub_app
DSN="$(app_dsn spool_hub_app)"
echo "ok   - databases owned by non-superuser role $APP_ROLE (RLS binds it)"

BIN="$WORK/spool"
( cd "$MOD" && go build -o "$BIN" ./cmd/spool )

# SPL-2166: --dry-run on the empty database lists every file as pending and
# creates nothing, not even the ledger table.
app_q() { # <db> <sql>: one value
  if [ -n "$PG_CTR" ]; then docker exec -i "$PG_CTR" psql -X -tA -U spool -d "$1" -c "$2" </dev/null
  else "$PG_BIN/psql" -X -tA -h "$WORK" -p "$PGPORT" -U spool -d "$1" -c "$2"; fi
}
nsql="$(ls "$SQL_DIR"/*.sql | wc -l | tr -d ' ')"
dry0="$("$BIN" migrate --dry-run --db "$DSN" --sql-dir "$SQL_DIR")" || { echo "FAIL - dry run on empty db: $dry0"; exit 1; }
[ "$(echo "$dry0" | grep -c '^pending ')" = "$nsql" ] || { echo "FAIL - dry run did not list $nsql pending: $dry0"; exit 1; }
[ "$(app_q spool_hub_app "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public'")" = 0 ] \
  || { echo "FAIL - dry run created objects in the empty db"; exit 1; }
echo "ok   - spool migrate --dry-run lists $nsql pending file(s) on an empty db and creates nothing"

out1="$("$BIN" migrate --db "$DSN" --sql-dir "$SQL_DIR")"
out2="$(SPOOL_HUB_DB_DSN="$DSN" SPOOL_HUB_MIGRATIONS_DIR="$SQL_DIR" "$BIN" migrate)"
echo "$out1" | grep 'applied 0001_hub_core.sql' >/dev/null || { echo "FAIL - first migrate: $out1"; exit 1; }
if echo "$out2" | grep '^applied' >/dev/null; then echo "FAIL - second migrate re-applied: $out2"; exit 1; fi
echo "ok   - spool migrate applies $(echo "$out1" | grep -c '^applied') file(s); re-run is a no-op"
dry1="$("$BIN" migrate --dry-run --db "$DSN" --sql-dir "$SQL_DIR")" || { echo "FAIL - dry run after migrate: $dry1"; exit 1; }
echo "$dry1" | grep '^dry run: 0 pending' >/dev/null || { echo "FAIL - dry run after migrate: $dry1"; exit 1; }
echo "ok   - spool migrate --dry-run after the migrate: 0 pending"

# One database per package: `go test` runs packages in parallel, and the
# store suite's retention test calls Sweep(now+31d), which is global by
# design (the hub sweeper). Against a shared database it purged the hub
# suite's queued messages mid-test: TestChannelMentionRouting timed out
# waiting for the drained recv (CI 35436333578; reproduced with the sweep
# SQL in a loop, 4 fails in 40 s against 16/16 clean before; H6).
# 017 FR-SEC-014: RT_ROLE is a runtime role that does NOT own the tables
# (DML grants only), the shape TestRLSHubRoleCannotLiftRLS requires; the
# owner APP_ROLE is its CONTROL.
# 017 T029: the REAL split, the same SQL the cloud action runs
# (csi-rdb spool-hub-roles/): the OWNER creates the runtime role and grants
# it DML only, per database, after its migrate.
RT_ROLE=spool_rt
ROLES_SQL="$(cd "$SQL_DIR/../spool-hub-roles" && pwd)"
own_sql() { # <db> <file> [psql -v args]: run a roles file AS THE OWNER (SET ROLE $APP_ROLE)
  local db="$1" f="$2"; shift 2
  { echo "SET ROLE $APP_ROLE;"; cat "$f"; } |
  if [ -n "$PG_CTR" ]; then docker exec -i "$PG_CTR" psql -X -q -v ON_ERROR_STOP=1 -U spool -d "$db" "$@" -f -
  else "$PG_BIN/psql" -X -q -v ON_ERROR_STOP=1 -h "$WORK" -p "$PGPORT" -U spool -d "$db" "$@" -f -; fi
}
own_sql spool_hub_app "$ROLES_SQL/runtime-role.sql" -v runtime_role="$RT_ROLE" -v runtime_verifier="$RT_ROLE" >/dev/null
own_sql spool_hub_app "$ROLES_SQL/runtime-role.sql" -v runtime_role="$RT_ROLE" -v runtime_verifier="$RT_ROLE" >/dev/null # idempotent
own_sql spool_hub_app "$ROLES_SQL/runtime-grants.sql" -v runtime_role="$RT_ROLE" >/dev/null
# SPL-984 (029 D3): the runtime login carries its own timeouts, set by the
# owner (CREATEROLE, like the cloud) - not by a superuser.
cfg="$(su_sql "SELECT ',' || array_to_string(rolconfig, ',') FROM pg_roles WHERE rolname = '$RT_ROLE'")"
{ echo "$cfg" | grep '[^_]statement_timeout=30s' >/dev/null && echo "$cfg" | grep 'idle_in_transaction_session_timeout=60s' >/dev/null; } ||
  { echo "FAIL - runtime role timeouts: '$cfg'"; exit 1; }
echo "ok   - 029 D3: $RT_ROLE has statement_timeout=30s, idle_in_transaction_session_timeout=60s"
rt_dsn() { # <db>
  if [ -n "$PG_CTR" ]; then echo "postgres://$RT_ROLE:$RT_ROLE@127.0.0.1:$PGPORT/$1?sslmode=disable"
  else echo "postgres://$RT_ROLE@/$1?host=$WORK&port=$PGPORT&sslmode=disable"; fi
}
# specs/091 T004 (fence 1): the public dataset's two logins, by the same
# role files do_spl_public_export_role runs as the owner; the password is the
# login's name (trust auth locally, scram in docker). The store suite reads
# their DSNs (TestPublicExportGrantsLive, TestPublicNamesLoginReadsNamesOnly).
login_dsn() { # <role> <db>
  if [ -n "$PG_CTR" ]; then echo "postgres://$1:$1@127.0.0.1:$PGPORT/$2?sslmode=disable"
  else echo "postgres://$1@/$2?host=$WORK&port=$PGPORT&sslmode=disable"; fi
}
public_logins() { # <db>: a migrated db
  own_sql "$1" "$ROLES_SQL/public-export-role.sql" -v export_verifier=spool_public_export >/dev/null
  own_sql "$1" "$ROLES_SQL/public-export-grants.sql" >/dev/null
  own_sql "$1" "$ROLES_SQL/public-names-role.sql" -v names_verifier=spool_public_names >/dev/null
}
# An explicit -timeout, not go test's default 10m: under -race on the shared
# CI runner store took 106..503 s green and hit 600 s twice (runs 37623893526,
# 37635707328; hub 568 s in the first), no single test over 26 s (353 tests,
# the slowest TestSearchTopicsIndexPathEqualsScan) - breadth, not a hang.
# 20m is ~2x the worst green (503 s) and still ends a hung test with its
# goroutine dump before the job's timeout-minutes (10_ci-quality.yml) does.
GO_TEST_TIMEOUT="${SPOOL_TEST_GO_TIMEOUT:-20m}"
# spec 113's workspace-doc suites (property 5 seeds x 5,000 ops, 8 writers x
# 500 ops, timing at 11,111 items) run as their own process on their own
# database, beside the store run that skips them: with them inside it the
# store run hit the 20m timeout (runs 37977375803, 37991567317), DB-latency
# bound, not a hang. Locally (docker pg16, load 38, n = 1) they were 207 s of
# the package's 489 s of test time, the property test alone 171 s.
# The rest of the store suite still hit 20m on a loaded runner (job
# 114504882724): it runs as separate groups (store-pg-groups.inc.sh), each
# its own go test process and -timeout, on its own database, in the same
# job slot; store-pg-groups.tst.sh proves each test runs in exactly one.
# shellcheck source=store-pg-groups.inc.sh
source "$HERE/store-pg-groups.inc.sh"
# internal/hub likewise took 1038 s of the 20m (same job): its own separate
# groups (hub-pg-groups.inc.sh), each on its own database; hub-pg-groups.tst.sh
# proves each test runs in exactly one.
# shellcheck source=hub-pg-groups.inc.sh
source "$HERE/hub-pg-groups.inc.sh"
pg_go_test() { # <db> <dir> <cover tag> [go test selection]: one go test process
  local db="$1" dir="$2" tag="$3" pdsn sel; shift 3
  pdsn="$(app_dsn "$db")" sel=("$@")
  # r5-10: run-all-tests.sh passes SPL_COVER_DIR and checks these profiles against the pg floors.
  if [ -n "${SPL_COVER_DIR:-}" ]; then sel+=(-coverprofile "$SPL_COVER_DIR/pg-$tag.out"); fi
  ( cd "$MOD" && SPOOL_TEST_PG_DSN="$pdsn" SPOOL_TEST_SQL_DIR="$SQL_DIR" SPOOL_TEST_PG_RUNTIME_DSN="$(rt_dsn "$db")" \
      SPOOL_TEST_PG_PUBLIC_EXPORT_DSN="$(login_dsn spool_public_export "$db")" \
      SPOOL_TEST_PG_PUBLIC_NAMES_DSN="$(login_dsn spool_public_names "$db")" \
      CGO_ENABLED=1 go test -race -count=1 -timeout "$GO_TEST_TIMEOUT" "${sel[@]}" "./internal/$dir/" 2>&1 ) |
    tee "$WORK/go-$tag.out"
}
# SPL-9770: every group is its own go test process, and two that start on a
# changed package each compile it: go shares a FINISHED compile through the
# build cache, never one in flight. So each package is compiled once, before
# its first group, with the flags of pg_go_test (another flag is another
# compile); the numbers: specs/071-box-runtime/spec.md section 11.2.
pg_compile() { # <dir>: build its race test package into the build cache, run no test
  local t0="$SECONDS" flags=()
  if [ -n "${SPL_COVER_DIR:-}" ]; then flags+=(-coverprofile "$WORK/compile-$1.cover"); fi
  if ( cd "$MOD" && CGO_ENABLED=1 go test -race -count=1 -run '^$' "${flags[@]}" "./internal/$1/" 2>&1 ); then
    echo "ok   - internal/$1 compiled once for its groups: $((SECONDS - t0)) s"
  else echo "FAIL - internal/$1 does not build, or its empty test run failed"; return 1; fi
}
# SPL-7270: a go test that hits -timeout panics "panic: test timed out after
# ..." and exits 1, not 124, so the pre-push gate read a loaded box's timeout
# as "a NEW failure your commits introduce" (c-606 and a-627, 2026-12-04:
# store group a at 1201 and 1202 s). The red group's FAIL line then says
# TIMED OUT and names the knob; the gate (_pp_go_timeout in
# check-pre-push.func.sh) reads it as timed out, not as a new failure.
group_fail() { # <kind> <g> <t0> <cover tag>: the red group's FAIL line
  if grep -q '^panic: test timed out after' "$WORK/go-$4.out" 2>/dev/null; then
    echo "FAIL - $1 group $2 after $((SECONDS - $3)) s: go test TIMED OUT (-timeout $GO_TEST_TIMEOUT; raise it with SPOOL_TEST_GO_TIMEOUT)"
  else echo "FAIL - $1 group $2 after $((SECONDS - $3)) s"; fi
}
# SPL-5654 (ci50 row 4, T1/S1 of ci-failures-50-2026-11-15.md): each store
# and hub group runs on its OWN freshly migrated database. On the one package
# database a group started on the rows and sequences every earlier group left:
# a sweep test counted another group's due Meta post (F1), humans_seq crossed
# 1000 and flipped a text sort (D1), an operator control read a third estate
# row (F5). The migrate is printed per group, the price of a clean start.
# One at a time (flock): the store and hub chains prepare their databases
# concurrently, and the role files ALTER and GRANT cluster-wide roles; two at
# once failed "tuple concurrently updated" (the first full run, n=1).
db_lock() { # <cmd...>: run it holding the one database-setup lock
  ( flock 9; "$@" ) 9>"$WORK/group-db.lock"
}
group_db_unlocked() { # <db> <dir>
  mkdb "$1"
  "$BIN" migrate --db "$(app_dsn "$1")" --sql-dir "$SQL_DIR" >/dev/null # auth's suite expects a migrated db
  own_sql "$1" "$ROLES_SQL/runtime-grants.sql" -v runtime_role="$RT_ROLE" >/dev/null
  [ "$2" != store ] || public_logins "$1"
}
group_db() { # <db> <dir>: a fresh database, migrated, DML granted to RT_ROLE
  db_lock group_db_unlocked "$1" "$2"
}
# p14-02 (SPL-5819): the store and the hub groups run side by side in ONE
# pool of HUB_PG_GROUP_JOBS slots (hub-pg-pool.inc.sh), each list still in
# its order; a group takes a slot before its database and frees it at its end.
# SPL-10028: the side suites and the hub compile take a slot of it too. Only
# the chains wait for a slot, and they hold none, so a pool of 1 ends.
# Default on a box: from its cores (pg_box_limits). In CI 4:
# the CI hub-pg job (hosted runner) at 4 kept its slowest group at 430 s, under half the 20m GO_TEST_TIMEOUT; 8 was faster on a 16-cpu box but
# put every group near 700-830 s (the timings: the commit that added the pool).
pg_pool_open "$WORK" "$HUB_PG_GROUP_JOBS"
store_group() { # <g>: one store group on its own fresh database, its ok/FAIL line with its seconds
  local g="$1" t0="$SECONDS" m
  group_db "spool_hub_store_$g" store
  m="$((SECONDS - t0))"
  if pg_go_test "spool_hub_store_$g" store "store-$g" -run "$(store_pg_group_run "$g")" -skip "$(store_pg_group_skip "$g")"; then
    echo "ok   - store group $g: $((SECONDS - t0)) s, its fresh database $m s of it (timeout $GO_TEST_TIMEOUT)"
  else group_fail store "$g" "$t0" "store-$g"; return 1; fi
}
store_groups() { # every store group in the shared pool, each on its own database; a red group does not stop the next
  local g
  for g in "${STORE_PG_GROUPS[@]}"; do pg_pool_run store_group "$g"; done
  pg_pool_wait
}
hub_group() { # <g>: one hub group on its own fresh database, its ok/FAIL line with its seconds
  local g="$1" t0="$SECONDS" m
  group_db "spool_hub_hub_$g" hub
  m="$((SECONDS - t0))"
  if pg_go_test "spool_hub_hub_$g" hub "hub-$g" -run "$(hub_pg_group_run "$g")"; then
    echo "ok   - hub group $g: $((SECONDS - t0)) s, its fresh database $m s of it (timeout $GO_TEST_TIMEOUT)"
  else group_fail hub "$g" "$t0" "hub-$g"; return 1; fi
}
hub_groups() { # every hub group in the shared pool, each on its own database; a red group does not stop the next
  local g
  pg_pool_run pg_compile hub # beside the store groups, which are past their compile by now
  pg_pool_wait || return 1
  for g in "${HUB_PG_GROUPS[@]}"; do pg_pool_run hub_group "$g"; done
  pg_pool_wait
}
side_suite() { # <db> <dir> <cover tag> [go test selection]: one suite that has no groups; red, it says its name
  local t0="$SECONDS"
  pg_go_test "$@" || { group_fail side "$3" "$t0" "$3"; return 1; }
}
side_chain() { # <side_suite args>: that suite in a slot of the shared pool
  pg_pool_run side_suite "$@"
  pg_pool_wait
}
pg_compile store || { echo "FAIL - Postgres package suites"; exit 1; } # the store groups and wsdoc start together
pids=()
# channelmove: spec 169 T1, TestCatalogueSchemaMatchesPostgres proves the catalogue
# gate's DDL reader against this migrated schema and EXPLAINs every predicate.
# workspacedel: spec 203 B2, its catalogue gate reads this migrated schema.
for pkg in store wsdoc hub auth repodocs channelmove workspacedel; do # repodocs: the repo-edit worker (spec 075 T10) on its own queue
  db="spool_hub_$pkg" dir="$pkg"
  [ "$pkg" = wsdoc ] && dir=store
  group_db "$db" "$dir" # store and hub: the RLS and cross-tenant runs below; their groups make their own
  [ "$dir" != store ] || db_lock public_logins "$db" # the second run: idempotent
  case "$pkg" in
    store) store_groups & ;;
    wsdoc) side_chain "$db" store wsdoc -run "$STORE_PG_WSDOC" & ;;
    hub) hub_groups & ;;
    *) side_chain "$db" "$pkg" "$pkg" & ;;
  esac
  pids+=("$!")
done
rc=0
for p in "${pids[@]}"; do wait "$p" || rc=1; done
[ "$rc" -eq 0 ] || { echo "FAIL - Postgres package suites"; exit 1; }
echo "ok   - internal/store (${#STORE_PG_GROUPS[@]} groups) + internal/hub (${#HUB_PG_GROUPS[@]} groups), each group on its own database, at most $HUB_PG_GROUP_JOBS at once (spec 113 workspace docs in their own run) + internal/auth (015 CredStore) + internal/repodocs (075 worker) suites green against Postgres"

# 017 T021 + FR-SEC-014 CONTROL: EVERY ^TestRLS test must RUN and PASS (a
# skip is a failure), counted from the source so a new one cannot hide.
rls="$(cd "$MOD" && SPOOL_TEST_PG_DSN="$(app_dsn spool_hub_store)" SPOOL_TEST_SQL_DIR="$SQL_DIR" \
  SPOOL_TEST_PG_RUNTIME_DSN="$(rt_dsn spool_hub_store)" \
  go test -count=1 -run '^TestRLS' -v ./internal/store/ 2>&1)" || { echo "FAIL - RLS control: $rls"; exit 1; }
want_rls="$(cat "$MOD"/internal/store/*_test.go | grep -c '^func TestRLS')"
[ "$(grep -c -- '--- PASS: TestRLS' <<<"$rls")" -eq "$want_rls" ] || { echo "FAIL - RLS control: not all $want_rls TestRLS ran: $rls"; exit 1; }
echo "ok   - RLS: $want_rls TestRLS PASS - every tenant_id table (from the catalogue) ENABLE+FORCE with a fail-closed tenant policy, the gate goes red on 6 scratch shapes, '' leaked under the 0014 form, store refuses an empty tenant, a non-owner runtime role cannot lift RLS (CONTROLS)"

# 017 FR-SEC-015: the ONE cross-tenant suite (TestCrossTenant* in store and
# hub, CLE-3415's TestCrossTenantIdentity* included) must RUN and PASS in
# full against Postgres - counted from the source, so a skip is a failure.
for pkg in store hub; do
  ct="$(cd "$MOD" && SPOOL_TEST_PG_DSN="$(app_dsn "spool_hub_$pkg")" SPOOL_TEST_SQL_DIR="$SQL_DIR" \
    go test -count=1 -run '^TestCrossTenant' -v "./internal/$pkg/" 2>&1)" || { echo "FAIL - cross-tenant suite ($pkg): $ct"; exit 1; }
  want_ct="$(cat "$MOD/internal/$pkg/"*_test.go | grep -c '^func TestCrossTenant')"
  [ "$want_ct" -gt 0 ] && [ "$(grep -c -- '^--- PASS: TestCrossTenant' <<<"$ct")" -eq "$want_ct" ] ||
    { echo "FAIL - cross-tenant suite ($pkg): not all $want_ct TestCrossTenant ran: $ct"; exit 1; }
  echo "ok   - cross-tenant suite ($pkg): $want_ct TestCrossTenant PASS against Postgres"
done

# FR-SEC-014 CONTROL through a real migration: a scratch file adding a
# tenant_id table without RLS turns the catalogue gate red.
mkdir -p "$WORK/sql-scratch"
cp "$SQL_DIR"/*.sql "$WORK/sql-scratch/"
printf '%s\n' 'CREATE TABLE scratch_unprotected (tenant_id text NOT NULL REFERENCES tenants (tenant_id));' >"$WORK/sql-scratch/9999_scratch_unprotected.sql"
mkdb spool_hub_scratch
"$BIN" migrate --db "$(app_dsn spool_hub_scratch)" --sql-dir "$WORK/sql-scratch" >/dev/null
if red="$(cd "$MOD" && SPOOL_TEST_PG_DSN="$(app_dsn spool_hub_scratch)" SPOOL_TEST_SQL_DIR="$WORK/sql-scratch" \
  go test -count=1 -run '^TestRLSPoliciesFailClosed$' ./internal/store/ 2>&1)"; then
  echo "FAIL - the RLS gate stayed green with an unprotected tenant_id table: $red"; exit 1
fi
grep -q 'scratch_unprotected: carries tenant_id but row security is enable=false force=false' <<<"$red" ||
  { echo "FAIL - the RLS gate went red for the wrong reason: $red"; exit 1; }
echo "ok   - RLS gate CONTROL: a scratch migration with an unprotected tenant_id table turns TestRLSPoliciesFailClosed red"

# 010 FR-014: the operator invite seats a first owner where bootstrap is off.
INV_PUB="$("$BIN" root-keygen --out "$WORK/inv-root.key")"
SPOOL_HUB_DB_DSN="$DSN" "$BIN" hub-tenant --tenant t-invite --root-pubkey "$INV_PUB" >/dev/null
inv="$(SPOOL_HUB_DB_DSN="$DSN" "$BIN" hub-invite --tenant t-invite --email Owner@Example.com)"
echo "$inv" | grep '"status":"invited"' >/dev/null || { echo "FAIL - hub-invite: $inv"; exit 1; }
if SPOOL_HUB_DB_DSN="$DSN" "$BIN" hub-invite --tenant t-nosuch --email x@example.com >/dev/null 2>&1; then
  echo "FAIL - hub-invite accepted an unknown tenant"; exit 1
fi
echo "ok   - spool hub-invite: invite for an existing tenant, unknown tenant refused"

# 010 FR-016: the invitation email. Transport none (the default above) sends
# nothing and says so; transport log mails once, a resend in the gap is
# refused (exit 3), the log line carries a digest, never the address.
echo "$inv" | grep '"outcome":"skipped_no_relay"' >/dev/null || { echo "FAIL - hub-invite without a relay: $inv"; exit 1; }
MAILENV=(SPOOL_HUB_DB_DSN="$DSN" SPOOL_HUB_MAIL_TRANSPORT=log SPOOL_HUB_AUTH_APP_URL=https://app.example.com SPOOL_HUB_DEFAULT_LOCALE=bg)
inv="$(env "${MAILENV[@]}" "$BIN" hub-invite --tenant t-invite --email Mem@Example.com --role member 2>"$WORK/inv.log")"
echo "$inv" | grep '"outcome":"logged"' >/dev/null && echo "$inv" | grep '"delivered":false' >/dev/null &&
  echo "$inv" | grep '"sign_in_url":"https://app.example.com/login?tenant=t-invite.*redirect=%2Flobby.*login_hint=mem%40example.com"' >/dev/null ||
  { echo "FAIL - hub-invite log transport: $inv"; exit 1; }
if grep -qi 'mem@example.com' "$WORK/inv.log" || ! grep -q '"message":"invite.mail_sent"' "$WORK/inv.log"; then
  echo "FAIL - invite mail log leaks the address or lacks the line: $(cat "$WORK/inv.log")"; exit 1
fi
rc=0; out="$(env "${MAILENV[@]}" "$BIN" hub-invite-mail --tenant t-invite --email mem@example.com 2>/dev/null)" || rc=$?
[ "$rc" -eq 3 ] && echo "$out" | grep '"outcome":"rate_limited"' >/dev/null || { echo "FAIL - resend in the gap: rc=$rc $out"; exit 1; }
out="$(env "${MAILENV[@]}" "$BIN" hub-invite-mail --tenant t-invite --email mem@example.com --min-gap 0s --locale en 2>/dev/null)" &&
  echo "$out" | grep '"outcome":"logged"' >/dev/null && echo "$out" | grep '"locale":"en"' >/dev/null && echo "$out" | grep '"mail_count":2' >/dev/null ||
  { echo "FAIL - resend after the gap: $out"; exit 1; }
rc=0; out="$(env "${MAILENV[@]}" "$BIN" hub-invite-mail --tenant t-invite --email nobody@example.com 2>/dev/null)" || rc=$?
[ "$rc" -eq 3 ] && echo "$out" | grep '"outcome":"not_found"' >/dev/null || { echo "FAIL - resend unknown invite: rc=$rc $out"; exit 1; }
out="$(env "${MAILENV[@]}" "$BIN" hub-invite --tenant t-invite --email nm@example.com --no-mail 2>/dev/null)" &&
  echo "$out" | grep '"outcome":"skipped_no_mail_flag"' >/dev/null || { echo "FAIL - --no-mail: $out"; exit 1; }
echo "ok   - 010 FR-016: invite mail logged once (log transport answers logged, not sent: 047 W13), resend in the gap refused (exit 3), unknown not found, --no-mail, digest-only log"

# spec 072 A45: `spool serve` refuses a database behind the migrations its
# image bundles, naming the migrate command (the last ledger row deleted, as
# the runtime login); CONTROL: the same database against the dir that ends
# one file earlier starts and listens.
mkdb spool_hub_behind
"$BIN" migrate --db "$(app_dsn spool_hub_behind)" --sql-dir "$SQL_DIR" >/dev/null
own_sql spool_hub_behind "$ROLES_SQL/runtime-grants.sql" -v runtime_role="$RT_ROLE" >/dev/null
last="$(cd "$SQL_DIR" && ls -- *.sql | sort | tail -1)"
printf "DELETE FROM spool_schema_migrations WHERE filename = '%s';\n" "$last" >"$WORK/behind.sql"
own_sql spool_hub_behind "$WORK/behind.sql" >/dev/null
serve_behind() { # <sql dir>: serve for at most 20 s, output on stdout
  SPOOL_HUB_DB_DSN="$(rt_dsn spool_hub_behind)" SPOOL_HUB_MIGRATIONS_DIR="$1" SPOOL_HUB_FILES_DIR="$WORK/blobs-behind" \
  SPOOL_HUB_TENANT_HOST_PATTERN="{tenant}.localhost" SPOOL_HUB_LISTEN_ADDR="127.0.0.1:0" \
  SPOOL_HUB_LOG_FORMAT=json SPOOL_HUB_ENV=lde SPOOL_HUB_VIEW_DOOR=off \
  SPOOL_HUB_LOBBY_TASK_ID=00000000-0000-4000-8000-000000000001 timeout 20 "$BIN" serve 2>&1
}
rc=0; out="$(serve_behind "$SQL_DIR")" || rc=$?
[ "$rc" -ne 0 ] && [ "$rc" -ne 124 ] && grep -q "schema is behind this image" <<<"$out" && grep -q "the image bundles $last" <<<"$out" \
  && grep -q 'run `spool migrate` first' <<<"$out" || { echo "FAIL - serve on a schema behind its image: rc=$rc $out"; exit 1; }
behind_rc="$rc"
mkdir -p "$WORK/sql-prev"
cp "$SQL_DIR"/*.sql "$WORK/sql-prev/"
rm -f "$WORK/sql-prev/$last"
rc=0; out="$(serve_behind "$WORK/sql-prev")" || rc=$?
[ "$rc" -eq 124 ] && grep -q '"message":"hub listening"' <<<"$out" && grep -q '"message":"db.schema_head"' <<<"$out" \
  || { echo "FAIL - CONTROL: serve at the schema head did not start: rc=$rc $out"; exit 1; }
echo "ok   - 072 A45: serve exits $behind_rc on a schema behind its image (ledger row $last deleted), naming spool migrate; CONTROL at the head it listens"

# spec 147 section 8 (R6, SPL-2676): workspace agent caps end to end, on its
# own database (it flags an operator workspace), as the runtime role.
mkdb spool_hub_caps
"$BIN" migrate --db "$(app_dsn spool_hub_caps)" --sql-dir "$SQL_DIR" >/dev/null
own_sql spool_hub_caps "$ROLES_SQL/runtime-grants.sql" -v runtime_role="$RT_ROLE" >/dev/null
bash "$HERE/workspace-agent-caps.tst.sh" "$BIN" "$(rt_dsn spool_hub_caps)"

# 017 T029: the M1 demo runs as the RUNTIME role (DML grants only, as the
# cloud hub after do_spl_db_owner_split); the hub's own startup check must
# log db.rls_not_liftable.
own_sql spool_hub_app "$ROLES_SQL/runtime-grants.sql" -v runtime_role="$RT_ROLE" >/dev/null # idempotent re-run
EXPECT_NOT_LIFTABLE=1 bash "$HERE/hub-e2e.tst.sh" "$BIN" "$(rt_dsn spool_hub_app)"
echo "ALL HUB POSTGRES CHECKS PASSED"
