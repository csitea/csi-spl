#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9978 do_spl_test_admin_window (the hub call stubbed) and its
#   wiring in workflows 23 and 24.
#   1. open ends the access 18..20 min ahead; close ends it in the past
#   2. the CI key (stdin) is a 0600 file for the call, gone after it, also when
#      the call fails or the run is ended by a signal; never in the environment
#   3. close fails when the hub does not say ended; bad input calls nothing
#   5. SPL-10062: the id must be the account of cnf join_check_email: another
#      member's id is refused before any write, and no email is printed; a
#      failed read refuses open and lets close go on; a dry run reads nothing
#   4. both workflows open before the test, close always, hand the key over on
#      stdin to these steps only, share one group per env and run one at a time
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0 KEY=""
printf 'env: {box: {join_check_human: HUM-7, join_check_tenant: w1, join_check_email: Probe@Example.com}}\n' >"$T/cnf.yaml"
OURS='{"human_id":"HUM-7","emails":[{"email":"alias@example.com","state":"active","main":true},{"email":"probe@example.com","state":"active","main":false}]}'

run() {
  : >"$T/calls"; : >"$T/reads"
  env READS="$T/reads" WHO="$OURS" PROJ_PATH="$PROJ_ROOT" ENV=dev DRY_RUN=0 CALLS="$T/calls" CNF="$T/cnf.yaml" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { :; }
    source "$PROJ_PATH/src/bash/run/spl-test-admin-window.func.sh"
    do_spl_cloud_cnf() { SPL_CNF="$CNF"; ! env | grep k3y || echo ENV-LEAK; }
    spl_hub_operator_url() { :; }
    do_gcp_pin_account() { GCP_ACCOUNT=sa@example.com; }
    do_gcp_require_live_account() { :; }
    spl_hub_operator_call() {
      echo "$1 $2" >>"$READS"
      SPL_HUB_OP_STATUS="${WHO_CODE:-200}" SPL_HUB_OP_BODY="$WHO"; return "${WHO_RC:-0}"; }
    do_spl_hub_member_access_until() {
      local k="${GCP_SA_KEY_FILE:-}"
      echo "$TENANT_ID $HUMAN_ID $(( $(date -d "$ACCESS_UNTIL" +%s) - $(date +%s) )) env=$(env | grep -c k3y) key=${k:+$(stat -c %a "$k"):$(cat "$k")} file=$k" >>"$CALLS"
      [[ -z "${SIG:-}" ]] || kill -s "$SIG" "$BASHPID"
      SPL_HUB_OP_BODY="{\"access_ended\":${ENDED:-true}}"; return "${CALL_RC:-0}"; }
    do_spl_test_admin_window' >"$T/o" 2>&1 < <(printf %s "$KEY")
}
left() { awk '{print $3}' "$T/calls"; }
gone() { local f; f="$(sed 's/.*file=//' "$T/calls")"; [[ -n "$f" && ! -e "$f" ]]; }

run TEST_ADMIN_WINDOW=open; rc=$?
[[ $rc -eq 0 ]] && grep -q '^w1 HUM-7 ' "$T/calls" && (( $(left) > 1080 && $(left) <= 1200 )) \
  && pass "1. open: at most 20 min ahead" || fail "1. open: rc=$rc $(cat "$T/calls" "$T/o")"
run TEST_ADMIN_WINDOW=close; rc=$?
[[ $rc -eq 0 ]] && (( $(left) < 0 )) && pass "1. close: ended in the past" || fail "1. close: rc=$rc $(cat "$T/calls" "$T/o")"

