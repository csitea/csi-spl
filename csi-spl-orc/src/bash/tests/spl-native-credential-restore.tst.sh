#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_native_credential_restore (SPL-9421) is offline on DRY_RUN and
#          on bad input, needs OWNER_GO for a real prd run in every mode, and a
#          real run calls the CLI once with the DSN in its environment only.
#          The restore itself is proven on Postgres by the Go tests
#          (internal/store and cmd/spool, native_credential_restore_test.go).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
check() { # <name> <rc of the condition>
  if (( $2 == 0 )); then echo "PASS: $1"; else echo "FAIL: $1: $(cat "$T/out") calls: $(cat "$T/calls.log")"; fails=$((fails + 1)); fi
}

cat >"$T/spool" <<'STUB'
#!/usr/bin/env bash
printf 'spool' >>"$STUB_LOG"; printf ' [%s]' "$@" >>"$STUB_LOG"; echo >>"$STUB_LOG"
echo "dsn=$SPOOL_HUB_DB_DSN" >>"$STUB_LOG"
echo '{"status":"stub"}'; exit "${STUB_SPOOL_RC:-0}"
STUB
chmod +x "$T/spool"
echo '{}' >"$T/snap.json"

in_orc() {
  : >"$T/calls.log"
  env -u DRY_RUN -u OWNER_GO -u STUB_SPOOL_RC PROJ_PATH="$PROJ_ROOT" STUB_LOG="$T/calls.log" STUB_SPOOL="$T/spool" \
    ENV=dev RESTORE_MODE=restore HUMAN_ID=HUM-4 SNAPSHOT_FILE="$T/snap.json" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-native-credential-restore.func.sh"
    do_spl_cloud_cnf() { SPL_SQL_CONN=p:r:i; SPL_CNF=x; }
    do_gcp_pin_account() { echo pin >>"$STUB_LOG"; GCP_ACCOUNT=sa@example.iam; }
    do_gcp_require_live_account() { :; }
    spl_host_spool() { SPL_SPOOL="$STUB_SPOOL"; }
    spl_via_proxy() { echo proxy >>"$STUB_LOG"; SPL_PROXY_DSN=postgres://u@127.0.0.1:1/db "$@"; }
    do_spl_native_credential_restore' >"$T/out" 2>&1 </dev/null
}

in_orc; rc=$?
(( rc == 0 )) && grep -q 'OK DRY_RUN would restore' "$T/out" && [[ ! -s "$T/calls.log" ]]
check "1. DRY_RUN is the default: a plan, no call" $?

for c in ENV=stg RESTORE_MODE=undo RESTORE_MODE= HUMAN_ID=person HUMAN_ID= SNAPSHOT_FILE=snap.json "SNAPSHOT_FILE=$T/none" RESTORE_MODE=snapshot DRY_RUN=2; do
  in_orc DRY_RUN=0 "$c"; rc=$?
  (( rc != 0 )) && grep -q FATAL "$T/out" && [[ ! -s "$T/calls.log" ]]
  check "2. refused before any call: ${c/$T/<tmp>}" $?
done

for m in snapshot rehearse restore; do
  f="$T/snap.json"; [[ "$m" == snapshot ]] && f="$T/new.json"
  in_orc ENV=prd DRY_RUN=0 RESTORE_MODE=$m SNAPSHOT_FILE="$f"; rc=$?
  (( rc != 0 )) && grep -q 'needs OWNER_GO' "$T/out" && [[ ! -s "$T/calls.log" ]]
  check "3. prd $m without OWNER_GO is refused before any call" $?
  in_orc ENV=prd DRY_RUN=0 OWNER_GO=deadbeef RESTORE_MODE=$m SNAPSHOT_FILE="$f"; rc=$?
  (( rc == 0 )) && grep -q "OK $m of HUM-4 on prd, owner go deadbeef" "$T/out" && [[ "$(grep -c '^spool' "$T/calls.log")" == 1 ]] &&
    grep -qxF "spool [hub-native-credential-restore] [--mode] [$m] [--human] [HUM-4] [--file] [$f]" "$T/calls.log" &&
    grep -qx 'dsn=postgres://u@127.0.0.1:1/db' "$T/calls.log" && ! grep -q postgres:// "$T/out"
  check "4. CONTROL: with it $m calls the CLI once, the DSN not in argv or the log" $?
done

in_orc DRY_RUN=0 STUB_SPOOL_RC=1; rc=$?
(( rc == 1 )) && grep -q 'FATAL restore of HUM-4 on dev failed' "$T/out"
check "5. a failing CLI is FATAL, rc 1" $?

(( fails == 0 )) && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
