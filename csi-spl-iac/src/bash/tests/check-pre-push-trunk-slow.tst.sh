#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a part whose only failures are files the iac runner killed on
#          their cap, where trunk's re-run of the same files passed but took
#          more than 90% of that cap, is WARN-trunk-slow with both timings,
#          never "a NEW failure your commits introduce" (SPL-7637: c-230's
#          gate on 2eda260980 failed only utl-suite.tst.sh on its 300 s cap at
#          load1 27..52 on 16 cores; trunk 0803c07ffe re-ran it in 276 s and
#          the gate said NEW).
#   a. tree kills z (300 s cap), trunk z green in 276 s -> WARN, not counted
#      failed, label TRUNK SLOW, verdict WARN-trunk-slow with tree>300s and
#      trunk=276s/300s, logged NOT blocking, never "NEW failure"
#   b. trunk z green in 100 s   -> FAIL INCONCLUSIVE, never TRUNK SLOW
#      (SPL-8278; its cases: check-pre-push-timeout-inconclusive.tst.sh)
#   c. trunk z green in 270 s (exactly 90%) -> FAIL: over 90% only
#   d. tree kills z AND fails y, trunk green (z 290 s) -> FAIL: a real
#      failure rides with the slow one
#   e. tree kills z, trunk green but prints no time for z -> FAIL (no proof
#      it is slow; INCONCLUSIVE since SPL-8278)
#   f. tree kills y and z, both over 90% on trunk -> WARN, both named
#   g. trunk kills z too -> WARN-pre-existing, as before
#   h. no baseline tree -> FAIL (NEW), as before
#   RED CONTROL: PP_FUNC_FROM=<check-pre-push.func.sh before SPL-7637>: a and
#   f FAIL (the verdict is FAIL "a NEW failure"); see the commit body.
#   Stub parts: <tree>/flag holds the lines the part prints; it exits 1, or 0
#   when the flag holds the line 'good'. No real suite and no real timeout.
#------------------------------------------------------------------------------
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC="$PROJ_ROOT/src/bash/run/check-pre-push.func.sh"

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
has() { [[ "$3" == *"$2"* ]] && pass "$1" || fail "$1" "want '$2' in: $3"; }
hasnt() { [[ "$3" != *"$2"* ]] && pass "$1" || fail "$1" "did not want '$2' in: $3"; }

do_log() { :; }
# shellcheck source=../run/check-pre-push.func.sh
. "$FUNC"
# shellcheck disable=SC1090
[[ -n "${PP_FUNC_FROM:-}" ]] && . "$PP_FUNC_FROM"
_pp_load_read() { _PP_LOAD="0.5 16"; }
# _pp_run with a <part> reads the cache and takes a slot: keep both out of the way
_pp_cache_has() { return 1; }; _pp_cache_add() { :; }; _pp_missing_tools() { :; }
_pp_key() { echo k; }; _pp_paths() { echo x; }; _pp_slot_take() { :; }; _pp_slot_drop() { :; }

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT

_stub() {  # <tree>: print the flag's lines; rc 0 only for 'good'
  grep -v -x good "$1/flag"
  grep -qx good "$1/flag" && return 0
  return 1
}
# the iac runner's lines for a killed file and a timed one
killed() { printf 'TIMED OUT (>%ss), killed: %s\\n--- %s took %ss\\n' "$2" "$1" "$1" "$2"; }
took() { printf '%s\\n--- %s took %ss\\n' "${3:-}" "$1" "$2"; }

