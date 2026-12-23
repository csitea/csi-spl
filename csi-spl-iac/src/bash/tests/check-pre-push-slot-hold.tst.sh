#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9019 -- one gate run takes ONE gate slot and holds it across
#          all its parts. Measured before it (c-934, one box, 24 h): 37 of 141
#          gate runs waited for a slot, 11.3 h in all; 13 of them waited at
#          2..3 parts, as each part freed its slot and queued again.
#   Fake 2-slot box (SPL_GATE_SLOTS=2, no land reserve), both slots held; a
#   run of parts c1 (cached) p1 c2 (cached) p2 p3 tail (tail: no slot part)
#   queues, a second waiter W queues behind it, then one slot frees:
#   1. the 3-part run waits at most once: one ticket for the whole run
#   2. a cached part never waits: c1 PASSes before the run's first ticket,
#      and the run's one ticket is p1's
#   3. the slot is held across parts: p2's and p3's suites see the run's
#      slot, and its .who names the part that runs (gate_slot_relabel)
#   4. the run frees it after its last slot part: tail runs with no slot of
#      the run, and W gets the slot
#   5. a killed run frees its slot: kill -9 of a run in its part (its part's
#      child still holds the fd), a new waiter gets the slot by the reclaim,
#      with that child still alive, well below the wait cap (whole $SECONDS:
#      waited may read 1 across a second boundary, SPL-9339)
#   6. orc-features with its box lock busy: the run keeps its slot while it
#      waits for the lock (SPL-8972: slot first, then the lock; the lock
#      holder never waits for a slot, so no deadlock), a waiter gets no slot
#      meanwhile, and orc-features runs in that same slot once the lock frees
#   7. orc-features with its box lock free runs under the run's slot: a run
#      of p1 orc-features with a waiter behind it still takes one ticket
#   8. the lock refused while the run holds its slot (SPL-8972): orc-features
#      FAILs SLOT-BUSY, the run keeps its slot (_pp_slot_drop, not
#      _pp_slot_hold_end) while a waiter W8 queues for it, its next part p2
#      runs in it with no second ticket, and W8 gets it only at the run's end
#   RED CONTROL SPL-8972 (origin/master 1f30f2044's func): 6 and 8 FAIL (the
#   run frees its slot to wait for the lock, then queues for a slot again).
#   RED CONTROL: against origin/master before SPL-9019 (PP_ROOT=<a tree of its
#   csi-spl-iac>, 90355be0b9) 1 and 7 FAIL (2 tickets: the next part queues
#   again behind W); 2..6 are controls and pass on both (3 too: W frees the
#   same slot-2).
#------------------------------------------------------------------------------
# test-timeout: 120
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
unset SPL_GATE_SLOT_HELD GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_ON_MAX SPL_GATE_SLOT_PRIO
unset PRE_PUSH_SLOT_ON_MAX PRE_PUSH_PART_TIMEOUT PRE_PUSH_BUDGET_CNF PRE_PUSH_SLOT_SKIP_P50
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
source "$APP_ROOT/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
PP_ROOT="${PP_ROOT:-$PROJ_ROOT}"
FUNC="$PP_ROOT/src/bash/run/check-pre-push.func.sh"
LIB="$PP_ROOT/lib/bash/funcs/gate-slot.func.sh"
fails=0
pids=()
tmp_dir
# every process this test starts is stopped by its recorded pid, never a pattern
trap 'kill "${pids[@]}" 2>/dev/null; [[ -s "$T/k.child" ]] && kill "$(cat "$T/k.child")" 2>/dev/null; rm -rf "$T"' EXIT
export SPL_GATE_SLOT_DIR="$T/slots" SPL_GATE_SLOT_POLL=0.1 SPL_GATE_SLOTS=2 SPL_GATE_SLOT_WAIT_MAX=30
export SPL_GATE_SLOT_LAND_RESERVE=0 PRE_PUSH_LANE_SHARES=off PRE_PUSH_RUN_BUDGET=0 PRE_PUSH_LINT=0 SPOOL_TEST=1
export PRE_PUSH_SLOT_PARTS="c1 c2 p1 p2 p3 k1"
has() { [[ -e "$T/$1" ]]; }
check() { [[ "$3" == *"$2"* ]] && pass "$1" || fail "$1 -- want '$2' in: $3"; }
tickets() { local f n=0; for f in "$1"/q-[0-9]*; do [[ -e "$f" ]] && n=$((n + 1)); done; echo "$n"; }

