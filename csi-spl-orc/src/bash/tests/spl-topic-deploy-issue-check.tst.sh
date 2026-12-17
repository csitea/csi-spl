#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_topic_deploy_issue_check (SPL-8233, owner t1 feb11733 msg
# 4e36d1f4: every topic carries at least 1 deployment issue, and it is done)
# and its guard in do_spl_topic_archive.
#   1. the verdicts on a fake issue list: ok, pending, no-lanes (none, all
#      diss), MISSING (exit 3), NOT-DONE (exit 3); an issue of another topic
#      in the list (a box CLI that ignores --discussion) does not count
#   2. the numbers are cnf values: TOPIC_DEPLOY_MIN_DONE=2 needs two done,
#      TOPIC_DEPLOY_LABEL names the label; the cnf keys exist in all.env.yaml
#   3. the read: --discussion <topic>, every status; DRY_RUN=1 reads nothing;
#      a bad TOPIC is refused; a failed read is exit 1
#   4. do_spl_topic_archive: MISSING refuses the archive (exit 3, no spool
#      call), ok archives, TOPIC_DEPLOY_OVERRIDE archives, a failed read
#      warns and archives, an unarchive is never checked
#   5. red controls: a judge variant that never answers MISSING, and an
#      archive variant without the guard, are both seen by the cases above
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
FUNC="$PROJ_ROOT/src/bash/run/spl-topic-deploy-issue-check.func.sh"
ARCH="$PROJ_ROOT/src/bash/run/spl-topic-archive.func.sh"
TP=a1a1a1a1-0000-4000-8000-000000000001
OT=b2b2b2b2-0000-4000-8000-000000000002

# issue NUM STATUS LABEL [TOPIC]: one issue of the hub's list JSON
issue() {
  printf '{"key": "SPL-%s", "number": %s, "status": "%s", "labels": [%s], "discussions": [{"task_id": "%s"}]}' \
    "$1" "$1" "$2" "${3:+\"$3\"}" "${4:-$TP}"
}
list() { local IFS=,; printf '{"op": "list", "result": {"issues": [%s], "next_cursor": ""}}\n' "$*" >"$T/issues.json"; }

