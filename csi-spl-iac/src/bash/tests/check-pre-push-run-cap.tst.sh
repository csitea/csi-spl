#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7428 -- a pre-push part never runs without its gate slot, and a
#          whole gate run has a time budget.
#          Measured before it on one box (2026-12-07..12-10, n=1154 heavy
#          parts): 3 or more heavy parts ran at once in 4.1 h, and 95% of that
#          time held a part that had waited SPL_GATE_SLOT_WAIT_MAX (3600 s)
#          and then ran WITHOUT a slot; a load-scaled orc full part alone
#          could run 13830 s.
#   1. the only slot is held: a slot part that waits past the cap is not
#      run, FAILs with verdict SLOT-BUSY (named in the log as not your
#      break), and is never cached
#   2. the next slot part of the same run is refused at once, no second wait
#   3. CONTROL: PRE_PUSH_SLOT_ON_MAX=run keeps the old unslotted run
#   4. a run budget of 2 s cuts a part whose own budget is 60 s: the part is
#      killed at ~2 s and the TIMED OUT note names the run budget. The clock
#      the budget is read on stands still (SPL-9822: a second that passed
#      before the part started rightly cut it at 1 s, and the test was red on
#      a busy box); 0, 1 and 2 s already spent leave 2 s, 1 s and no run
#   5. a run that spent its budget starts no part: verdict RUN-BUDGET
#   6. queue waits do not count against the run budget
#   7. CONTROL: PRE_PUSH_RUN_BUDGET=0 = no run budget, the part runs whole
#   9. the real _pp_verdict log (R7 W2): the SLOT-BUSY line carries ONE
#      slot-wait=, and a SKIP-untouched line after it carries none; the
#      second refused part's note says an earlier part got no slot, not
#      "after 0s"
#  10. a spent run budget refuses BEFORE the slot queue (R7 W3): with the
#      slot held it is RUN-BUDGET at once, never a wait then SLOT-BUSY
#   8. the cnf: env.prepush.run_budget_s reads fast 5400 and full 10800; a
#      yaml without the key reads 0 (no run budget); a part called with no
#      gate run around it (_PP_T0 unset, the part tests) has none either
#   RED CONTROL: run against the gate before SPL-7428 (PP_ROOT=<a tree of
#   origin/master's csi-spl-iac>), cases 1, 2, 4, 5 and the 3 cnf reads of 8
#   FAIL (17 checks, f36ae60246); 3, 6 and 7 are controls and pass on both.
#   Against d657b9972c (before the R7 fixes) cases 9 and 10 FAIL (6 checks).
#------------------------------------------------------------------------------
# test-timeout: 120
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
unset SPL_GATE_SLOT_HELD SPL_GATE_SLOTS GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_WAIT_MAX SPL_GATE_SLOT_ON_MAX
unset PRE_PUSH_RUN_BUDGET PRE_PUSH_SLOT_ON_MAX PRE_PUSH_PART_TIMEOUT PRE_PUSH_BUDGET_CNF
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
export SPL_GATE_SLOT_DIR="$T/slots" SPL_GATE_SLOT_POLL=0.1 SPL_GATE_SLOTS=1
has() { [[ -e "$T/$1" ]]; }
check() { [[ "$3" == *"$2"* ]] && pass "$1" || fail "$1 -- want '$2' in: $3"; }

do_log() { echo "LOG $*"; }
# shellcheck source=../run/check-pre-push.func.sh
. "$FUNC"
# _pp_run with a <part> reads the cache and the tools: keep them out of the way
_pp_cache_has() { return 1; }; _pp_cache_add() { echo "CACHED $*" >>"$T/cache"; }
_pp_missing_tools() { :; }; _pp_key() { echo k; }; _pp_paths() { echo x; }
_pp_baseline_tree() { return 1; }
eval "$(declare -f _pp_verdict | sed '1s/^_pp_verdict/_pp_verdict_real/')"
_pp_verdict() { echo "VERDICT $*"; _pp_verdict_real "$@"; }
_PP_LOG="$T/pre-push.log" _PP_TOP="$T/tree" _PP_HEAD=deadbeef
export PRE_PUSH_SLOT_PARTS="stub stub2"
_PP_TIER=fast