do_log() { echo "LOG $*"; }
# shellcheck source=../run/check-pre-push.func.sh
. "$FUNC"
# shellcheck source=../../../lib/bash/funcs/gate-slot.func.sh
. "$LIB"
# the run's parts are stubs: no cache but c1/c2, no tools, no baseline, no pidfile
_pp_key() { echo "key-$2"; }
_pp_cache_has() { [[ "$1" == key-c* ]]; }
_pp_cache_add() { :; }; _pp_missing_tools() { :; }; _pp_paths() { echo x; }
_pp_baseline_tree() { return 1; }; _pp_baseline_reap() { :; }; _pp_baseline_cleanup() { :; }
_pp_busy_mark() { :; }
_pp_label() { echo "$1"; }; _pp_fn() { echo "_p_${1//-/_}"; }
eval "$(declare -f _pp_verdict | sed '1s/^_pp_verdict/_pp_verdict_real/')"
_pp_verdict() { echo "VERDICT $*" >>"$T/run.events"; _pp_verdict_real "$@"; }
# every ticket the run takes is one wait (only a waiter that finds no free slot joins)
eval "$(declare -f _gs_q_join | sed '1s/^_gs_q_join/_gs_q_join_real/')"
_gs_q_join() { echo "JOIN $_GS_LABEL" >>"$T/run.events"; _gs_q_join_real "$@"; }
_PP_LOG="$T/pre-push.log" _PP_TOP="$T/tree" _PP_HEAD=deadbeef _PP_TIER=fast
export PRE_PUSH_PIDFILE="$T/pp.pid"
mkdir -p "$T/tree"

# a part body: what slot its suite sees, and the label on the run's slot
_body() {
  local who=""
  [[ -n "${SPL_GATE_SLOT_HELD:-}" && -e "${SPL_GATE_SLOT_HELD}.who" ]] && who="$(cat "$SPL_GATE_SLOT_HELD.who")"
  echo "BODY $1 held=${SPL_GATE_SLOT_HELD:-none} who=$who" >>"$T/run.events"
}
_p_p1() { _body p1; }; _p_p2() { _body p2; }; _p_p3() { _body p3; }
_p_c1() { _body c1; }; _p_c2() { _body c2; }
# tail: a later part that takes no slot -- the run must hold none by now
_p_tail() {
  local f mine=0
  for f in "$T"/slots/slot-[0-9]*.who; do
    read -r pid _ <"$f" 2>/dev/null && [[ "$pid" == "$BASHPID" ]] && mine=$((mine + 1))
  done
  echo "TAIL run-held=$mine" >>"$T/run.events"
}

# <name>: a holder of one slot until $T/<name>.go appears
holder() {
  LIB="$LIB" D="$T" N="$1" SPOOL_AGENT_ID="x-$1" bash -c '
    . "$LIB"; gate_slot_acquire "$N"; touch "$D/$N.in"
    while [[ ! -e "$D/$N.go" ]]; do sleep 0.1; done; gate_slot_release' >"$T/$1.log" 2>&1 &
  pids+=("$!")
}
holder h; holder x
wait_event 20 has h.in && wait_event 20 has x.in || fail "setup: the two holders never got the slots"

# the run, in the background: both slots are busy
(
  local_all="c1 p1 c2 p2 p3 tail"
  all="$local_all" parts="$local_all" mode=fast
  _PP_NAMES=() _PP_STAT=() _PP_SECS=() _PP_FAILED=0 _PP_BASE_WT=""
  _pp_run_parts "$T/tree" nobase "" ""
  touch "$T/r.done"
) >"$T/run.log" 2>&1 &
rpid=$!; pids+=("$rpid")
wait_event 20 eval '[[ "$(tickets "$T/slots")" -ge 1 ]]' || fail "setup: the run never queued"
# W queues behind the run, and holds its slot 1 s once it has it
LIB="$LIB" D="$T" SPOOL_AGENT_ID=x-w bash -c '
  . "$LIB"; gate_slot_acquire w; touch "$D/w.in"; sleep 1; gate_slot_release' >"$T/w.log" 2>&1 &
pids+=("$!")
wait_event 20 eval '[[ "$(tickets "$T/slots")" -ge 2 ]]' || fail "setup: W never queued"
touch "$T/x.go"
wait_event 60 has r.done || fail "setup: the run never ended: $(cat "$T/run.log")"
wait_event 20 has w.in || fail "4: W never got a slot after the run"
ev="$(cat "$T/run.events" 2>/dev/null)"

