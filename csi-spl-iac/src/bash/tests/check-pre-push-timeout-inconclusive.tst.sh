#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a part whose only failures are files the iac runner killed on their
#          per-test cap, where trunk's re-run of those files FINISHED green, is
#          INCONCLUSIVE under load, never "a NEW failure your commits
#          introduce" (SPL-8278; c-660's push of SPL-7844 under a load cordon:
#          check-pre-push-e2e.tst.sh >120 s and utl-suite.tst.sh >300 s,
#          trunk 113 s and 243 s, no assertion failing, read NEW; c-001
#          ruling 1119d4f1). Only an assertion failure on the lane sha that
#          passes on trunk is NEW.
#   a. c-660's shape: tree kills e2e (120 s cap) and utl (300 s cap), trunk
#      green in 113 s and 243 s -> FAIL (the push is refused, as for any
#      timed-out part), label INCONCLUSIVE, verdict INCONCLUSIVE with both
#      times per file and the box load, logged "not proven your break",
#      never "a NEW failure"
#   b. one kill, trunk green in 10 s of 300 -> INCONCLUSIVE, never NEW
#   c. CONTROL: tree fails y by assertion (FAILED: y), trunk green -> NEW
#      (unchanged), never INCONCLUSIVE
#   d. CONTROL: tree kills z AND fails y by assertion, trunk green -> NEW:
#      a real failure rides with the timeout
#   e. CONTROL: tree fails y, trunk fails y too -> WARN-pre-existing
#      (unchanged), never INCONCLUSIVE, never NEW
#   f. CONTROL: tree kills z, trunk took over 90% of the cap -> WARN-trunk-slow
#      (unchanged, SPL-7637), never INCONCLUSIVE
#   RED CONTROL: PP_FUNC_FROM=<check-pre-push.func.sh before SPL-8278>: a and b
#   read "a NEW failure your commits introduce"; see the commit body.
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
_pp_load_read() { _PP_LOAD="38.5 16"; }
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
# the iac runner's lines for a killed file, a timed one and a failed one
killed() { printf 'TIMED OUT (>%ss), killed: %s\\n--- %s took %ss\\n' "$2" "$1" "$1" "$2"; }
took() { printf '%s\\n--- %s took %ss\\n' "${3:-}" "$1" "$2"; }
failed() { printf 'FAILED: %s\\n--- %s took 3s\\n' "$1" "$1"; }

run() {  # <base-flag> <head-flag> -> verdict + log lines + "RESULT <failed>|<stat>|<name>|pre=<n>"
  local R; R="$ROOT/r$RANDOM$RANDOM"
  { git init -q "$R"; printf '%b\n' "$1" >"$R/flag"; git -C "$R" add flag; git -C "$R" commit -qm base
    git -C "$R" branch trunkbase; printf '%b\n' "$2" >"$R/flag"; git -C "$R" commit -qam head --allow-empty; } >/dev/null 2>&1
  ( local -a _PP_NAMES=() _PP_STAT=() _PP_SECS=(); local _PP_FAILED=0 _PP_BASE_WT="" _PP_PREEXIST=0
    do_log() { echo "LOG $*"; }
    _pp_verdict() { echo "VERDICT $*"; }
    _pp_run "iac" _stub "$R" trunkbase iac >"$R.out" 2>/dev/null  # no pipe: _pp_run sets this shell's _PP_ arrays
    grep -E '^(LOG FATAL|LOG WARN|VERDICT)' "$R.out"
    _pp_baseline_cleanup "$R" >/dev/null 2>&1
    echo "RESULT $_PP_FAILED|${_PP_STAT[0]:-}|${_PP_NAMES[0]:-}|pre=$_PP_PREEXIST" )
}

E=check-pre-push-e2e.tst.sh U=utl-suite.tst.sh
out="$(run "$(took $E 113)$(took $U 243)good" "$(killed $E 120)$(killed $U 300)")"
has   "a. c-660's shape: two kills, trunk 113 s and 243 s green -> FAIL (push refused)" "RESULT 1|FAIL|" "$out"
has   "a. ... label INCONCLUSIVE, not proven your break" "INCONCLUSIVE: not proven your break" "$out"
has   "a. ... verdict INCONCLUSIVE" "VERDICT iac INCONCLUSIVE" "$out"
has   "a. ... both times, per file" "$E tree>120s trunk=113s/120s; $U tree>300s trunk=243s/300s" "$(grep VERDICT <<<"$out")"
has   "a. ... the box load in the verdict" "load1=38.5 nproc=16" "$(grep VERDICT <<<"$out")"
has   "a. ... the box load in the log" "at load1 38.5 on 16 cores" "$out"
has   "a. ... logged not proven your break, re-run" "not proven your break; re-run the gate" "$out"
hasnt "a. ... never 'a NEW failure'" "NEW failure" "$out"
hasnt "a. ... never TRUNK SLOW" "TRUNK SLOW" "$out"

out="$(run "$(took z.tst.sh 10)good" "$(killed z.tst.sh 300)")"
has   "b. one kill, trunk 10 s of 300 -> INCONCLUSIVE" "VERDICT iac INCONCLUSIVE" "$out"
has   "b. ... FAIL" "RESULT 1|FAIL|" "$out"
hasnt "b. ... never 'a NEW failure'" "NEW failure" "$out"

out="$(run "$(took y.tst.sh 3)good" "$(failed y.tst.sh)")"
has   "c. CONTROL: assertion fail on tree, trunk green -> NEW (unchanged)" "a NEW failure your commits introduce" "$out"
has   "c. ... FAIL" "RESULT 1|FAIL|iac|" "$out"
hasnt "c. ... never INCONCLUSIVE" "INCONCLUSIVE" "$out"

out="$(run "$(took y.tst.sh 3)$(took z.tst.sh 20)good" "$(failed y.tst.sh)$(killed z.tst.sh 300)")"
has   "d. CONTROL: kill + assertion fail, trunk green -> NEW" "a NEW failure your commits introduce" "$out"
hasnt "d. ... never INCONCLUSIVE" "INCONCLUSIVE" "$out"

out="$(run "$(failed y.tst.sh)" "$(failed y.tst.sh)")"
has   "e. CONTROL: fail on both -> WARN-pre-existing (unchanged)" "VERDICT iac WARN-pre-existing" "$out"
has   "e. ... not failed" "RESULT 0|WARN|" "$out"
hasnt "e. ... never INCONCLUSIVE" "INCONCLUSIVE" "$out"
hasnt "e. ... never NEW" "NEW failure" "$out"

out="$(run "$(took z.tst.sh 280)good" "$(killed z.tst.sh 300)")"
has   "f. CONTROL: trunk over 90% of the cap -> WARN-trunk-slow (unchanged)" "VERDICT iac WARN-trunk-slow" "$out"
hasnt "f. ... never INCONCLUSIVE" "INCONCLUSIVE" "$out"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
