#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 162 row T8, case C41 orc half (SPL-6768): do_spl_evlog_groups
# and do_spl_evlog_link, with the hub operator call and the desk stubbed (the
# routes themselves: internal/hub/log_events_test.go, row T4):
#   1. a group with no issue is new, one past the growth rule is growing, one
#      linked and quiet is not listed; a done issue that fired after its close
#      is growing, one quiet since is not; every page is read; the summary
#      (open counts the reopened one); with ENV=dev the issues are still read
#      on the lease's env and tenant (LEASE_ENV, LEASE_TENANT), not on dev
#   2. EVLOG_ISSUE_CHECK=0 skips the done rule and reads no issue
#   3. no seated desk: a WARN, the done rule skipped, the n rule still holds
#   4. EVLOG_SINCE and EVLOG_KIND reach the filter and the query
#   5. bad input fails fast, before any call; a hub refusal fails the read
#   6. do_spl_evlog_link: DRY_RUN (default) prints the body and calls nothing;
#      DRY_RUN=0 POSTs it and prints issue_key and issue_n; 404 fails
#   7. the n rule on its boundaries: n = 2 * issue_n and n - issue_n = 9 are
#      quiet, one past each is growing
# Red control (commit body): the growth rule without its issue_n check lists
# every linked group, so case 1 fails on the quiet group.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

ago() { date -u -d "-$1" +%Y-%m-%dT%H:%M:%SZ; }
grp() { # fp kind n issue_key issue_n first_at at message
  printf '{"id":1,"at":"%s","kind":"%s","level":"error","actor":"hub","message":"%s","origin_kind":"component","origin_ref":"x","fingerprint":"%s","first_at":"%s","n":%s,"issue_key":"%s","issue_n":%s,"human_id":""}' \
    "$7" "$2" "$8" "$1" "$6" "$3" "$4" "$5"
}
FA=aaaaaaaaaaaaaaaa FB=bbbbbbbbbbbbbbbb FC=cccccccccccccccc FD=dddddddddddddddd FE=eeeeeeeeeeeeeeee
PAGE1='{"events":[{"id":9,"at":"'"$(ago '1 hour')"'","kind":"hub.started","level":"info","actor":"hub","message":"up","origin_kind":"component","origin_ref":"hub"},'"$(grp $FA error.http_server 3 '' 0 "$(ago '10 days')" "$(ago '1 hour')" 'GET /v1/x: boom')"','"$(grp $FB error.loop_panic 30 SPL-11 5 "$(ago '3 days')" "$(ago '2 hours')" 'loop sweep')"'],"next_before":5}'
PAGE2='{"events":['"$(grp $FC error.http_server 12 SPL-12 10 "$(ago '3 days')" "$(ago '1 hour')" 'quiet one')"','"$(grp $FD error.log 4 SPL-13 4 "$(ago '5 days')" "$(ago '1 hour')" 'back after fix')"','"$(grp $FE error.log 4 SPL-14 4 "$(ago '5 days')" "$(ago '3 days')" 'fixed for good')"'],"next_before":0}'
CLOSED="$(ago '2 days')"
mkdir -p "$T/root/dispatch" && printf 'LEASE_ENV=prd\nLEASE_TENANT=t1\n' >"$T/root/dispatch/lease.conf"

run() {
  : >"$T/calls"
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/root" CALLS="$T/calls" P1="$PAGE1" P2="$PAGE2" CLOSED="$CLOSED" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { :; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
    do_spl_cloud_cnf() { SPL_CNF=/dev/null SPL_PROJECT=csi-spl-$ENV; }
    spl_hub_operator_url() { SPL_HUB_URL=https://hub.invalid; }
    do_gcp_pin_account() { echo "pin" >>"$CALLS"; GCP_ACCOUNT=sa@example.iam.gserviceaccount.com; }
    do_gcp_require_live_account() { :; }
    spl_hub_operator_call() {
      echo "hub $1 $2 ${3:-}" >>"$CALLS"
      SPL_HUB_OP_STATUS="${STUB_CODE:-200}"
      if [[ -n "${STUB_BODY:-}" ]]; then SPL_HUB_OP_BODY="$STUB_BODY"
      elif [[ "$2" == *before=5* ]]; then SPL_HUB_OP_BODY="$P2"; else SPL_HUB_OP_BODY="$P1"; fi
    }
    spl_lane_issue_desk() { echo "desk" >>"$CALLS"; [[ "${STUB_DESK:-1}" == 1 ]] && spl_lane_issue_where "$1"; }
    spl_desk_issue_run() {
      echo "issue $1 $3 env=$ENV tenant=$TENANT_ID state=${SPL_STATE_DIR:-}" >>"$CALLS"
      case "$3" in
        SPL-13|SPL-14) printf "{\"result\":{\"issue\":{\"status\":\"done\",\"completed_at\":\"%s\"}}}\n" "$CLOSED" ;;
        *) printf "{\"result\":{\"issue\":{\"status\":\"wip\",\"completed_at\":\"\"}}}\n" ;;
      esac
    }
    "${ACTION:-do_spl_evlog_groups}"' >"$T/o" 2>&1
}
listed() { grep -qP "^evlog-group\t$1\t$2\t" "$T/o"; }
absent() { ! grep -q "$1" "$T/o"; }