# 1. one wait for the whole run
joins="$(grep -c '^JOIN ' <<<"$ev")"
[[ "$joins" == 1 ]] && pass "1: the 3-part run waited once (1 ticket)" || fail "1: the run took $joins tickets: $(grep '^JOIN' <<<"$ev" | paste -sd, -)"
for p in p1 p2 p3; do check "1: $p PASSes" "VERDICT $p PASS " "$ev"; done

# 2. a cached part never waits
first="$(grep -nm1 '^JOIN ' <<<"$ev" | cut -d: -f1)"
c1="$(grep -nm1 '^VERDICT c1 PASS-cached' <<<"$ev" | cut -d: -f1)"
[[ -n "$c1" && -n "$first" && "$c1" -lt "$first" ]] && pass "2: c1 PASSed cached before the run's first ticket" || fail "2: c1 line ${c1:-none}, first ticket line ${first:-none}"
check "2: the run's ticket is p1's" "JOIN pre-push p1 " "$ev"
check "2: c2 PASSes cached" "VERDICT c2 PASS-cached" "$ev"
[[ "$ev" != *"BODY c"* ]] && pass "2: no cached part ran" || fail "2: a cached part ran"

# 3. the slot is held across the parts, and names the part that runs
p1h="$(sed -n 's/^BODY p1 held=\([^ ]*\) .*/\1/p' <<<"$ev")"
p3h="$(sed -n 's/^BODY p3 held=\([^ ]*\) .*/\1/p' <<<"$ev")"
[[ "$p1h" == "$T/slots/slot-"* && "$p1h" == "$p3h" ]] && pass "3: p1 and p3 run in the same slot ($p1h)" || fail "3: p1 held=$p1h, p3 held=$p3h"
check "3: p2's slot names p2" "BODY p2 held=$p1h who=" "$ev"
grep -q '^BODY p2 .* pre-push p2 ' <<<"$ev" && pass "3: its .who reads pre-push p2" || fail "3: p2 line: $(grep '^BODY p2' <<<"$ev")"

# 4. freed after the last slot part
check "4: the no-slot tail part runs with no slot of the run" "TAIL run-held=0" "$ev"

# 5. a killed run frees its slot: 1 slot, a run whose part leaves a child
export SPL_GATE_SLOT_DIR="$T/slots5" SPL_GATE_SLOTS=1
_p_k1() { sleep 30 & echo "$!" >"$T/k.child"; touch "$T/k.in"; wait; }
(
  all="k1" parts="k1" mode=fast
  _PP_NAMES=() _PP_STAT=() _PP_SECS=() _PP_FAILED=0 _PP_BASE_WT=""
  _pp_run_parts "$T/tree" nobase "" ""
) >"$T/k.log" 2>&1 &
kpid=$!; pids+=("$kpid")
wait_event 20 has k.in || fail "5: setup: the run never reached its part"
kchild="$(cat "$T/k.child" 2>/dev/null)" kst=""
[[ "$kchild" =~ ^[1-9][0-9]*$ ]] && kst="$(_gs_starttime "$kchild")"
[[ -n "$kst" ]] || fail "5: setup: the part's child is gone before the kill (pid ${kchild:-none})"
kill -9 "$kpid" 2>/dev/null
wait "$kpid" 2>/dev/null
# the waiter notes whether the part's child (same pid, same start time) still
# runs the moment it has the slot. GATE_SLOT_WAITED counts whole $SECONDS, so
# a take of a few ms reads 1 when it crosses a second boundary (SPL-9339, wf 10
# run 51434534785): the bound is W5_MAX, well below the 5 s cap and the 30 s
# child, never an exact 0
W5_MAX=2
out="$(LIB="$LIB" KC="$kchild" KST="$kst" SPL_GATE_SLOT_WAIT_MAX=5 SPL_GATE_SLOT_ON_MAX=refuse bash -c '
  . "$LIB"; gate_slot_acquire after; rc=$?; c=gone; (( rc == 0 )) && [[ "$(_gs_starttime "$KC")" == "$KST" ]] && c=alive
  echo "RC=$rc waited=$GATE_SLOT_WAITED child=$c"; gate_slot_release' 2>&1)"
