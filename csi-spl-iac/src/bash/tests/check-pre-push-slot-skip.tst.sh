#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7705 -- a short pre-push part takes no gate slot: a slot part
#          whose p50 run time in the box user's gate log is under cnf
#          env.prepush.slot_skip.p50_s runs at once, the long ones still wait.
#          Measured before it on one box (2026-12-01..12-11): iac-cross ran
#          p50 5 s (n=1275) and waited 439970 s for a slot in all.
#   1. the only slot is held, the part's last runs took 5 s: it runs at once,
#      PASSes, and its PART line carries slot=skip-p50 and no slot-wait=
#   2. a suite the skipped part starts takes no slot either (the iac-cross
#      part runs the iac run-all-tests.sh): its gate_slot_acquire returns at
#      once; after the part SPL_GATE_SLOT_HELD is unset again
#   3. CONTROL: a long part (p50 500 s) still waits, and is SLOT-BUSY at the cap
#   4. CONTROL: fewer than min_n recorded runs: it waits
#   5. CONTROL: PRE_PUSH_SLOT_SKIP_P50=0 turns it off: the short part waits
#   6. only the last last_n runs count: 60 old 500 s runs, then 50 of 5 s
#   7. the cnf: the skip note names the 30 s of env.prepush.slot_skip.p50_s
#   8. only PASS lines count (R7 a-827 W1): 10 FAIL 0 s lines (a missing
#      tool) beside 6 PASS 500 s ones do not make a heavy part short
#   9. only this run's tier counts (W2): 10 fast PASS 5 s lines do not let a
#      full-tier run skip; the same part on the fast tier does skip
#  10. the skip marker ends at the part's own suite (N2): a heavy run that
#      suite starts in turn queues (refused at the cap, rc 3)
#   RED CONTROL: against the gate before SPL-7705 (PP_ROOT=<a tree of
#   97be1e0b56's csi-spl-iac + csi-spl-cnf>) cases 1, 2, 6, 7, 9b and 10
#   FAIL; 3, 4, 5, 8 and 9a are controls and pass on both. Against
#   8e90decfba (before the R7 fixes) 8, 9a and 10 FAIL.
#------------------------------------------------------------------------------
# test-timeout: 120
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
unset SPL_GATE_SLOT_HELD SPL_GATE_SLOTS GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_WAIT_MAX SPL_GATE_SLOT_ON_MAX
unset PRE_PUSH_RUN_BUDGET PRE_PUSH_SLOT_ON_MAX PRE_PUSH_PART_TIMEOUT PRE_PUSH_BUDGET_CNF PRE_PUSH_SLOT_SKIP_P50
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
trap 'kill "${pids[@]}" 2>/dev/null; rm -rf "$T"' EXIT
export SPL_GATE_SLOT_DIR="$T/slots" SPL_GATE_SLOT_POLL=0.1 SPL_GATE_SLOTS=1 SPL_GATE_SLOT_WAIT_MAX=2
has() { [[ -e "$T/$1" ]]; }
check() { [[ "$3" == *"$2"* ]] && pass "$1" || fail "$1 -- want '$2' in: $3"; }

do_log() { echo "LOG $*"; }
# shellcheck source=../run/check-pre-push.func.sh
. "$FUNC"
# shellcheck source=../../../lib/bash/funcs/gate-slot.func.sh
. "$LIB"
# _pp_run with a <part> reads the cache and the tools: keep them out of the way
_pp_cache_has() { return 1; }; _pp_cache_add() { :; }
_pp_missing_tools() { :; }; _pp_key() { echo k; }; _pp_paths() { echo x; }
_pp_baseline_tree() { return 1; }
eval "$(declare -f _pp_verdict | sed '1s/^_pp_verdict/_pp_verdict_real/')"
_pp_verdict() { echo "VERDICT $*"; _pp_verdict_real "$@"; }
_PP_LOG="$T/pre-push.log" _PP_TOP="$T/tree" _PP_HEAD=deadbeef
export PRE_PUSH_SLOT_PARTS="short long few short6 failfast tiered"
_PP_TIER=fast