run() {  # <base-flag> <head-flag> [nobase] -> verdict + log lines + "RESULT <failed>|<stat>|<name>"
  local R; R="$ROOT/r$RANDOM$RANDOM"
  { git init -q "$R"; printf '%b\n' "$1" >"$R/flag"; git -C "$R" add flag; git -C "$R" commit -qm base
    git -C "$R" branch trunkbase; printf '%b\n' "$2" >"$R/flag"; git -C "$R" commit -qam head --allow-empty; } >/dev/null 2>&1
  ( local -a _PP_NAMES=() _PP_STAT=() _PP_SECS=(); local _PP_FAILED=0 _PP_BASE_WT="" _PP_PREEXIST=0
    do_log() { echo "LOG $*"; }
    _pp_verdict() { echo "VERDICT $*"; }
    [[ "${3:-}" == nobase ]] && _pp_baseline_tree() { return 1; }
    _pp_run "iac" _stub "$R" trunkbase iac >"$R.out" 2>/dev/null  # no pipe: _pp_run sets this shell's _PP_ arrays
    grep -E '^(LOG FATAL|LOG WARN|VERDICT)' "$R.out"
    _pp_baseline_cleanup "$R" >/dev/null 2>&1
    echo "RESULT $_PP_FAILED|${_PP_STAT[0]:-}|${_PP_NAMES[0]:-}|pre=$_PP_PREEXIST" )
}

out="$(run "$(took z.tst.sh 276)good" "$(killed z.tst.sh 300)")"
has   "a. tree kills z, trunk z 276 s of 300 -> WARN, not failed" "RESULT 0|WARN|" "$out"
has   "a. ... the label says TRUNK SLOW with both timings" "TRUNK SLOW: z.tst.sh tree>300s trunk=276s/300s" "$out"
has   "a. ... verdict WARN-trunk-slow" "VERDICT iac WARN-trunk-slow" "$out"
has   "a. ... verdict carries both timings" "z.tst.sh tree>300s trunk=276s/300s" "$(grep VERDICT <<<"$out")"
has   "a. ... counted with the pre-existing WARNs (no tree pass recorded)" "pre=1" "$out"
has   "a. ... logged NOT blocking" "NOT blocking your push" "$out"
hasnt "a. ... never 'a NEW failure'" "NEW failure" "$out"

out="$(run "$(took z.tst.sh 100)good" "$(killed z.tst.sh 300)")"
has   "b. trunk z 100 s of 300 -> FAIL, as before" "RESULT 1|FAIL|" "$out"
has   "b. ... INCONCLUSIVE, not a NEW failure (SPL-8278)" "VERDICT iac INCONCLUSIVE" "$out"
hasnt "b. ... never 'a NEW failure'" "NEW failure" "$out"
hasnt "b. ... never TRUNK SLOW" "TRUNK SLOW" "$out"

out="$(run "$(took z.tst.sh 270)good" "$(killed z.tst.sh 300)")"
has   "c. trunk z 270 s = exactly 90% -> FAIL (over 90% only)" "RESULT 1|FAIL|" "$out"

out="$(run "$(took y.tst.sh 5)$(took z.tst.sh 290)good" "FAILED: y.tst.sh\n$(killed z.tst.sh 300)")"
has   "d. tree kills z and fails y, trunk green -> FAIL" "RESULT 1|FAIL|" "$out"
hasnt "d. ... never TRUNK SLOW" "TRUNK SLOW" "$out"

out="$(run "good" "$(killed z.tst.sh 300)")"
has   "e. trunk green with no time for z -> FAIL (no proof it is slow)" "RESULT 1|FAIL|" "$out"

out="$(run "$(took y.tst.sh 200)$(took z.tst.sh 280)good" "$(killed y.tst.sh 180)$(killed z.tst.sh 300)")"
has   "f. tree kills y and z, both over 90% on trunk -> WARN" "RESULT 0|WARN|" "$out"
has   "f. ... both named with their caps" "y.tst.sh tree>180s trunk=200s/180s; z.tst.sh tree>300s trunk=280s/300s" "$out"

out="$(run "$(killed z.tst.sh 300)" "$(killed z.tst.sh 300)")"
has   "g. trunk kills z too -> WARN-pre-existing, as before" "VERDICT iac WARN-pre-existing" "$out"
has   "g. ... not failed" "RESULT 0|WARN|" "$out"

out="$(run "$(took z.tst.sh 290)good" "$(killed z.tst.sh 300)" nobase)"
has   "h. no baseline tree -> FAIL (NEW), as before" "RESULT 1|FAIL|" "$out"
hasnt "h. ... never TRUNK SLOW" "TRUNK SLOW" "$out"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
