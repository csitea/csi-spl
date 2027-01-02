#!/usr/bin/env bash
# Shared by workspace-name-redact.tst.sh and workspace-brief-redact.tst.sh:
# the invented name, the assertions, a throwaway Postgres with the real rdb
# migrations and the runtime login, and one message as the hub stores it.
# Source it with HERE set; it owns T and the EXIT trap.
PROJ_ROOT="$(cd "$HERE/../../.." && pwd)"; APP_ROOT="$(cd "$PROJ_ROOT/.." && pwd)"
# shellcheck disable=SC2034  # RUNS numbers the runs of the two tests
T="$(mktemp -d)" fails=0 RUNS=0
cleanup() { [[ -n "${PG_CTR:-}" ]] && docker rm -fv "$PG_CTR" >/dev/null 2>&1; rm -rf "$T"; }
trap cleanup EXIT
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }
has() { grep -qF -- "$1" "$T/out"; }
check() { local label="$1"; shift; if "$@"; then pass "$label"; else fail "$label: $(cat "$T/out")"; fi; }
# shellcheck disable=SC2034  # read by the two tests
NAME=Norcorp-x TO="the customer repository"
printf '%s\n' "$NAME" >"$T/name"
id() { printf '%s-0000-4000-8000-%012d' "$1" "$2"; }
done_line() { # the last lines of a test
  echo "---"; (( fails == 0 )) && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
  echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
}

# guards <action>: reads "<label>|<needle>|<VAR=value>..." lines; each must be
# refused before any cloud call, with the name not printed. An empty needle is
# the control: it must reach the cloud step. The functions are loaded once.
guards() {
  local action="$1" out
  out="$(env -i PATH="$PATH" HOME="$T/home" PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state" ENV=dev \
    TENANT_ID=t2 NAME_FILE="$T/name" REPLACE_WITH="$TO" ACTION="$action" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
    do_gcp_pin_account() { echo "REACHED-CLOUD"; return 1; }
    while IFS="|" read -r label needle sets; do
      got="$(IFS="|"; for v in $sets; do export "${v?}"; done; "$ACTION" 2>&1 </dev/null)" && rc=0 || rc=$?
      if [[ -z "$needle" ]]; then [[ "$got" == *REACHED-CLOUD* ]]
      else [[ $rc -ne 0 && "$got" == *"$needle"* && "$got" != *REACHED-CLOUD* && "${got,,}" != *norcorp-x* ]]; fi &&
        echo "PASS: guard: $label" || echo "FAIL: guard: $label: rc=$rc $got"
    done')"
  printf '%s\n' "$out"
  fails=$((fails + $(grep -c '^FAIL' <<<"$out")))
  grep -q '^PASS' <<<"$out" || fail "no guard ran"
}

# pg_up: RT_DSN and q; ends the test when there is no cached image.
pg_up() {
  PG_IMAGE="${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}"
  if ! command -v docker >/dev/null || ! docker image inspect "$PG_IMAGE" >/dev/null 2>&1; then
    echo "SKIP: no cached $PG_IMAGE image; the SQL part is not run"
    [[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") hermetic assertions (SQL part skipped)"; exit 0; }
    echo "FAIL: $fails assertion(s)"; exit 1
  fi
  export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
  # shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
  source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
  spl_export_go_path || { echo "FAIL: no go toolchain"; exit 1; }
  BIN="$T/spool"
  (cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$BIN" ./cmd/spool) || { fail "spool build"; exit 1; }
  PG_CTR="spl-name-redact-pg-$$"
  docker run -d --rm --pull never --name "$PG_CTR" -e POSTGRES_USER=spool -e POSTGRES_PASSWORD=spool \
    -e POSTGRES_DB=spool_hub -e POSTGRES_INITDB_ARGS=--no-sync -p 127.0.0.1::5432 "$PG_IMAGE" -c fsync=off >/dev/null
  # shellcheck source=pg-throwaway.inc.sh
  source "$HERE/pg-throwaway.inc.sh"
  PGPORT="$(pg_throwaway_port "$PG_CTR")" || exit 1
  for _ in $(seq 1 60); do docker exec "$PG_CTR" pg_isready -U spool -d spool_hub -h 127.0.0.1 >/dev/null 2>&1 && break; sleep 0.5; done
  OWNER_DSN="postgres://spool:spool@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
  # shellcheck disable=SC2034  # the login both tests run the action with
  RT_DSN="postgres://spool_rt:rt@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
  "$BIN" migrate --db "$OWNER_DSN" --sql-dir "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub" >/dev/null || { fail "migrate"; exit 1; }
  # shellcheck disable=SC2317
  q() { PGPASSWORD=spool psql -X -q -v ON_ERROR_STOP=1 -At "$OWNER_DSN" "$@"; }
  q -c "CREATE ROLE spool_rt LOGIN NOCREATEDB NOCREATEROLE PASSWORD 'rt'" >/dev/null
  q -v runtime_role=spool_rt -f "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql" >/dev/null || { fail "grants"; exit 1; }
}

seed() { # <tenant> <msg_id> <task_id> <is_parent> <minute> <body>: the envelope holds the body, as the hub stores it
  local msg; msg="$(jq -cn --arg b "$6" '{body:$b,files:[],to:"c-001"}')"
  q -v body="$6" -v msg="$msg" -v env="$(jq -cn --argjson m "$msg" '{from_box:"box-a",msg:$m,sig:"c2ln",to_box:"box-a"}')" <<PSQL >/dev/null
INSERT INTO tenants (tenant_id, root_pubkey) VALUES ('$1', decode(repeat('ab', 32), 'hex')) ON CONFLICT DO NOTHING;
INSERT INTO messages (tenant_id, msg_id, task_id, ts, received_at, from_box, from_id, to_box, to_id, kind, body, msg, env_sig, env, expires_at, is_parent)
VALUES ('$1', '$2', '$3', now(), '2026-09-26 10:00:00+00'::timestamptz + interval '$5 minutes', 'box-a', 'c-002', 'box-a',
        'c-001', 'note', :'body', :'msg'::jsonb, 'c2ln', convert_to(:'env', 'UTF8'), now() + interval '30 days', $4);
PSQL
}