# <part> <secs> <count> [<verdict> [<tier>]]: that many recorded runs of the
# part in the gate log
plant() {
  local i
  for ((i = 0; i < $3; i++)); do
    echo "2026-12-11T00:00:00Z x-test PART $1 ${4:-PASS} $2s tree=$T/tree HEAD=cafe tier=${5:-fast}${4:+ missing-tool=pnpm}" >>"$_PP_LOG"
  done
}
# the part body: a suite it starts asks for a slot the way run-all-tests.sh does
_inner() {
  echo "INNER-HELD=${SPL_GATE_SLOT_HELD:-}"
  # in ms (SPL-8104): $SECONDS read a skip that crossed a second boundary as 1
  local t0; t0="$(ms)"
  gate_slot_acquire "inner suite"
  echo "INNER-MS=$(($(ms) - t0)) INNER-FD=${GATE_SLOT_FD:-}"
  # a heavy run the suite starts in turn: it must queue (refused at the cap)
  local n0; n0="$(ms)"
  LIB="$LIB" SPL_GATE_SLOT_WAIT_MAX=1 SPL_GATE_SLOT_ON_MAX=refuse bash -c \
    '. "$LIB"; gate_slot_acquire nested >/dev/null; echo "NESTED-RC=$?"'
  echo "NESTED-MS=$(($(ms) - n0))"
  gate_slot_release
  touch "$T/ran.$1"
}
_p_short() { _inner short; }; _p_long() { _inner long; }; _p_few() { _inner few; }
_p_off() { _inner off; }; _p_short6() { _inner short6; }
_p_failfast() { _inner failfast; }; _p_tiered() { _inner tiered; }

# run <label> <fn> <part> -> its log, then "RESULT <failed>|<stat>|<ms>" and
# the slot marker left behind
run() {
  local -a _PP_NAMES=() _PP_STAT=() _PP_SECS=(); local _PP_FAILED=0 _PP_BASE_WT="" t0; t0="$(ms)"
  _pp_run "$1" "$2" "$T/tree" nobase "$3" 2>&1
  echo "RESULT $_PP_FAILED|${_PP_STAT[0]:-}|$(($(ms) - t0))"
  echo "AFTER-HELD=${SPL_GATE_SLOT_HELD:-}"
}
# wall clock in ms: $SECONDS is whole seconds, too coarse for a 2 s bound
ms() { local t="${EPOCHREALTIME/[.,]/}"; echo "${t:0:-3}"; }
# the part's own ms, without the nested refusal its suite waits out on purpose
own_ms() {
  local all nested
  all="$(sed -n 's/^RESULT .*|//p' <<<"$1")"
  nested="$(sed -n 's/^NESTED-MS=//p' <<<"$1")"
  echo "$((${all:-99999} - ${nested:-0}))"
}
mkdir -p "$T/tree"
plant short 5 10
plant long 500 10
plant few 5 4
plant short6 500 60
plant short6 5 50
plant failfast 500 6
plant failfast 0 10 FAIL
plant tiered 5 10

# a holder of the only slot until $T/h.go appears
LIB="$LIB" D="$T" SPOOL_AGENT_ID=x-holder bash -c '
  . "$LIB"; gate_slot_acquire holder; touch "$D/h.in"
  while [[ ! -e "$D/h.go" ]]; do sleep 0.1; done; gate_slot_release' >"$T/holder.log" 2>&1 &
pids+=("$!")
wait_event 20 has h.in || fail "setup: the holder never got the slot"

# 1 + 2 + 7: the short part
out="$(_PP_T0="$SECONDS" _PP_WAIT_SUM=0 _PP_SLOT_REFUSED="" run short _p_short short)"
[[ -e "$T/ran.short" ]] && pass "1: the short part ran with the only slot held" || fail "1: it did not run: $out"
check "1: it PASSes" "RESULT 0|PASS" "$out"
# a queued acquire waits out SPL_GATE_SLOT_WAIT_MAX=2 s, counted in whole $SECONDS:
# always over 1000 ms (1309 ms seen, SPL-8104), so 1500 ms passed one; the
# skipped part runs its body in-process: ~100 ms (88..134 ms seen, SPL-8133)
s1="$(own_ms "$out")"
[[ "$s1" -lt 1000 ]] && pass "1: at once (${s1}ms), it never queued" || fail "1: took ${s1}ms (queued for the slot)"
l1="$(grep ' PART short PASS ' "$T/pre-push.log" | grep -v 'HEAD=cafe')"
[[ "$l1" == *"slot=skip-p50"* ]] && pass "1: its PART line carries slot=skip-p50" || fail "1: PART line: ${l1:-<none>}"
[[ -n "$l1" && "$l1" != *slot-wait=* ]] && pass "1: and no slot-wait=" || fail "1: slot-wait= in: ${l1:-<none>}"
check "2: the suite it starts sees the skip marker" "INNER-HELD=skip" "$out"
check "2: and takes no slot" "INNER-FD=
" "$out"
# a queued acquire waits out SPL_GATE_SLOT_WAIT_MAX=2 s, counted in whole $SECONDS:
# always over 1000 ms (1767 ms seen); the skip returns in-process: under 1000 ms
w2="$(sed -n 's/^INNER-MS=\([0-9]*\) .*/\1/p' <<<"$out")"
[[ -n "$w2" && "$w2" -lt 1000 ]] && pass "2: at once (${w2}ms), it never queued" || fail "2: its acquire took ${w2:-<none>}ms (queued for the slot)"
check "2: the marker is gone after the part" "AFTER-HELD=
" "$out
"
check "7: the note names the cnf's 30 s" "under 30s (cnf env.prepush.slot_skip.p50_s)" "$out"