w5="$(sed -n 's/.*RC=0 waited=\([0-9]*\) .*/\1/p' <<<"$out")"
[[ -n "$w5" ]] && (( w5 <= W5_MAX )) && pass "5: a new waiter gets the slot of the killed run (RC=0, waited ${w5}s <= ${W5_MAX}s)" || fail "5: want RC=0 and waited <= ${W5_MAX}s in: $out"
check "5: the slot is reclaimed from the dead holder, not freed" "reclaimed slot 1 from a dead or released holder" "$out"
check "5: the killed run's child still holds the fd at the handover" "child=alive" "$out"
# a missed poll is an event, not a time: gate_slot_acquire prints its "waits
# (..s so far" line at the first poll that takes no slot
[[ "$out" != *" waits ("* ]] && pass "5: the waiter takes the slot at its first poll" || fail "5: the waiter missed a poll: $out"
kill "$(cat "$T/k.child")" 2>/dev/null
touch "$T/h.go"

# 6 + 7: orc-features and its box lock (check-pre-push-features.func.sh)
FEAT="$PP_ROOT/src/bash/run/check-pre-push-features.func.sh"
export SPL_GATE_SLOT_DIR="$T/slots6" SPL_GATE_SLOTS=1 PRE_PUSH_SLOT_PARTS="p1 orc-features"
_p_orc_features() { _body orc-features; }
# <tag>: the run of p1 orc-features in the background, with the lock code
feat_run() {
  (
    # shellcheck source=../run/check-pre-push-features.func.sh
    . "$FEAT"
    # shellcheck disable=SC2034 # read by _pp_run_parts
    all="p1 orc-features" parts="p1 orc-features" mode=fast
    _PP_NAMES=() _PP_STAT=() _PP_SECS=() _PP_FAILED=0 _PP_BASE_WT=""
    _pp_run_parts "$T/tree" nobase "" ""
    touch "$T/$1.done"
  ) >"$T/$1.log" 2>&1 &
  pids+=("$!")
}
# the lock holder L until $T/l.go appears
# shellcheck source=../run/check-pre-push-features.func.sh
( . "$FEAT"; _ppf_lock_take "$T/tree-l" >/dev/null; touch "$T/l.in"
  while [[ ! -e "$T/l.go" ]]; do sleep 0.1; done; _ppf_lock_drop ) >"$T/l.log" 2>&1 &
pids+=("$!")
wait_event 20 has l.in || fail "6: setup: L never took the lock"
: >"$T/run.events"
feat_run r6
wait_event 20 eval '[[ "$(tickets "$T/slots6/orc-features.q")" -ge 1 ]]' || fail "6: setup: the run never queued for the lock: $(cat "$T/r6.log")"
out="$(LIB="$LIB" SPL_GATE_SLOT_WAIT_MAX=2 SPL_GATE_SLOT_ON_MAX=refuse bash -c '. "$LIB"; gate_slot_acquire probe; echo "RC=$? waited=$GATE_SLOT_WAITED"; gate_slot_release' 2>&1)"
check "6: the run waiting for the lock keeps its slot: a waiter is refused" "RC=3 " "$out"
touch "$T/l.go"
wait_event 30 has r6.done || fail "6: the run never ended: $(cat "$T/r6.log")"
ev="$(cat "$T/run.events")"
check "6: orc-features runs once it has the lock" "VERDICT orc-features PASS " "$ev"
joins="$(grep -c '^JOIN pre-push' <<<"$ev")"
[[ "$joins" == 0 ]] && pass "6: the run never queued for a slot (0 tickets)" || fail "6: the run took $joins slot tickets: $(grep '^JOIN' <<<"$ev" | paste -sd, -)"
p1h="$(sed -n 's/^BODY p1 held=\([^ ]*\) .*/\1/p' <<<"$ev")"
check "6: orc-features runs in p1's slot" "BODY orc-features held=$p1h " "$ev"

# 7: the lock is free; a holder h7 keeps the only slot until the run queued
# and W7 queued behind it
: >"$T/run.events"
holder h7
wait_event 20 has h7.in || fail "7: setup: h7 never got the slot"
feat_run r7
wait_event 20 eval '[[ "$(tickets "$T/slots6")" -ge 1 ]]' || fail "7: setup: the run never queued"
LIB="$LIB" D="$T" SPOOL_AGENT_ID=x-w7 bash -c '
  . "$LIB"; gate_slot_acquire w7; touch "$D/w7.in"; sleep 1; gate_slot_release' >"$T/w7.log" 2>&1 &
