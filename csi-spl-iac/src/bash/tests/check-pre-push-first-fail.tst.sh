#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9449 -- a gate run frees its gate slot at its first part with a
#          NEW failure and starts no further slot part (owner HUM-10, msg
#          2764b70c). Before it the run kept its slot to its last slot part.
#   Fake 2-slot box (its own slot dir), one slot held all along; the run takes
#   the other. Parts: s1 s2 s3 c1 take a slot, n1 n2 do not.
#   1. s1 FAILs while W waits: s2 does not start, n1 (no slot part) still
#      runs and sees W in the slot before the run ends
#   2. s2 reads NOT-RUN in the log and NRUN in the summary, both naming s1,
#      and PRE_PUSH_NOT_RUN names it; the run counts 1 failure; a cached
#      slot part still reads PASS-cached
#   3. s2 is not in the green cache, and runs on the next gate run
#   4. a pre-existing failure stops nothing: s2 runs in the slot s1 had
#   5. a refused slot (SLOT-BUSY) stops nothing: the next slot part is
#      refused too, as before, not NOT-RUN
#   6. a FAIL of a part with no slot stops the slot parts: none is taken
#   7. a slot part that needs no slot (slot=skip-p50) still runs after a FAIL
#   8. a refusal, then a FAIL: the later slot part is NOT-RUN
#   RED CONTROL: PP_ROOT=<csi-spl-iac of origin/master 1e8031883> fails 1, 2,
#   3, 6 and 8; 4, 5 and 7 are controls and pass on both.
#------------------------------------------------------------------------------
# test-timeout: 120
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
unset SPL_GATE_SLOT_HELD GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_ON_MAX SPL_GATE_SLOT_PRIO PRE_PUSH_NO_CACHE
unset PRE_PUSH_SLOT_ON_MAX PRE_PUSH_PART_TIMEOUT PRE_PUSH_BUDGET_CNF
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
source "$APP_ROOT/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
PP_ROOT="${PP_ROOT:-$PROJ_ROOT}"
fails=0
pids=()
tmp_dir
trap 'kill "${pids[@]}" 2>/dev/null; rm -rf "$T"' EXIT
export SPL_GATE_SLOT_DIR="$T/slots" SPL_GATE_SLOT_POLL=0.1 SPL_GATE_SLOTS=2 SPL_GATE_SLOT_WAIT_MAX=30
export SPL_GATE_SLOT_LAND_RESERVE=0 PRE_PUSH_LANE_SHARES=off PRE_PUSH_RUN_BUDGET=0 PRE_PUSH_LINT=0 SPOOL_TEST=1
export PRE_PUSH_SLOT_PARTS="s1 s2 s3 c1" PRE_PUSH_SLOT_SKIP_P50=0 PRE_PUSH_PIDFILE="$T/pp.pid"
has() { [[ -e "$T/$1" ]]; }
check() { [[ "$3" == *"$2"* ]] && pass "$1" || fail "$1 -- want '$2' in: $3"; }
lacks() { [[ "$3" != *"$2"* ]] && pass "$1" || fail "$1 -- '$2' is in: $3"; }
tickets() { local f n=0; for f in "$T"/slots/q-[0-9]*; do [[ -e "$f" ]] && n=$((n + 1)); done; echo "$n"; }

do_log() { echo "LOG $*"; }
# shellcheck source=../run/check-pre-push.func.sh
. "$PP_ROOT/src/bash/run/check-pre-push.func.sh"
LIB="$PP_ROOT/lib/bash/funcs/gate-slot.func.sh"
# shellcheck source=../../../lib/bash/funcs/gate-slot.func.sh
. "$LIB"
# the parts are stubs; the green cache is the real one, on a file of this test
_pp_key() { echo "key-$2"; }
_pp_missing_tools() { :; }; _pp_paths() { echo x; }; _pp_carry_on() { return 1; }
_pp_baseline_reap() { :; }; _pp_baseline_cleanup() { :; }; _pp_busy_mark() { :; }
_pp_baseline_tree() { [[ -n "${BASE_RED:-}" ]] && _PP_BASE_WT="$T/base"; }
_pp_label() { echo "part $1"; }; _pp_fn() { echo "_p_$1"; }
_PP_LOG="$T/pre-push.log" _PP_CACHE="$T/green" _PP_TOP="$T/tree" _PP_HEAD=deadbeef _PP_TIER=fast
mkdir -p "$T/tree" "$T/base"