# 3. CONTROL: the long part still waits for its slot
out="$(_PP_T0="$SECONDS" _PP_WAIT_SUM=0 _PP_SLOT_REFUSED="" run long _p_long long)"
[[ ! -e "$T/ran.long" ]] && pass "3: CONTROL the long part did not run without its slot" || fail "3: it ran: $out"
check "3: CONTROL it is SLOT-BUSY at the cap" "VERDICT long SLOT-BUSY" "$out"

# 4. CONTROL: too few recorded runs
out="$(_PP_T0="$SECONDS" _PP_WAIT_SUM=0 _PP_SLOT_REFUSED="" run few _p_few few)"
[[ ! -e "$T/ran.few" ]] && pass "4: CONTROL 4 runs < min_n 5: it waits" || fail "4: it ran: $out"

# 5. CONTROL: switched off
out="$(_PP_T0="$SECONDS" _PP_WAIT_SUM=0 _PP_SLOT_REFUSED="" PRE_PUSH_SLOT_SKIP_P50=0 run short _p_off short)"
[[ ! -e "$T/ran.off" ]] && pass "5: CONTROL PRE_PUSH_SLOT_SKIP_P50=0: the short part waits" || fail "5: it ran: $out"
check "5: CONTROL SLOT-BUSY" "VERDICT short SLOT-BUSY" "$out"

# 6. the window: only the last last_n (50) runs count
out="$(_PP_T0="$SECONDS" _PP_WAIT_SUM=0 _PP_SLOT_REFUSED="" run short6 _p_short6 short6)"
[[ -e "$T/ran.short6" ]] && pass "6: the last 50 runs (5 s) decide, not the 60 old ones" || fail "6: it did not run: $out"
check "6: over its last 50 runs" "over its last 50 runs" "$out"

# 10. the marker ends at the part's own suite
out="$(_PP_T0="$SECONDS" _PP_WAIT_SUM=0 _PP_SLOT_REFUSED="" run short _p_short short)"
check "10: a heavy run the skipped part's suite starts queues (refused, rc 3)" "NESTED-RC=3" "$out"

# 8. CONTROL-ish: FAIL lines do not count
rm -f "$T/ran.failfast"
out="$(_PP_T0="$SECONDS" _PP_WAIT_SUM=0 _PP_SLOT_REFUSED="" run failfast _p_failfast failfast)"
[[ ! -e "$T/ran.failfast" ]] && pass "8: 10 FAIL 0s lines do not make a heavy part short: it waits" || fail "8: it skipped the slot: $out"

# 9. the tier: 10 fast PASS 5 s lines
out="$(_PP_T0="$SECONDS" _PP_WAIT_SUM=0 _PP_SLOT_REFUSED="" _PP_TIER=full run tiered _p_tiered tiered)"
[[ ! -e "$T/ran.tiered" ]] && pass "9a: a full-tier run does not skip on fast-tier history" || fail "9a: it skipped: $out"
out="$(_PP_T0="$SECONDS" _PP_WAIT_SUM=0 _PP_SLOT_REFUSED="" run tiered _p_tiered tiered)"
[[ -e "$T/ran.tiered" ]] && pass "9b: the fast-tier run of the same part skips" || fail "9b: it did not run: $out"
touch "$T/h.go"

[[ "$fails" -eq 0 ]] || { echo "check-pre-push-slot-skip: $fails failure(s)"; exit 1; }
echo "check-pre-push-slot-skip: all passed"