_mark() { touch "$T/ran.$1"; }
_pm1() { _mark 1; }; _pm2() { _mark 2; }; _pm3() { _mark 3; }
_pm5() { _mark 5; }; _pm6() { _mark 6; }
_slow() { timeout -k 1 "$(_pp_budget _slow)" sleep 30 && _mark "4.$e"; }
_nap() { sleep 1; _mark 7; }

# run <label> <fn> <part> -> its log, then "RESULT <failed>|<stat>"
run() {
  local -a _PP_NAMES=() _PP_STAT=() _PP_SECS=(); local _PP_FAILED=0 _PP_BASE_WT=""
  _pp_run "$1" "$2" "$T/tree" nobase "$3" 2>&1
  echo "RESULT $_PP_FAILED|${_PP_STAT[0]:-}"
}
mkdir -p "$T/tree"

# a holder of the only slot until $T/h.go appears
LIB="$LIB" D="$T" SPOOL_AGENT_ID=x-holder bash -c '
  . "$LIB"; gate_slot_acquire holder; touch "$D/h.in"
  while [[ ! -e "$D/h.go" ]]; do sleep 0.1; done; gate_slot_release' >"$T/holder.log" 2>&1 &
pids+=("$!")
wait_event 20 has h.in || fail "setup: the holder never got the slot"

# 1 + 2: one gate run, two slot parts, the slot never frees
out="$(
  _PP_T0="$SECONDS" _PP_WAIT_SUM=0 _PP_SLOT_REFUSED=""
  export SPL_GATE_SLOT_WAIT_MAX=2  # read by gate_slot_acquire
  run stub _pm1 stub
  _pp_verdict untouched SKIP-untouched 0 >/dev/null  # an untouched part after the refusal
  run stub2 _pm2 stub2
)"
p1="$(sed -n '1,/^RESULT/p' <<<"$out")"; p2="$(sed -n '/^RESULT/,$p' <<<"$out" | sed 1d)"
[[ ! -e "$T/ran.1" ]] && pass "1: the part was not run without its slot" || fail "1: the part ran without its slot: $p1"
check "1: it FAILs" "RESULT 1|FAIL" "$p1"
check "1: verdict SLOT-BUSY" "VERDICT stub SLOT-BUSY 0" "$p1"
check "1: the log says box load, not your break" "box load, not your break" "$p1"
[[ ! -e "$T/cache" ]] && pass "1: nothing cached" || fail "1: cached: $(cat "$T/cache")"
[[ ! -e "$T/ran.2" ]] && pass "2: the next slot part was not run" || fail "2: it ran: $p2"
check "2: refused too" "VERDICT stub2 SLOT-BUSY" "$p2"
# a part that joins the slot queue prints a "gate-slot:" line, one refused at once none
[[ "$p1" == *"gate-slot:"* && "$p2" != *"gate-slot:"* ]] && pass "2: refused at once, no second wait" || fail "2: it queued again: $p2"
check "9: the second refusal names the earlier part" "an earlier part of this run got no gate slot" "$p2"
[[ "$p2" != *"after 0s"* ]] && pass "9: no 'after 0s' note" || fail "9: 'after 0s' in: $p2"
l1="$(grep ' PART stub SLOT-BUSY ' "$T/pre-push.log")"
n1="$(grep -o 'slot-wait=' <<<"$l1" | wc -l)"
[[ "$n1" -eq 1 ]] && pass "9: one slot-wait= on the SLOT-BUSY line" || fail "9: $n1 slot-wait= in: $l1"
lu="$(grep ' PART untouched SKIP-untouched ' "$T/pre-push.log")"
[[ -n "$lu" && "$lu" != *slot-wait=* ]] && pass "9: no slot-wait= leaks onto SKIP-untouched" || fail "9: leaked: ${lu:-<no line>}"

# 10. a spent run budget, the slot still held: refused at once, no queue
out="$(_PP_T0=$((SECONDS - 10)) _PP_SLOT_REFUSED="" PRE_PUSH_RUN_BUDGET=5 SPL_GATE_SLOT_WAIT_MAX=3 run stub _pm5 stub)"
check "10: verdict RUN-BUDGET, not SLOT-BUSY" "VERDICT stub RUN-BUDGET 0 run-budget=5s" "$out"
[[ "$out" != *"gate-slot:"* ]] && pass "10: refused, it never queued" || fail "10: it queued for the slot: $out"
[[ ! -e "$T/ran.5" ]] && pass "10: not run" || fail "10: it ran: $out"