# check [VAR=value]... [-- SNIPPET]: the action in a fresh bash, the list
# read replaced (its flags land in $T/reads); SNIPPET runs last.
check() {
  local -a vars=(); local snip=""
  while (($#)); do [[ "$1" == -- ]] && { snip="$2"; break; }; vars+=("$1"); shift; done
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" FUNC="$FUNC" T="$T" SNIPPET="$snip" TOPIC="$TP" DRY_RUN=0 \
    TOPIC_DEPLOY_LABEL= TOPIC_DEPLOY_MIN_DONE= ENV= "${vars[@]}" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { :; }
    source "$FUNC"
    spl_box_ws_cnf() { :; }
    spl_issue_list_fetch() { echo "$*" >>"$T/reads"; [[ -f "$T/list-fails" ]] && return 1; cat "$T/issues.json"; }
    eval "$SNIPPET"
    do_spl_topic_deploy_issue_check' >"$T/out" 2>&1
}
verdict() { cut -f2,3 "$T/out" | tail -n 1; }
reset() { rm -f "$T/reads" "$T/list-fails" "$T/spool" "$T/out"; }

# --- 1. the verdicts --------------------------------------------------------------
v1() { # v1 NAME WANT_RC WANT_VERDICT ISSUE...
  local name="$1" want_rc="$2" want="$3" rc=0; shift 3
  reset; list "$@"; check || rc=$?
  [[ $rc == "$want_rc" && "$(verdict)" == "$want" ]] && pass "1. $name: $want (exit $rc)" ||
    fail "1. $name: rc=$rc want $want_rc, verdict '$(verdict)' want '$want': $(cat "$T/out")"
}
v1 "lanes landed, deploy issue done" 0 $'ok\tSPL-3' "$(issue 1 "done")" "$(issue 2 diss)" "$(issue 3 "done" deploy)"
v1 "a lane still open" 0 $'pending\tSPL-2' "$(issue 1 "done")" "$(issue 2 wip)"
v1 "no issue at all" 0 $'no-lanes\t-'
v1 "every lane diss" 0 $'no-lanes\t-' "$(issue 1 diss)" "$(issue 2 diss)"
v1 "lanes landed, no deploy issue" 3 $'MISSING\tSPL-1,SPL-2' "$(issue 1 "done")" "$(issue 2 diss)"
v1 "lanes landed, deploy issue open" 3 $'NOT-DONE\tSPL-3' "$(issue 1 "done")" "$(issue 3 wip deploy)"
v1 "a done deploy issue of ANOTHER topic does not count" 3 $'MISSING\tSPL-1' "$(issue 1 "done")" "$(issue 9 "done" deploy "$OT")"

# --- 2. the numbers are cnf values -----------------------------------------------
reset; list "$(issue 1 "done")" "$(issue 3 "done" deploy)" "$(issue 4 wip deploy)"; rc=0; check TOPIC_DEPLOY_MIN_DONE=2 || rc=$?
[[ $rc == 3 && "$(verdict)" == $'NOT-DONE\tSPL-3,SPL-4' ]] && pass "2. TOPIC_DEPLOY_MIN_DONE=2: one done is NOT-DONE" || fail "2. min 2: rc=$rc $(cat "$T/out")"
reset; list "$(issue 1 "done")" "$(issue 3 "done" ship)"; rc=0; check TOPIC_DEPLOY_LABEL=ship || rc=$?
[[ $rc == 0 && "$(verdict)" == $'ok\tSPL-3' ]] && pass "2. TOPIC_DEPLOY_LABEL=ship names the label" || fail "2. label: rc=$rc $(cat "$T/out")"
CNF="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"
[[ "$(yq -r '.env.box.topic_deploy_issue_label' "$CNF")" == deploy && "$(yq -r '.env.box.topic_deploy_issue_min_done' "$CNF")" == 1 ]] &&
  pass "2. cnf env.box.topic_deploy_issue_label = deploy, _min_done = 1" || fail "2. cnf keys missing in $CNF"
reset; list "$(issue 1 "done")"; rc=0; check TOPIC_DEPLOY_MIN_DONE=0 || rc=$?
[[ $rc == 1 && ! -e "$T/reads" ]] && pass "2. a min of 0 is refused before any read" || fail "2. min 0: rc=$rc $(cat "$T/out")"

# --- 3. the read ----------------------------------------------------------------------
reset; list; check
grep -qx -- "--discussion $TP --status eval,todo,wip,paused,blocked,onhold,qas,diss,done --limit 500" "$T/reads" 2>/dev/null &&
  pass "3. it reads --discussion <topic>, every status, no assignee" || fail "3. read flags: $(cat "$T/reads" 2>/dev/null)"
reset; rc=0; check DRY_RUN=1 || rc=$?
[[ $rc == 0 && ! -e "$T/reads" ]] && pass "3. DRY_RUN=1 reads nothing" || fail "3. dry: rc=$rc $(cat "$T/out")"
reset; rc=0; check TOPIC=SPL-1 || rc=$?
[[ $rc == 1 && ! -e "$T/reads" ]] && pass "3. a TOPIC that is no uuid is refused" || fail "3. bad topic: rc=$rc"
reset; touch "$T/list-fails"; rc=0; check || rc=$?
[[ $rc == 1 ]] && pass "3. a failed read is exit 1" || fail "3. failed read: rc=$rc $(cat "$T/out")"

# --- 4. the archive guard -----------------------------------------------------------
# archive [VAR=value]... [-- SNIPPET]: do_spl_topic_archive with the desk
# replaced; a spool call lands in $T/spool. The check runs for real on the list.
archive() {
  local -a vars=(); local snip=""
  while (($#)); do [[ "$1" == -- ]] && { snip="$2"; break; }; vars+=("$1"); shift; done
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" FUNC="$FUNC" ARCH="$ARCH" T="$T" SNIPPET="$snip" TOPIC="$TP" DRY_RUN=0 \
    ENV=dev TENANT_ID=t1 DESK_AGENT=c-001 MODE=archive TOPIC_DEPLOY_LABEL= TOPIC_DEPLOY_MIN_DONE= TOPIC_DEPLOY_OVERRIDE= "${vars[@]}" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { :; }
    spl_dry_run() { [[ "${DRY_RUN:-1}" == 1 ]]; }
    source "$FUNC"; source "$ARCH"
    spl_box_ws_cnf() { :; }
    do_spl_desk_cnf() { SPL_HUB_URL=http://hub.invalid; }
    spl_desk_action_hop_to() { return 1; }
    spl_desk_box_default() { echo box-a; }
    spl_desk_validate() { :; }
    spl_desk_dir() { mkdir -p "$T/desk/spool/c-001"; echo "$T/desk"; }
    spl_host_spool() { :; }
    spl_desk_spool() { echo "$*" >>"$T/spool"; echo "{\"archived\": true}"; }
    spl_issue_list_fetch() { [[ -f "$T/list-fails" ]] && return 1; cat "$T/issues.json"; }
    eval "$SNIPPET"
    do_spl_topic_archive' >"$T/out" 2>&1
}
MISS=("$(issue 1 "done")" "$(issue 2 diss)")
reset; list "${MISS[@]}"; rc=0; archive || rc=$?
[[ $rc == 3 && ! -e "$T/spool" ]] && grep -q "no deployment issue is done" "$T/out" &&
  pass "4. MISSING: the archive is refused (exit 3), nothing sent to the hub" || fail "4. refuse: rc=$rc spool=$(cat "$T/spool" 2>/dev/null) $(cat "$T/out")"
reset; list "$(issue 1 "done")" "$(issue 3 "done" deploy)"; rc=0; archive || rc=$?
[[ $rc == 0 && -s "$T/spool" ]] && pass "4. ok: the topic is archived" || fail "4. ok: rc=$rc $(cat "$T/out")"
reset; list "${MISS[@]}"; rc=0; archive TOPIC_DEPLOY_OVERRIDE=4e36d1f4 || rc=$?
[[ $rc == 0 && -s "$T/spool" ]] && grep -q "owner's override 4e36d1f4" "$T/out" &&
  pass "4. TOPIC_DEPLOY_OVERRIDE=<owner msg id> archives it, with a WARN" || fail "4. override: rc=$rc $(cat "$T/out")"
reset; list "${MISS[@]}"; rc=0; archive TOPIC_DEPLOY_OVERRIDE=please || rc=$?
[[ $rc == 3 && ! -e "$T/spool" ]] && pass "4. an override that is no message id does not count" || fail "4. bad override: rc=$rc"
reset; touch "$T/list-fails"; rc=0; archive || rc=$?
[[ $rc == 0 && -s "$T/spool" ]] && grep -q "did not read" "$T/out" && pass "4. a failed read warns and archives" || fail "4. failed read: rc=$rc $(cat "$T/out")"
reset; list "${MISS[@]}"; rc=0; archive MODE=unarchive || rc=$?
[[ $rc == 0 && -s "$T/spool" ]] && pass "4. an unarchive is never checked" || fail "4. unarchive: rc=$rc $(cat "$T/out")"

# --- 5. red controls ------------------------------------------------------------------
reset; list "${MISS[@]}"; rc=0
check -- "$(printf 'eval "$(declare -f spl_tdi_judge | sed %q)"' 's/"MISSING", lanes, 3/"ok", lanes, 0/')" || rc=$?
[[ $rc == 0 ]] && pass "5. red control: a judge that never answers MISSING exits 0, which case 1 would fail" || fail "5. judge variant: rc=$rc"
reset; list "${MISS[@]}"; rc=0
archive -- 'spl_tdi_archive_guard() { :; }' || rc=$?
[[ $rc == 0 && -s "$T/spool" ]] && pass "5. red control: an archive without the guard archives the MISSING topic, which case 4 would fail" || fail "5. guard variant: rc=$rc"

echo "---"
[[ $fails == 0 ]] && echo "spl-topic-deploy-issue-check: all passed" || echo "spl-topic-deploy-issue-check: $fails FAILED"
exit $((fails > 0))
