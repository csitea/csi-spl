#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_lane_landed_sweep (spec 157 row B5b, SPL-8307) lists the live
#          lanes whose reviewed sha is already on origin/master while
#          automation.log has no accepted-close for their PASS row. A
#          sandbox: a temp bare origin, one clone, its own SPOOL_ROOT
#          (automation.log), a fixture lane map file and a stub sender. No
#          network, no hub, no live spool.
#   1. c-901 (its sha an ancestor of master) and c-902 (cherry-picked onto
#      master: same patch-id, other sha) are WAITING; c-903 (landed, but
#      accepted-close'd), c-904 (its commit only on a branch), c-905 (landed,
#      its lane done) and c-906 (a sha the repo does not hold) are not
#   2. the dry run sends nothing and writes no log line
#   3. DRY_RUN=0 notes the holder once per WAITING lane, a second run is quiet
#   4. an unreadable lane map stops the run (rc 1), nothing listed
#   LANDED_FUNC points the test at another copy of the action: the red
#   control (drop the merge-base --is-ancestor check) runs it against a
#   mutant, c-901 is then missed (see the commit that added this file).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID
FUNC="${LANDED_FUNC:-$PROJ_ROOT/src/bash/run/spl-lane-landed-sweep.func.sh}"

B="$T/origin.git" L="$T/clone" SP="$T/spool"
G=(-c user.name=lane -c user.email=lane@example.com -c init.defaultBranch=master)
LOG="$SP/dispatch/automation.log"
mkdir -p "$SP/dispatch"
# shellcheck disable=SC2016 # the stub expands its own args at run time
printf '#!/bin/sh\necho "SEND $*" >>"$SEND_LOG"\n' >"$T/send.sh"

# commit <file>: one commit in the clone, its sha printed
commit() { echo "$1" >"$L/$1"; git -C "$L" add "$1" && git "${G[@]}" -C "$L" commit -qm "add $1" && git -C "$L" rev-parse HEAD; }
git "${G[@]}" init -q --bare "$B" && git "${G[@]}" clone -q "$B" "$L" 2>/dev/null
commit base >/dev/null
S1="$(commit a)" S3="$(commit c)" S5="$(commit e)"
git -C "$L" push -q origin master
git -C "$L" checkout -qb lane
S2="$(commit b)" S4="$(commit d)"
git -C "$L" checkout -q master
commit f >/dev/null # another parent: the pick gets its own sha
git "${G[@]}" -C "$L" cherry-pick "$S2" >/dev/null && git -C "$L" push -q origin master
git -C "$L" fetch -q origin
S6=0123456789abcdef0123456789abcdef01234567
[[ "$(git -C "$L" log -1 --format=%s origin/master)" == "add b" && "$(git -C "$L" rev-parse origin/master)" != "$S2" ]] && git -C "$L" merge-base --is-ancestor "$S1" origin/master ||
  { echo "FAIL: fixture"; exit 1; }

row() { echo "PASS 2026-12-22T0$1:00:00Z m-$1 dispatch-t$1 c-90$1 a-80$1 $2"; }
{ row 1 "$S1"; row 2 "$S2"; row 3 "$S3"; row 4 "$S4"; row 5 "$S5"; row 6 "$S6"
  echo "2026-12-22T09:00:00Z accepted-close m-3 action=accepted actor=c-002"; } >"$LOG"
lane() { printf '{"agent_id":"%s","agent_box":"boxa","state":"%s"}' "$1" "$2"; }
echo "{\"lanes\":[$(lane c-901@boxa live),$(lane c-902 live),$(lane c-903 live),$(lane c-904 live),$(lane c-905 "done"),$(lane c-906 live)]}" >"$T/lanes.json"

# sweep [VAR=value]...: the action in a fresh bash; output in $T/out, rc returned
sweep() {
  # shellcheck disable=SC2016 # the script is single-quoted on purpose
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPOOL_ROOT="$SP" LANDED_SEND="$T/send.sh" SEND_LOG="$T/sends.log" \
    LANDED_LANES_FILE="$T/lanes.json" LANDED_REPO="$L" LANDED_FETCH_SCRIPT=none LANDED_TO=c-002@boxa LEASE_ORCH=c-001 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/spl-dispatch-lease.func.sh "$PROJ_PATH"/src/bash/run/spl-accepted-close.func.sh; do source "$f"; done
    source "$0" || { echo "FATAL cannot source $0"; exit 97; }
    do_spl_lane_landed_sweep' "$FUNC" >"$T/out" 2>&1
}
waiting() { grep -oE '^WAITING c-90[0-9]@boxa' "$T/out" | awk '{ print $2 }' | paste -sd' '; }
sends() { cat "$T/sends.log" 2>/dev/null | grep -c -- '--kind note'; }

# 1 + 2: the dry run
lines0="$(wc -l <"$LOG")"
sweep; rc=$?
got="$(waiting)"
if (( rc == 0 )) && [[ "$got" == "c-901@boxa c-902@boxa" ]] && grep -q "c-901@boxa .*(ancestor)" "$T/out" &&
  grep -q "c-902@boxa .*(patch-id)" "$T/out" && grep -q "INFO reviewed sha $S6 is no commit" "$T/out"; then
  pass "1. WAITING: c-901 (ancestor) and c-902 (patch-id); not c-903 (accepted), c-904 (not on master), c-905 (done), c-906 (unknown sha)"
else fail "1. rc=$rc waiting='$got' out=$(cat "$T/out")"; fi
if [[ "$(sends)" == 0 && "$(wc -l <"$LOG")" == "$lines0" ]] && grep -q 'PLAN note c-002@boxa about c-901@boxa' "$T/out"; then
  pass "2. the dry run plans the notes, sends none, writes no log line"
else fail "2. sends=$(sends) out=$(cat "$T/out")"; fi

# 3: live, then again
sweep DRY_RUN=0; rc=$?
n1="$(sends)"
sweep DRY_RUN=0; rc2=$?
if (( rc == 0 && rc2 == 0 )) && [[ "$n1" == 2 && "$(sends)" == 2 ]] && [[ "$(grep -c ' landed-sweep m-[12] action=noted to=c-002@boxa ' "$LOG")" == 2 ]] &&
  grep -q -- '--from c-001 --to c-002@boxa --kind note --task dispatch-t1 ' "$T/sends.log"; then
  pass "3. DRY_RUN=0 notes the holder once per waiting lane (2), the second run sends nothing"
else fail "3. rc=$rc/$rc2 sends=$n1/$(sends) log=$(grep landed-sweep "$LOG")"; fi

# 4: the lane map unreadable
echo 'not json' >"$T/lanes.json"
sweep; rc=$?
if (( rc == 1 )) && [[ -z "$(waiting)" ]] && grep -q 'FATAL the lane map cannot be read' "$T/out"; then
  pass "4. an unreadable lane map stops the run (rc 1), nothing listed"
else fail "4. rc=$rc out=$(cat "$T/out")"; fi

(( fails == 0 )) && echo "OK: spl-lane-landed-sweep all passed" || echo "FAIL: spl-lane-landed-sweep $fails failed"
exit "$fails"