# 3. CONTROL: the old behaviour on request
out="$(_PP_T0="$SECONDS" SPL_GATE_SLOT_WAIT_MAX=1 PRE_PUSH_SLOT_ON_MAX=run run stub _pm3 stub)"
[[ -e "$T/ran.3" ]] && pass "3: CONTROL PRE_PUSH_SLOT_ON_MAX=run still runs it unslotted" || fail "3: control did not run: $out"
touch "$T/h.go"

# 4. the run budget cuts a part's own budget
# spent <s>: the slow part with <s> of the 2 s run budget gone. SECONDS loses its
# clock when it is unset: here it is a plain number that stands still.
spent() ( unset SECONDS; SECONDS=1000
  _PP_T0=$((SECONDS - $1)) PRE_PUSH_RUN_BUDGET=2 PRE_PUSH_PART_TIMEOUT=60 run slow _slow "" )
for e in 0 1; do
  out="$(spent "$e")"; left=$((2 - e))
  check "4: ${e}s spent: the part times out" "RESULT 1|FAIL" "$out"
  check "4: ${e}s spent: at the run budget's ${left}s left, not its own 60 s" "TIMED OUT after ${left}s (the run budget's ${left}s left of 2s" "$out"
  check "4: ${e}s spent: the note names the run budget" "PRE_PUSH_RUN_BUDGET" "$out"
  [[ ! -e "$T/ran.4.$e" ]] && pass "4: ${e}s spent: killed before its end" || fail "4: ${e}s spent: it ran to its end"
done
out="$(spent 2)"
check "4: 2s spent: the part is refused" "RUN-BUDGET slow" "$out"
[[ "$out" != *"==> slow"* ]] && pass "4: 2s spent: it never started" || fail "4: 2s spent: it started: $out"

# 5. a spent run budget starts no part
out="$(_PP_T0=$((SECONDS - 10)) PRE_PUSH_RUN_BUDGET=5 run stub _pm5 stub)"
[[ ! -e "$T/ran.5" ]] && pass "5: a spent run budget starts no part" || fail "5: it ran: $out"
check "5: verdict RUN-BUDGET" "VERDICT stub RUN-BUDGET 0 run-budget=5s" "$out"

# 6. queue waits are not part time: 1000 s since the start, 999 of them queued
# (499 s left, so a slow start does not spend it)
out="$(_PP_T0=$((SECONDS - 1000)) _PP_WAIT_SUM=999 PRE_PUSH_RUN_BUDGET=500 run stub _pm6 stub)"
[[ -e "$T/ran.6" ]] && pass "6: queue waits do not spend the run budget" || fail "6: not run: $out"

# 7. CONTROL: no run budget
out="$(_PP_T0=$((SECONDS - 100000)) PRE_PUSH_RUN_BUDGET=0 PRE_PUSH_PART_TIMEOUT=60 run nap _nap "")"
[[ -e "$T/ran.7" ]] && pass "7: CONTROL PRE_PUSH_RUN_BUDGET=0 runs the part whole" || fail "7: $out"

# 8. the cnf rows, and no budget outside a gate run
check "8: cnf run budget, fast" "5400" "$(unset _PP_BUDGETS_LOADED; _pp_run_budget)"
check "8: cnf run budget, full" "10800" "$(unset _PP_BUDGETS_LOADED _pp_rb_fast; _PP_TIER=full _pp_run_budget)"
printf 'env:\n  prepush:\n    part_budget_s:\n      default: 7\n' >"$T/nokey.yaml"
check "8: no run_budget_s key = 0" "0" "$(unset _PP_BUDGETS_LOADED _pp_rb_fast _pp_rb_full; PRE_PUSH_BUDGET_CNF="$T/nokey.yaml" _pp_run_budget)"
[[ -z "$(unset _PP_T0; _pp_run_left)" ]] && pass "8: no run budget outside a gate run" || fail "8: _pp_run_left without _PP_T0: $(unset _PP_T0; _pp_run_left)"

[[ "$fails" -eq 0 ]] || { echo "check-pre-push-run-cap: $fails failure(s)"; exit 1; }
echo "check-pre-push-run-cap: all passed"