body() { echo "BODY $1 held=${SPL_GATE_SLOT_HELD:-none}" >>"$T/events"; }
# s1 fails when $S1 is red: on the tree and on any base; in case 1 only once W waits
_p_s1() {
  body s1
  [[ -n "${WAIT_W:-}" ]] && { wait_event 20 eval '[[ "$(tickets)" -ge 1 ]]' || echo "W never queued" >>"$T/events"; }
  [[ -z "${S1_RED:-}" ]] || { echo "FAILED: planted.tst.sh"; return 1; }
}
_p_s2() { body s2; }; _p_s3() { body s3; }; _p_c1() { body c1; }
_p_n1() { body n1; [[ -z "${WAIT_W:-}" ]] || { wait_event 5 has w.in && echo "N1 W has the slot" >>"$T/events"; }; return 0; }
_p_n2() { body n2; [[ -z "${N2_RED:-}" ]] || { echo "FAILED: planted.tst.sh"; return 1; }; }

# gate <parts>: one gate run in this shell's child; $ev events, $out output, $log its PART lines
gate() {
  : >"$T/events"; : >"$_PP_LOG.new"
  local keep="$_PP_LOG"
  # shellcheck disable=SC2034 # read by _pp_run_parts
  out="$( _PP_LOG="$keep.new"; [[ -z "${P50_LOG:-}" ]] || cp "$P50_LOG" "$_PP_LOG"
    all="$1" parts="$1" mode=fast; _PP_NAMES=() _PP_STAT=() _PP_SECS=() _PP_FAILED=0 _PP_PREEXIST=0 _PP_BASE_WT=""
    _pp_run_parts "$T/tree" nobase "" "" 2>&1; echo "RESULT failed=$_PP_FAILED preexist=$_PP_PREEXIST"; echo "RUN-END" >>"$T/events" )"
  ev="$(cat "$T/events")"; log="$(sed 's/^[^ ]* [^ ]* //' "$keep.new")"
}
holder() {  # <name>: holds one slot until $T/<name>.go
  LIB="$LIB" D="$T" N="$1" SPOOL_AGENT_ID="x-$1" bash -c '
    . "$LIB"; gate_slot_acquire "$N"; touch "$D/$N.in"
    while [[ ! -e "$D/$N.go" ]]; do sleep 0.1; done; gate_slot_release; touch "$D/$N.out"' >"$T/$1.log" 2>&1 &
  pids+=("$!")
}
holder h
wait_event 20 has h.in || fail "setup: h never got a slot"

