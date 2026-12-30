#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_events_clear / do_spl_events_clear_undo (SPL-10207)
#   1. the guards: a type, issue key or time that is not exact is refused
#      before any cloud call
#   2. on a throwaway Postgres with the real migrations, as a NON-owner login
#      (row-level security binds): the dry run changes nothing and prints no
#      text of an entry; an issue that is not done is refused; only the named
#      type goes, only up to the fix; a group seen after the fix stays whole
#   3. the backup is 0600; the undo puts back every column
#   4. RED CONTROLS: each part taken out of a copy turns its check red
#------------------------------------------------------------------------------
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ_ROOT="$(cd "$HERE/../../.." && pwd)"; APP_ROOT="$(cd "$PROJ_ROOT/.." && pwd)"
export SPOOL_TEST=1
T="$(mktemp -d)"; fails=0
cleanup() { [[ -n "${PG_CTR:-}" ]] && docker rm -fv "$PG_CTR" >/dev/null 2>&1; rm -rf "$T"; }
trap cleanup EXIT
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }
check() { local l="$1"; shift; if "$@"; then pass "$l"; else fail "$l: rc=$rc $(cat "$T/out")"; fi; }

FIX=2026-12-01T12:00:00Z FP=0123456789abcdef P="$PROJ_ROOT"
# act <action> [VAR=value]... - the action end to end, only the cloud stubbed
act() {
  local fn="$1"; shift
  env -u EVENT_CODE -u DRY_RUN PROJ_PATH="$P" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state" ENV=dev STUB_STATUS=done \
    RT_DSN="${RT_DSN:-}" ISSUE_REF=SPL-7 FIXED_AT="$FIX" "$@" bash -c '
    set -uo pipefail
    source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-events-clear.func.sh"; source "$PROJ_PATH/src/bash/run/spl-events-clear-undo.func.sh"
    do_log() { echo "$*"; }
    do_require_bin() { :; }
    do_spl_cloud_cnf() { SPL_CNF=x; echo REACHED-CLOUD; }
    do_gcp_pin_account() { GCP_ACCOUNT=sa@example.com; }
    do_gcp_require_live_account() { :; }
    do_spl_issue_status() { printf "issue-status\t%s\t%s\n" "$ISSUE_REF" "$STUB_STATUS"; }
    spl_via_proxy() { SPL_PROXY_DSN="$RT_DSN" "$@"; }
    '"$fn" >"$T/out" 2>&1 </dev/null
  rc=$?
}
SYS=(EVENT_TABLE=system_events EVENT_LEVEL=error EVENT_KIND=error.log EVENT_CODE="$FP")
HUM=(EVENT_TABLE=human_events EVENT_LEVEL=error EVENT_KIND=error EVENT_CODE=fetch_failed)
WS=(EVENT_TABLE=workspace_events EVENT_LEVEL=warn EVENT_KIND=box.lost)
guard() { # <label> <needle> <env assignments...>
  local l="$1" needle="$2"; shift 2
  act do_spl_events_clear "$@"
  if (( rc != 0 )) && grep -qF -- "$needle" "$T/out" && ! grep -q REACHED-CLOUD "$T/out"; then pass "1. $l is refused"
  else fail "1. $l: rc=$rc $(cat "$T/out")"; fi
}
guard "no table"              "EVENT_TABLE must be"  "${SYS[@]}" EVENT_TABLE=
guard "another table"         "EVENT_TABLE must be"  "${SYS[@]}" EVENT_TABLE=messages
guard "no level"              "EVENT_LEVEL must be"  "${SYS[@]}" EVENT_LEVEL=
guard "a kind pattern"        "EVENT_KIND must be"   "${SYS[@]}" EVENT_KIND=error.%
guard "a kind prefix"         "EVENT_KIND must be"   "${SYS[@]}" EVENT_KIND=error.
guard "a group with no fingerprint" "16 hex fingerprint" "${SYS[@]}" EVENT_CODE=
guard "people's errors with no code" "must name the code" "${HUM[@]}" EVENT_CODE=
guard "a code where there is none" "leave EVENT_CODE out" "${WS[@]}" EVENT_CODE=x
guard "a bad issue key"       "ISSUE_REF must look"  "${SYS[@]}" ISSUE_REF=7
guard "a time with no zone"   "FIXED_AT must be"     "${SYS[@]}" "FIXED_AT=2026-12-01 12:00"
guard "a time to come"        "is in the future"     "${SYS[@]}" FIXED_AT=2999-01-01T00:00:00Z
guard "DRY_RUN=yes"           "DRY_RUN must be"      "${SYS[@]}" DRY_RUN=yes