# --- 1. new, growing, quiet; the done rule; paging; summary -------------------
run ENV=prd; rc=$?
[[ $rc -eq 0 ]] && listed new $FA && listed growing $FB && absent $FC && listed growing $FD && absent $FE && absent hub.started \
  && grep -qxF 'hub GET /v1/operator/events?kind=error.&limit=200 ' "$T/calls" \
  && grep -qxF 'hub GET /v1/operator/events?kind=error.&limit=200&before=5 ' "$T/calls" \
  && grep -qxF 'evlog-groups env=prd open=4 unissued_7d=1 new=1 growing=2' "$T/o" \
  && pass "1. new $FA, growing $FB (n rule) and $FD (fired after its issue closed); quiet $FC and $FE not listed; 2 pages; summary" \
  || fail "1. rc=$rc $(cat "$T/calls" "$T/o")"
run ENV=dev TENANT_ID=t9 SPL_STATE_DIR=/x/cloud/dev; rc=$?
[[ $rc -eq 0 ]] && listed growing $FD && [[ "$(grep -c '^issue get SPL-1[1-4] env=prd tenant=t1 state=$' "$T/calls")" == 4 ]] \
  && ! grep -q '^issue.*env=dev' "$T/calls" && grep -qxF 'evlog-groups env=dev open=4 unissued_7d=1 new=1 growing=2' "$T/o" \
  && pass "1. ENV=dev groups read their 4 issues on the lease's prd hub and tenant t1, not dev" || fail "1. dev: rc=$rc $(cat "$T/calls" "$T/o")"

# --- 2. the done rule off -----------------------------------------------------
run ENV=prd EVLOG_ISSUE_CHECK=0; rc=$?
[[ $rc -eq 0 ]] && listed new $FA && listed growing $FB && absent $FD && ! grep -q '^issue\|^desk' "$T/calls" \
  && grep -q 'new=1 growing=1$' "$T/o" \
  && pass "2. EVLOG_ISSUE_CHECK=0 reads no issue and lists by the n rule only" || fail "2. rc=$rc $(cat "$T/calls" "$T/o")"

# --- 3. no seated desk --------------------------------------------------------
run ENV=dev STUB_DESK=0; rc=$?
[[ $rc -eq 0 ]] && listed growing $FB && absent $FD && grep -q 'WARN no seated desk to read the 4 linked issue(s)' "$T/o" \
  && ! grep -q '^issue' "$T/calls" \
  && pass "3. no desk: WARN, done rule skipped, n rule kept" || fail "3. rc=$rc $(cat "$T/calls" "$T/o")"

# --- 4. EVLOG_SINCE, EVLOG_KIND -----------------------------------------------
run ENV=dev EVLOG_SINCE="$(ago '4 days')" EVLOG_KIND=error.log EVLOG_ISSUE_CHECK=0; rc=$?
[[ $rc -eq 0 ]] && absent $FA && listed growing $FB && grep -qxF 'hub GET /v1/operator/events?kind=error.log&limit=200 ' "$T/calls" \
  && grep -qxF 'evlog-groups env=dev open=2 unissued_7d=0 new=0 growing=1' "$T/o" \
  && pass "4. EVLOG_SINCE drops the group first seen before it; EVLOG_KIND is the ?kind= prefix" || fail "4. rc=$rc $(cat "$T/calls" "$T/o")"

