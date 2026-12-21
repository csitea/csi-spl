#!/usr/bin/env bash
# do_spl_topic_loop_set: the argument guards (hermetic), then the pause
# against a REAL throwaway Postgres carrying the real rdb migrations, as the
# NON-owner runtime login so rdb 0301 row-level security binds.
#
# The controls are the point:
#   - DRY_RUN=1 runs the same write and rolls it back: the loop stays on
#   - a loop of ANOTHER topic, an absent loop and another workspace's loop
#     are refused (exit 3) and nothing is written
#   - DRY_RUN=0 pauses exactly the one loop; its sibling stays on
#   - LOOP_STATE=on and DRY_RUN=0 without AGENT_ID / ORDERED_BY /
#     OWNER_MSG_ID are refused before any cloud call
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ_ROOT="$(cd "$HERE/../../.." && pwd)"; APP_ROOT="$(cd "$PROJ_ROOT/.." && pwd)"
T="$(mktemp -d)"; fails=0
cleanup() { [[ -n "${PG_CTR:-}" ]] && docker rm -fv "$PG_CTR" >/dev/null 2>&1; rm -rf "$T"; }
trap cleanup EXIT
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }

FUNC="$PROJ_ROOT/src/bash/run/spl-topic-loop-set.func.sh"
[[ -f "$FUNC" ]] || { echo "FAIL: no $FUNC"; exit 1; }
grep -q "set_config('app.tenant_id'" "$FUNC" && pass "the write runs in the workspace's RLS scope" || fail "no tenant scope"

TOPIC=0f8fad5b-d9cb-469f-a165-70867728950e
OTHER=1f8fad5b-d9cb-469f-a165-70867728950e
L1=40a4c4c2-0e93-4708-ad8f-6f4ed0a8351a
L2=c648b317-1168-4e42-9b36-f31ae5618883
L3=3057102f-36c3-4c56-a23a-b1e378c8cef1
MSG=8a51085e-0000-4000-8000-000000000001

# --- the argument guards, sourced like the other orc tests (no ./run) ---------
act() {
  env -u CLOUDSDK_CONFIG -u ACCOUNT -u GCP_ACCOUNT -u TENANT_ID -u TOPIC -u LOOP_ID -u LOOP_STATE -u ORDERED_BY -u AGENT_ID -u OWNER_MSG_ID -u DRY_RUN \
    HOME="$T/home" PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state" ENV=dev "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
    do_require_bin() { :; }
    do_spl_cloud_cnf() { echo "REACHED-CLOUD"; return 1; }
    do_spl_topic_loop_set' >"$T/out" 2>&1 </dev/null
}
guard() { # <label> <needle> <env assignments...>
  local label="$1" needle="$2"; shift 2
  act "$@"; local rc=$?
  [[ $rc -ne 0 ]] && grep -q "$needle" "$T/out" && ! grep -q REACHED-CLOUD "$T/out" \
    && pass "$label (refused before any cloud call)" || fail "$label: rc=$rc $(cat "$T/out")"
}
OK=(TENANT_ID=t1 "TOPIC=$TOPIC" "LOOP_ID=$L1")
WHO=(AGENT_ID=c-123 ORDERED_BY=HUM-10 "OWNER_MSG_ID=$MSG")
guard "a bad TENANT_ID"            "TENANT_ID must be a tenant slug" "TOPIC=$TOPIC" "LOOP_ID=$L1" TENANT_ID=T_1
guard "a missing TOPIC"            "TOPIC must be"                   TENANT_ID=t1 "LOOP_ID=$L1"
guard "an upper-case TOPIC"        "TOPIC must be"                   TENANT_ID=t1 "LOOP_ID=$L1" "TOPIC=${TOPIC^^}"
guard "a short LOOP_ID"            "LOOP_ID must be"                 TENANT_ID=t1 "TOPIC=$TOPIC" LOOP_ID=40a4c4c2
guard "LOOP_STATE=on"              "resume it in the web UI"         "${OK[@]}" LOOP_STATE=on
guard "an unknown LOOP_STATE"      "LOOP_STATE must be off"          "${OK[@]}" LOOP_STATE=paused
guard "a bad DRY_RUN"              "DRY_RUN must be 0 or 1"          "${OK[@]}" DRY_RUN=yes
guard "DRY_RUN=0 without AGENT_ID" "needs AGENT_ID=<the acting agent" "${OK[@]}" DRY_RUN=0 ORDERED_BY=HUM-10 "OWNER_MSG_ID=$MSG"
guard "DRY_RUN=0 without ORDERED_BY" "needs ORDERED_BY=<HUM-n>"      "${OK[@]}" DRY_RUN=0 AGENT_ID=c-123 "OWNER_MSG_ID=$MSG"
guard "a short OWNER_MSG_ID"       "needs OWNER_MSG_ID=<the owner"   "${OK[@]}" DRY_RUN=0 "${WHO[@]}" OWNER_MSG_ID=8a51085e
act "${OK[@]}"
grep -q REACHED-CLOUD "$T/out" && pass "CONTROL: a DRY_RUN passes the guards (no AGENT_ID / ORDERED_BY / OWNER_MSG_ID needed)" || fail "dry refused: $(cat "$T/out")"
act "${OK[@]}" DRY_RUN=0 "${WHO[@]}" LOOP_STATE=off
grep -q REACHED-CLOUD "$T/out" && pass "CONTROL: DRY_RUN=0 with AGENT_ID, ORDERED_BY and OWNER_MSG_ID passes the guards" || fail "real refused: $(cat "$T/out")"