# 1 + 2: W queues once the run holds the last slot
( wait_event 20 grep -q '^BODY s1 ' "$T/events" 2>/dev/null
  LIB="$LIB" D="$T" SPOOL_AGENT_ID=x-w exec bash -c '
    . "$LIB"; gate_slot_acquire w; touch "$D/w.in"; while [[ ! -e "$D/w.go" ]]; do sleep 0.1; done; gate_slot_release; touch "$D/w.out"' ) >"$T/w.log" 2>&1 &
pids+=("$!")
echo key-c1 >"$_PP_CACHE"
S1_RED=1 WAIT_W=1 gate "s1 c1 n1 s2"
check "1: s1 ran in a slot of the box" "BODY s1 held=$T/slots/slot-" "$ev"
lacks "1: s2 does not start after s1's FAIL" "BODY s2" "$ev"
check "1: n1, a part with no slot, still runs, with no slot of the run" "BODY n1 held=none" "$ev"
check "1: W has the slot while the run goes on" "N1 W has the slot" "$ev"
check "2: the log says s2 did not run and why" "PART s2 NOT-RUN 0s" "$log"
check "2: the log names the failed part" "stopped-after-FAIL=s1" "$log"
check "2: the summary line" "  NRUN     0s  part s2 (NOT RUN: stopped after FAIL s1)" "$out"
check "2: the machine-readable line" "PRE_PUSH_NOT_RUN parts=s2 after=s1" "$out"
check "2: the run stays a FAIL of 1 part" "RESULT failed=1 " "$out"
check "2: a cached slot part keeps its green" "PART c1 PASS-cached" "$log"
check "2: n1 PASSes" "PART n1 PASS " "$log"
touch "$T/w.go"
wait_event 20 has w.out || fail "2: W never gave its slot back: $(cat "$T/w.log")"

# 3: the next run, s1 fixed
grep -qx key-s2 "$_PP_CACHE" && fail "3: s2 is in the green cache though it never ran" || pass "3: the left-out s2 is not in the green cache"
gate "s1 c1 n1 s2"
check "3: s2 runs on the next gate run" "BODY s2 held=$T/slots/slot-" "$ev"
check "3: and PASSes" "PART s2 PASS " "$log"
check "3: that run is green" "RESULT failed=0 " "$out"

# 4: the same failure on the base: a WARN, nothing stops
: >"$_PP_CACHE"
S1_RED=1 BASE_RED=1 gate "s1 n1 s2"
check "4: s1 is pre-existing" "PART s1 WARN-pre-existing" "$log"
s1h="$(sed -n 's/^BODY s1 held=//p' <<<"$ev" | sed -n 1p)"
check "4: s2 runs in s1's slot" "BODY s2 held=$s1h" "$ev"
check "4: no failure counted" "RESULT failed=0 preexist=1" "$out"
lacks "4: nothing is left out" "NOT-RUN" "$log"

# 5: no slot free: s1 and s2 are refused as before
: >"$_PP_CACHE"
holder x
wait_event 20 has x.in || fail "5: setup: x never got a slot"
SPL_GATE_SLOT_WAIT_MAX=1 gate "s1 s2 n1"
check "5: s1 is SLOT-BUSY" "PART s1 SLOT-BUSY" "$log"
check "5: s2 is SLOT-BUSY too, not NOT-RUN" "PART s2 SLOT-BUSY" "$log"
check "5: both count" "RESULT failed=2 " "$out"

# 6 + 8: both slots still held, so a slot part that starts would be refused
N2_RED=1 SPL_GATE_SLOT_WAIT_MAX=1 gate "n2 s1 s2"
check "6: a FAIL with no slot leaves s1 out" "PART s1 NOT-RUN" "$log"
check "6: and s2" "PART s2 NOT-RUN" "$log"
check "6: both are named" "PRE_PUSH_NOT_RUN parts=s1,s2 after=n2" "$out"
N2_RED=1 SPL_GATE_SLOT_WAIT_MAX=1 gate "s1 n2 s2"
check "8: s1 is refused" "PART s1 SLOT-BUSY" "$log"
check "8: s2, after n2's FAIL, is left out" "PART s2 NOT-RUN" "$log"
check "8: n2 is the part named" "PRE_PUSH_NOT_RUN parts=s2 after=n2" "$out"
touch "$T/x.go"
wait_event 20 has x.out || fail "7: setup: x never gave its slot back"

# 7: s3's own p50 is 1 s: it takes no slot, so it still runs after s1's FAIL
for i in 1 2 3 4 5; do echo "2026-12-25T00:00:0${i}Z x PART s3 PASS 1s tree=x HEAD=x tier=fast"; done >"$T/p50.log"
S1_RED=1 PRE_PUSH_SLOT_SKIP_P50=30 P50_LOG="$T/p50.log" gate "s1 s3"
check "7: s3 (p50 under the limit) runs after the FAIL" "BODY s3 held=" "$ev"
check "7: and PASSes" "PART s3 PASS " "$(grep -F " tree=$T/tree " <<<"$log")"  # any seconds; the planted p50 rows say tree=x
touch "$T/h.go"

[[ "$fails" -eq 0 ]] || { echo "check-pre-push-first-fail: $fails failure(s)"; exit 1; }
echo "check-pre-push-first-fail: all passed"