pids+=("$!")
wait_event 20 eval '[[ "$(tickets "$T/slots6")" -ge 2 ]]' || fail "7: setup: W7 never queued"
touch "$T/h7.go"
wait_event 60 has r7.done || fail "7: the run never ended: $(cat "$T/r7.log")"
ev="$(cat "$T/run.events")"
joins="$(grep -c '^JOIN ' <<<"$ev")"
[[ "$joins" == 1 ]] && pass "7: p1 + orc-features (lock free) waited once (1 ticket)" || fail "7: the run took $joins tickets: $(grep '^JOIN' <<<"$ev" | paste -sd, -)"
check "7: orc-features PASSes" "VERDICT orc-features PASS " "$ev"

# 8: the lock busy past its wait max while the run holds its slot; parts
# p1 orc-features p2: orc-features is refused, p2 still runs in the run's slot
export SPL_GATE_SLOT_DIR="$T/slots8" PRE_PUSH_SLOT_PARTS="p1 orc-features p2"
: >"$T/run.events"
# shellcheck source=../run/check-pre-push-features.func.sh
( . "$FEAT"; _ppf_lock_take "$T/tree-l8" >/dev/null; touch "$T/l8.in"
  while [[ ! -e "$T/l8.go" ]]; do sleep 0.1; done; _ppf_lock_drop ) >"$T/l8.log" 2>&1 &
pids+=("$!")
wait_event 20 has l8.in || fail "8: setup: L8 never took the lock"
(
  # shellcheck source=../run/check-pre-push-features.func.sh
  . "$FEAT"
  # shellcheck disable=SC2034 # read by _pp_run_parts
  all="p1 orc-features p2" parts="p1 orc-features p2" mode=fast
  _PP_NAMES=() _PP_STAT=() _PP_SECS=() _PP_FAILED=0 _PP_BASE_WT=""
  PRE_PUSH_FEATURES_LOCK_WAIT_MAX=3 _pp_run_parts "$T/tree" nobase "" ""
  touch "$T/r8.done"
) >"$T/r8.log" 2>&1 &
pids+=("$!")
wait_event 20 eval '[[ "$(tickets "$T/slots8/orc-features.q")" -ge 1 ]]' || fail "8: setup: the run never queued for the lock: $(cat "$T/r8.log")"
# W8 queues for the only slot while the run waits for the lock, holds it 3 s;
# it notes whether the run's last part p2 had its verdict when W8 got the slot
LIB="$LIB" D="$T" SPOOL_AGENT_ID=x-w8 bash -c '
  . "$LIB"; gate_slot_acquire w8; grep -q "^VERDICT p2 " "$D/run.events" && touch "$D/w8.after" || touch "$D/w8.before"
  sleep 3; gate_slot_release' >"$T/w8.log" 2>&1 &
pids+=("$!")
wait_event 30 has r8.done || fail "8: the run never ended: $(cat "$T/r8.log")"
wait_event 30 eval 'has w8.after || has w8.before' || fail "8: W8 never got the slot: $(cat "$T/w8.log")"
has w8.after && pass "8: W8 got the slot only after the run's last part" || fail "8: W8 got the slot while the run was still going"
ev="$(cat "$T/run.events")"
check "8: orc-features FAILs SLOT-BUSY on the lock" "VERDICT orc-features SLOT-BUSY " "$ev"
check "8: p2 still runs" "VERDICT p2 PASS " "$ev"
p1h="$(sed -n 's/^BODY p1 held=\([^ ]*\) .*/\1/p' <<<"$ev")"
p2h="$(sed -n 's/^BODY p2 held=\([^ ]*\) .*/\1/p' <<<"$ev")"
[[ "$p1h" == "$T/slots8/slot-"* && "$p1h" == "$p2h" ]] && pass "8: p1 and p2 run in the same slot ($p1h)" || fail "8: p1 held=$p1h, p2 held=$p2h"
joins="$(grep -c '^JOIN pre-push' <<<"$ev")"
[[ "$joins" == 0 ]] && pass "8: the run never queued for a slot again (0 tickets)" || fail "8: the run took $joins slot tickets: $(grep '^JOIN' <<<"$ev" | paste -sd, -)"
touch "$T/l8.go"

[[ "$fails" -eq 0 ]] || { echo "check-pre-push-slot-hold: $fails failure(s)"; exit 1; }
echo "check-pre-push-slot-hold: all passed"