KEY=k3y # a shell variable, not exported: stdin only
# no SIGINT case: a suite run in the background ignores it
for c in "CALL_RC=0 0" "CALL_RC=1 1" "SIG=TERM 143"; do
  run TEST_ADMIN_WINDOW=open TEST_ADMIN_KEY_STDIN=1 "${c% *}"; rc=$?
  [[ $rc -eq ${c#* } ]] && grep -q 'env=0 key=600:k3y ' "$T/calls" && gone && ! grep -qE 'k3y|ENV-LEAK' "$T/o" \
    && pass "2. key 0600 for the call, then gone (${c% *})" || fail "2. key ${c% *}: rc=$rc $(cat "$T/calls" "$T/o")"
done
KEY=""

run TEST_ADMIN_WINDOW=close ENDED=false && fail "3. close passed though the access is open" || pass "3. close fails when the hub says it is open"
for bad in TEST_ADMIN_WINDOW= TEST_ADMIN_WINDOW=on "CNF=/dev/null TEST_ADMIN_WINDOW=open" "TEST_ADMIN_KEY_STDIN=1 TEST_ADMIN_WINDOW=open"; do
  # shellcheck disable=SC2086 # a case may set two vars
  run $bad; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q FATAL "$T/o" && pass "3. $bad refused, no call" || fail "3. $bad: rc=$rc"
done

quiet() { ! grep -qi '@example.com' "$T/o"; }
other="${OURS//probe@/other@}" pending="${OURS/%active\",\"main\":false\}]\}/pending\",\"main\":false\}]\}}"
[[ "$pending" == *'"state":"pending"'* ]] || fail "5. the pending fixture holds no pending row"
for w in open close; do
  for who in "$other" "$pending" '{"human_id":"HUM-7","emails":[]}'; do
    run TEST_ADMIN_WINDOW=$w WHO="$who"; rc=$?
    [[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q 'FATAL HUM-7 in dev is not the account' "$T/o" && quiet \
      && pass "5. $w: another member's id refused, no write" || fail "5. $w, wrong member: rc=$rc writes=$(wc -l <"$T/calls") $(cat "$T/o")"
  done
  run TEST_ADMIN_WINDOW=$w; rc=$?
  [[ $rc -eq 0 && -s "$T/calls" && "$(cat "$T/reads")" == 'GET /v1/operator/humans/HUM-7/emails' ]] && quiet \
    && pass "5. $w: our account, read once, then written" || fail "5. $w, ours: rc=$rc $(cat "$T/reads" "$T/o")"
done
for bad in WHO_RC=1 WHO_CODE=403 WHO=oops 'WHO={"human_id":"HUM-8","emails":[]}'; do
  run TEST_ADMIN_WINDOW=open "$bad"; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q 'FATAL could not read whose' "$T/o" && quiet && pass "5. open refused on a failed read ($bad)" || fail "5. open, $bad: rc=$rc $(cat "$T/o")"
  run TEST_ADMIN_WINDOW=close "$bad"; rc=$?
  [[ $rc -eq 0 && -s "$T/calls" ]] && grep -q 'WARN could not read whose' "$T/o" && quiet && pass "5. close goes on after a failed read ($bad)" || fail "5. close, $bad: rc=$rc $(cat "$T/o")"
done
run TEST_ADMIN_WINDOW=open DRY_RUN=1; rc=$?
[[ $rc -eq 0 && ! -s "$T/reads" ]] && pass "5. a dry run reads nothing from the hub" || fail "5. dry run: rc=$rc $(cat "$T/reads")"

for f in 23_join-check:join-check:do_spl_join_check 24_hub-load-test:load:do_spl_hub_load_test; do
  IFS=: read -r wf job act <<<"$f"
  J="$(yq -o=json '.' "$APP_ROOT/.github/workflows/$wf.yml")"
  jq -e --arg act "$act" --arg job "$job" '
    .concurrency.group != null and .concurrency."cancel-in-progress" == false and (.jobs[$job] |
    (.concurrency.group | startswith("test-admin-")) and .concurrency."cancel-in-progress" == false
    and ([.steps[] | if .env.TEST_ADMIN_WINDOW then .env.TEST_ADMIN_WINDOW elif ((.run // "") | contains($act)) then "test" else empty end] == ["open", "test", "close"])
    and ([.steps[] | select(.env.TEST_ADMIN_WINDOW == "close")][0].if | startswith("always()"))
    and ([.steps[] | select(.env.TEST_ADMIN_WINDOW) | .run | contains("\"$TEST_ADMIN_SA_KEY\" | env -u TEST_ADMIN_SA_KEY TEST_ADMIN_KEY_STDIN=1 ")] == [true, true])
    and ([.steps[] | select(.env.TEST_ADMIN_SA_KEY and (.env.TEST_ADMIN_WINDOW | not))] == []))' <<<"$J" >/dev/null \
    && pass "4. $wf: open, test, close always, one group" || fail "4. $wf is not wired"
done

echo
(( fails == 0 )) && { echo "ALL PASS (spl-test-admin-window)"; exit 0; }
echo "$fails FAILED (spl-test-admin-window)"; exit 1