# --- the write against a real Postgres ---------------------------------------
PG_IMAGE="${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}"
if ! command -v docker >/dev/null || ! docker image inspect "$PG_IMAGE" >/dev/null 2>&1; then
  echo "SKIP: no cached $PG_IMAGE image; the SQL part is not run"
  [[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") guard assertions (SQL part skipped)"; exit 0; }
  echo "FAIL: $fails assertion(s)"; exit 1
fi
export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
# shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
spl_export_go_path || { echo "FAIL: no go toolchain"; exit 1; }
BIN="$T/spool"
(cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$BIN" ./cmd/spool) || { fail "spool build"; exit 1; }
PG_CTR="spl-topic-loop-set-pg-$$"
docker run -d --rm --pull never --name "$PG_CTR" -e POSTGRES_USER=spool -e POSTGRES_PASSWORD=spool \
  -e POSTGRES_DB=spool_hub -p 127.0.0.1::5432 "$PG_IMAGE" >/dev/null
# shellcheck source=pg-throwaway.inc.sh
source "$HERE/pg-throwaway.inc.sh"
PGPORT="$(pg_throwaway_port "$PG_CTR")" || exit 1
for _ in $(seq 1 60); do docker exec "$PG_CTR" pg_isready -U spool -d spool_hub -h 127.0.0.1 >/dev/null 2>&1 && break; sleep 0.5; done
OWNER_DSN="postgres://spool:spool@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
RT_DSN="postgres://spool_rt:rt@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
"$BIN" migrate --db "$OWNER_DSN" --sql-dir "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub" >/dev/null || { fail "migrate"; exit 1; }

psql_owner() { PGPASSWORD=spool psql -X -q -v ON_ERROR_STOP=1 -At "$OWNER_DSN" "$@"; }
psql_owner -c "CREATE ROLE spool_rt LOGIN NOCREATEDB NOCREATEROLE PASSWORD 'rt'" >/dev/null
psql_owner -v runtime_role=spool_rt -f "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql" >/dev/null || { fail "grants"; exit 1; }
for t in wa wb; do
  psql_owner -c "INSERT INTO tenants (tenant_id, root_pubkey) VALUES ('$t', decode(repeat('ab',32),'hex')) ON CONFLICT DO NOTHING" >/dev/null
done
# wa: L1 and L2 in TOPIC (L2 the sibling that must stay on), L3 in OTHER; wb: its own L1 in TOPIC
loop_row() { # <tenant> <loop> <task>
  psql_owner -c "INSERT INTO topic_loops (tenant_id, loop_id, task_id, prompt, triggers, set_by, set_at, next_due_at)
    VALUES ('$1', '$2', '$3', 'status please', ARRAY['every_hour'], 'HUM-10', now(), now() + interval '1 hour')" >/dev/null
}
loop_row wa "$L1" "$TOPIC"; loop_row wa "$L2" "$TOPIC"; loop_row wa "$L3" "$OTHER"; loop_row wb "$L1" "$TOPIC"
st() { psql_owner -c "SELECT state || ':' || (next_due_at IS NOT NULL) FROM topic_loops WHERE tenant_id = '$1' AND loop_id = '$2'"; }
all() { psql_owner -c "SELECT string_agg(tenant_id || '/' || left(loop_id::text, 4) || '=' || state, ',' ORDER BY tenant_id, loop_id) FROM topic_loops"; }

set_run() { # <dry> <tenant> <topic> <loop>
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" ENV=dev GCP_ACCOUNT=test@example.com SPL_PROXY_DSN="$RT_DSN" \
    SPL_TL_DRY="$1" SPL_TL_TENANT="$2" SPL_TL_TOPIC="$3" SPL_TL_LOOP="$4" SPL_TL_AGENT=c-123 SPL_TL_BY=HUM-10 SPL_TL_MSG="$MSG" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-topic-loop-set.func.sh"
    _spl_topic_loop_set_run' >"$T/out" 2>&1
}
before="$(all)"
set_run 1 wa "$TOPIC" "$L1"; rc=$?
[[ $rc -eq 0 ]] && grep -q "found=1 other_topic=0 written=1 state=paused committed=f" "$T/out" \
  && grep -q "^before: loop=$L1 topic=$TOPIC state=on triggers={every_hour} set_by=HUM-10" "$T/out" \
  && grep -q "^after: loop=$L1 state=paused next_due_at=- daily_due_at=- idle_due_at=-" "$T/out" \
  && [[ "$(all)" == "$before" && "$(st wa "$L1")" == "on:true" ]] \
  && pass "DRY_RUN prints the row before and after and rolls back: the loop stays on, its due time kept" \
  || fail "dry: rc=$rc $(cat "$T/out") all=$(all)"

set_run 0 wa "$OTHER" "$L1"; rc=$?
[[ $rc -eq 3 ]] && grep -q "is not in topic $OTHER (it belongs to another topic" "$T/out" && [[ "$(all)" == "$before" ]] \
  && pass "a loop of another topic is refused (exit 3), nothing written" || fail "other topic: rc=$rc $(cat "$T/out") all=$(all)"
set_run 0 wa "$TOPIC" 00000000-0000-4000-8000-000000000000; rc=$?
[[ $rc -eq 3 ]] && grep -q "FATAL no loop 00000000" "$T/out" && [[ "$(all)" == "$before" ]] \
  && pass "an absent loop is refused (exit 3), nothing written" || fail "absent: rc=$rc $(cat "$T/out")"
set_run 0 wa "$TOPIC" "$L3"; rc=$?
[[ $rc -eq 3 ]] && [[ "$(all)" == "$before" ]] && pass "wa's L3 asked in TOPIC (it lives in OTHER) is refused" || fail "L3: rc=$rc $(cat "$T/out")"

set_run 0 wa "$TOPIC" "$L1"; rc=$?
[[ $rc -eq 0 ]] && grep -q "found=1 other_topic=0 written=1 state=paused committed=t" "$T/out" \
  && grep -q "OK loop $L1 of topic $TOPIC -> off in wa on dev (test@example.com, agent=c-123, ordered_by=HUM-10, owner_msg=$MSG)" "$T/out" \
  && [[ "$(st wa "$L1")" == "paused:false" ]] \
  && pass "DRY_RUN=0 pauses the loop and clears its due time, read back paused" || fail "real: rc=$rc $(cat "$T/out") all=$(all)"
[[ "$(st wa "$L2")" == "on:true" && "$(st wa "$L3")" == "on:true" && "$(st wb "$L1")" == "on:true" ]] \
  && pass "CONTROL: the sibling loop, the other topic's loop and wb's loop of the same id stay on" || fail "collateral: $(all)"

set_run 0 wa "$TOPIC" "$L1"; rc=$?
[[ $rc -eq 0 ]] && grep -q "written=0 state=paused committed=t" "$T/out" \
  && pass "a re-run writes nothing and still reads back paused" || fail "rerun: rc=$rc $(cat "$T/out")"

# CONTROL: without the workspace scope the runtime login sees no loop (rdb 0301 RLS)
n="$(PGPASSWORD=rt psql -X -q -At "$RT_DSN" -c "SELECT count(*) FROM topic_loops" 2>&1)"
[[ "$n" == 0 ]] && pass "CONTROL: outside the workspace scope the runtime login reads no loop" || fail "RLS let a read through: $n"

echo "---"; (( fails == 0 )) && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