# --- a real Postgres ----------------------------------------------------------
PG_IMAGE="${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}"
if ! command -v docker >/dev/null || ! docker image inspect "$PG_IMAGE" >/dev/null 2>&1; then
  echo "SKIP: no cached $PG_IMAGE image; the SQL part is not run"; echo "events-clear: $fails failure(s)"; exit $((fails > 0))
fi
export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
# shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
spl_export_go_path || { echo "FAIL: no go toolchain"; exit 1; }
(cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$T/spool" ./cmd/spool) || { echo "FAIL: spool build"; exit 1; }
PG_CTR="spl-events-clear-pg-$$"
docker run -d --rm --pull never --name "$PG_CTR" -e POSTGRES_USER=spool -e POSTGRES_PASSWORD=spool \
  -e POSTGRES_DB=spool_hub -p 127.0.0.1::5432 "$PG_IMAGE" >/dev/null
# shellcheck source=pg-throwaway.inc.sh
source "$HERE/pg-throwaway.inc.sh"
PGPORT="$(pg_throwaway_port "$PG_CTR")" || exit 1
for _ in $(seq 1 60); do docker exec "$PG_CTR" pg_isready -U spool -d spool_hub -h 127.0.0.1 >/dev/null 2>&1 && break; sleep 0.5; done
OWNER_DSN="postgres://spool:spool@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
RT_DSN="postgres://spool_rt:rt@127.0.0.1:$PGPORT/spool_hub"
"$T/spool" migrate --db "$OWNER_DSN" --sql-dir "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub" >/dev/null || { echo "FAIL: migrate"; exit 1; }
q() { psql -X -q -v ON_ERROR_STOP=1 -At "$OWNER_DSN" "$@"; }
q -c "CREATE ROLE spool_rt LOGIN NOCREATEDB NOCREATEROLE PASSWORD 'rt'"
q -v runtime_role=spool_rt -f "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql" >/dev/null || { echo "FAIL: grants"; exit 1; }

# Entries before (11:00) and after (13:00) the fix (12:00). FP: a group ended
# before it; ffff: one that spans it; 1111: another type.
seed() {
  q <<'PSQL' || { echo "FAIL: seed"; exit 1; }
TRUNCATE human_events, workspace_events, system_events;
INSERT INTO humans (human_id) VALUES ('HUM-901'), ('HUM-902') ON CONFLICT DO NOTHING;
INSERT INTO tenants (tenant_id, root_pubkey) SELECT t, decode(repeat('ab', 32), 'hex') FROM unnest(ARRAY['t2', 't3']) t ON CONFLICT DO NOTHING;
INSERT INTO system_events (at, kind, level, actor, message, origin_kind, origin_ref, fingerprint, first_at, n, issue_key, issue_n, human_id) VALUES
 ('2026-12-01 11:00:00.123456+00', 'error.log', 'error', 'hub', E'SECRET-TEXT a\\b "q"\n\tz', 'component', 'x', '0123456789abcdef', '2026-11-01 00:00+00', 9, 'SPL-7', 4, 'HUM-901'),
 ('2026-12-01 13:00+00', 'error.log', 'error', 'hub', 'SECRET-TEXT', '', '', 'ffffffffffffffff', '2026-11-01 00:00+00', 5, '', 0, ''),
 ('2026-12-01 11:00+00', 'error.log', 'error', 'hub', 'SECRET-TEXT', '', '', '1111111111111111', '2026-11-01 00:00+00', 2, '', 0, ''),
 ('2026-12-01 11:00+00', 'box.lost', 'warn', 'hub', 'SECRET-TEXT', '', '', '', NULL, 1, '', 0, '');
INSERT INTO workspace_events (tenant_id, at, kind, level, message) VALUES
 ('t2', '2026-12-01 11:00+00', 'box.lost', 'warn', 'SECRET-TEXT'), ('t2', '2026-12-01 12:00+00', 'box.lost', 'warn', ''),
 ('t3', '2026-12-01 11:00+00', 'box.lost', 'warn', ''), ('t3', '2026-12-01 13:00+00', 'box.lost', 'warn', ''),
 ('t3', '2026-12-01 11:00+00', 'box.lost', 'info', ''), ('t3', '2026-12-01 11:00+00', 'box.lost_twice', 'warn', '');
INSERT INTO human_events (human_id, received_at, occurred_at, code, message, path) VALUES
 ('HUM-901', '2026-12-01 11:00+00', '2026-12-01 10:59+00', 'fetch_failed', 'SECRET-TEXT', '/a'), ('HUM-902', '2026-12-01 11:30+00', NULL, 'fetch_failed', '', '/b'),
 ('HUM-902', '2026-12-01 13:00+00', '2026-12-01 11:00+00', 'fetch_failed', '', '/c'), ('HUM-901', '2026-12-01 11:00+00', NULL, 'other', '', ''), ('HUM-901', '2026-12-01 11:00+00', NULL, '', '', '');
PSQL
  rm -rf "$T/state"; ALL="$(rows)"
}
rows() { # every column of every entry but the trace rows, one line each
  q -c "SELECT t || ' ' || j FROM (SELECT 'h' t, to_jsonb(e) j FROM human_events e UNION ALL SELECT 'w', to_jsonb(e) FROM workspace_events e
    UNION ALL SELECT 's', to_jsonb(e) FROM system_events e) x WHERE j->>'kind' <> 'log.deleted' ORDER BY 1"
}
gone() { diff <(echo "$ALL") <(rows) | grep -c '^<'; }
same() { [[ "$(rows)" == "$ALL" ]]; }
clear_ok() { # <rows gone> <needle>: committed, exactly these many rows less
  (( rc == 0 )) && [[ "$(gone)" == "$1" ]] && grep -qF -- "$2" "$T/out" && ! grep -q SECRET-TEXT "$T/out"
}
dry_ok() { clear_ok 0 "first 2026-11-01T00:00:00Z, last 2026-12-01T11:00:00Z" && same && grep -q "error.log code=$FP: 1 up to the fix ($FIX, SPL-7)" "$T/out" && [[ ! -e "$T/state/events-clear" ]]; }
refused_ok() { (( rc != 0 )) && same && grep -q "SPL-7 is 'wip', not done" "$T/out" && ! grep -q REACHED-CLOUD "$T/out"; }
type_ok() { clear_ok 1 "OK removed 1" && ! grep -q "$FP" <<<"$(rows)" && [[ "$(q -c "SELECT level, actor, message, origin_ref FROM system_events WHERE kind = 'log.deleted'")" == "info|do_spl_events_clear|1 row deleted|SPL-7" ]]; }
time_ok() { clear_ok 3 "WARN 1 later than the fix: SPL-7 did not stop it" && grep -q "also in system_events: 1, not touched" "$T/out" && grep -q "^w.*T13:00:00" <<<"$(rows)"; }
undo_ok() { (( rc == 0 )) && same && grep -q "OK put back 1 " "$T/out"; }
backup() { ls "$T"/state/events-clear/*.undo.tsv; }

seed; act do_spl_events_clear "${SYS[@]}"; check "2. the dry run is the default: count, first, last and key, nothing changed, no text" dry_ok
act do_spl_events_clear "${SYS[@]}" DRY_RUN=0 STUB_STATUS=wip; check "2. an issue that is not done is refused before any cloud call" refused_ok
act do_spl_events_clear "${SYS[@]}" DRY_RUN=0 STUB_STATUS=; check "2. an issue that was not read is refused" same
act do_spl_events_clear "${SYS[@]}" DRY_RUN=0 EVENT_CODE=eeeeeeeeeeeeeeee; none_ok() { clear_ok 0 "OK nothing to remove" && [[ -z "$(ls "$T/state/events-clear")" ]]; }
check "2. no entry of the type: nothing removed, no backup left, rc 0" none_ok
act do_spl_events_clear "${SYS[@]}" DRY_RUN=0 EVENT_CODE=ffffffffffffffff; check "2. a group seen before and after the fix stays with its whole count" clear_ok 0 "1 of them a group that began before the fix"
act do_spl_events_clear "${SYS[@]}" DRY_RUN=0; check "2. only the named group goes, one trace row is left" type_ok
[[ "$(stat -c '%a %a' "$(backup)")" == "600 600" ]] && pass "3. the backup is mode 0600" || fail "3. backup: $(ls -l "$T/state/events-clear")"
J="$(backup)"; LEFT="$(rows)"
act do_spl_events_clear_undo JOURNAL="$J" ENV=prd DRY_RUN=0; left_ok() { (( rc != 0 )) && [[ "$(rows)" == "$LEFT" ]]; }; check "3. a backup of another env is refused" left_ok
act do_spl_events_clear_undo JOURNAL="$J"; undry_ok() { (( rc == 0 )) && [[ "$(rows)" == "$LEFT" ]] && grep -q "would put back 1" "$T/out"; }; check "3. the undo's dry run changes nothing" undry_ok
act do_spl_events_clear_undo JOURNAL="$J" DRY_RUN=0; check "3. the undo puts back every column" undo_ok
act do_spl_events_clear_undo JOURNAL="$J" DRY_RUN=0; twice_ok() { (( rc != 0 )) && same && ! grep -q SECRET-TEXT "$T/out"; }; check "3. a second undo is refused" twice_ok
seed; act do_spl_events_clear "${WS[@]}" DRY_RUN=0; check "2. workspaces: 3 up to the fix go, the later one, another level and kind stay" time_ok
act do_spl_events_clear_undo JOURNAL="$(backup)" DRY_RUN=0; check "3. the undo puts the workspaces' entries back" same
seed; act do_spl_events_clear "${HUM[@]}" DRY_RUN=0; check "2. people: 2 of the code go, one received after the fix stays" clear_ok 2 "WARN 1 later than the fix"
act do_spl_events_clear_undo JOURNAL="$(backup)" DRY_RUN=0; check "3. the undo puts the people's entries back" same

# --- red controls: a copy of the action with one part taken out ---------------
red() { # <label> <check> <file under src> <sed expression> <action env...>
  local l="$1" chk="$2" f="$3" ex="$4"; shift 4
  rm -rf "$T/m"; mkdir -p "$T/m"; cp -r "$PROJ_ROOT/lib" "$T/m/"; mkdir -p "$T/m/src/bash/run" "$T/m/src/sql"
  cp "$PROJ_ROOT"/src/bash/run/spl-events-clear*.func.sh "$T/m/src/bash/run/"; cp -r "$PROJ_ROOT/src/sql/events-clear" "$T/m/src/sql/"
  sed -i "$ex" "$T/m/src/$f"
  if cmp -s "$T/m/src/$f" "$PROJ_ROOT/src/$f"; then fail "4. RED CONTROL $l: nothing was planted"; return; fi
  seed; P="$T/m"; act do_spl_events_clear "$@"
  [[ "$chk" != undo_ok ]] || act do_spl_events_clear_undo JOURNAL="$(backup)" DRY_RUN=0
  P="$PROJ_ROOT"
  if "$chk"; then fail "4. RED CONTROL $l: not seen"; else pass "4. RED CONTROL $l: its check is red (rc $rc, $(gone) gone)"; fi
}
SQL=sql/events-clear RUN=bash/run/spl-events-clear.func.sh
red "no fingerprint in the match" type_ok "$SQL/clear.sql" "/'fingerprint'/s/= :'code'/IS NOT NULL/" "${SYS[@]}" DRY_RUN=0
red "no level in the match" time_ok "$SQL/clear.sql" "s/AND COALESCE(j->>'level', 'error') = :'level'//" "${WS[@]}" DRY_RUN=0
red "no time limit" time_ok "$SQL/clear.sql" "s/seen <= :'fixed_at'::timestamptz AS due/true AS due/" "${WS[@]}" DRY_RUN=0
red "a dry run that deletes" dry_ok "$SQL/clear.sql" "s/NOT :'dry'::boolean AND count/count/; s/^ROLLBACK;/COMMIT;/" "${SYS[@]}"
red "no issue check" refused_ok "$RUN" 's/if (( ! dry )); then/if false; then/' "${SYS[@]}" DRY_RUN=0 STUB_STATUS=wip
red "an undo that drops a column" undo_ok "$SQL/undo.sql" "s/AND attgenerated = ''/AND attname <> 'issue_n'/" "${SYS[@]}" DRY_RUN=0

echo "events-clear: $fails failure(s)"
((fails == 0))