# --- 5. fail fast; a hub refusal ----------------------------------------------
for bad in "ENV=" "ENV=stg" "EVLOG_KIND=hub." "EVLOG_KIND=error.X" "EVLOG_SINCE=yesterday" "EVLOG_ISSUE_CHECK=2"; do
  run ENV=dev "$bad"; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q FATAL "$T/o" && pass "5. $bad fails fast, no call" || fail "5. $bad: rc=$rc $(cat "$T/calls" "$T/o")"
done
run ENV=prd STUB_CODE=403 STUB_BODY='{"error":"forbidden","message":"only an admin of the operator workspace"}'; rc=$?
[[ $rc -ne 0 ]] && grep -q 'FATAL GET /v1/operator/events?kind=error.&limit=200 answered HTTP 403: only an admin' "$T/o" && ! grep -q '^evlog-groups' "$T/o" \
  && pass "5. a 403 fails the read and prints no summary" || fail "5. 403: rc=$rc $(cat "$T/o")"

# --- 6. do_spl_evlog_link -------------------------------------------------------
LINK=(ACTION=do_spl_evlog_link ENV=prd "FP=$FA" ISSUE_KEY=SPL-77)
run "${LINK[@]}"; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls" ]] && grep -qxF '{"fingerprint":"'$FA'","issue_key":"SPL-77"}' "$T/o" && grep -q 'OK DRY_RUN would link' "$T/o" \
  && pass "6. link DRY_RUN (default) prints the body, calls nothing" || fail "6. dry: rc=$rc $(cat "$T/calls" "$T/o")"
run "${LINK[@]}" DRY_RUN=0 STUB_BODY="$(grp $FA error.http_server 3 SPL-77 3 "$(ago '1 day')" "$(ago '1 hour')" m)"; rc=$?
[[ $rc -eq 0 ]] && [[ "$(sed -n 1p "$T/calls")" == pin ]] && grep -qxF 'hub POST /v1/operator/events/link {"fingerprint":"'$FA'","issue_key":"SPL-77"}' "$T/calls" \
  && grep -qxF '{"fingerprint":"'$FA'","kind":"error.http_server","n":3,"issue_key":"SPL-77","issue_n":3}' "$T/o" \
  && grep -q "OK group $FA is linked to SPL-77 at n=3" "$T/o" \
  && pass "6. link DRY_RUN=0 POSTs as the SA; the group comes back with issue_key and issue_n = n" || fail "6. write: rc=$rc $(cat "$T/calls" "$T/o")"
run "${LINK[@]}" DRY_RUN=0 STUB_CODE=404 STUB_BODY='{"error":"not_found"}'; rc=$?
[[ $rc -ne 0 ]] && grep -q "FATAL the prd hub has no error group $FA (404)" "$T/o" && pass "6. link to an unknown group fails (404)" || fail "6. 404: rc=$rc $(cat "$T/o")"
for bad in "FP=ABC" "FP=" "ISSUE_KEY=PROJ-1" "ISSUE_KEY=" "DRY_RUN=yes" "ENV=stg"; do
  run "${LINK[@]}" DRY_RUN=0 "$bad"; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q FATAL "$T/o" && pass "6. link $bad fails fast, no call" || fail "6. link $bad: rc=$rc $(cat "$T/calls" "$T/o")"
done

# --- 7. the n rule's boundaries ------------------------------------------------
B=""; for c in "1111111111111111 20 10" "2222222222222222 21 10" "3333333333333333 9 0" "4444444444444444 10 0" \
               "5555555555555555 18 9" "6666666666666666 19 9"; do
  read -r fp n in <<<"$c"; B+="${B:+,}$(grp "$fp" error.log "$n" SPL-20 "$in" "$(ago '1 day')" "$(ago '1 hour')" b)"
done
run ENV=prd EVLOG_ISSUE_CHECK=0 STUB_BODY='{"events":['"$B"'],"next_before":0}'; rc=$?
[[ $rc -eq 0 ]] && absent 1111111111111111 && listed growing 2222222222222222 && absent 3333333333333333 \
  && listed growing 4444444444444444 && absent 5555555555555555 && listed growing 6666666666666666 && grep -q 'growing=3$' "$T/o" \
  && pass "7. n rule boundaries: 20/10, 9/0, 18/9 quiet; 21/10, 10/0, 19/9 growing" || fail "7. rc=$rc $(cat "$T/o")"

(( fails == 0 )) && echo "ALL PASS: spl-evlog-groups" || { echo "FAILED: $fails"; exit 1; }
