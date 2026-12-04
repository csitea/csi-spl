#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a part whose go test hit its -timeout is TIMED OUT, never "a NEW
#          failure your commits introduce" (SPL-7270). Go panics "panic: test
#          timed out after <d>" and exits 1, not 124, so before this the gate
#          re-ran it on trunk and, trunk green, blamed the lane: c-606 (store
#          group a at 1201 s, trunk a4dfbca22 green at 1139 s) and a-627
#          (store group a FAIL at 1202 s), 2026-12-04, box sat, n=2.
#   a. rc 1, a go timeout panic + its hub-pg group line, trunk green -> FAIL
#      TIMED OUT, the note names the group, its seconds and
#      SPOOL_TEST_GO_TIMEOUT, trunk=not-checked, never "a NEW failure"
#   b. as a, trunk red with another item -> never "NEW on your tree"
#   c. as a, the part ran once (tree only): no trunk re-run
#   d. a go timeout panic with no group line -> TIMED OUT, names the knob
#   CONTROL e. rc 1, a real assertion '--- FAIL:', trunk green -> still
#      "a NEW failure your commits introduce"
#   CONTROL f. a timeout panic beside a real '--- FAIL:' -> compared with
#      trunk as before ("NEW on your tree"), never read as a timeout
#   CONTROL g. another panic (runtime error), trunk green -> still NEW
#   RED CONTROL: on the gate before SPL-7270 (PP_FUNC_FROM=<that file>)
#   a, b, c and d FAIL; see the commit body.
#   Stub parts: <tree>/flag holds the lines the part prints (rc=N sets its
#   rc, default 1; 'good' passes); no real go test runs.
#------------------------------------------------------------------------------
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
export PRE_PUSH_BUDGET_CNF="$TEST_DIR/fixtures/pre-push-budgets-pre-spl5574.yaml"  # the verdict, not the measured table
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC="$PROJ_ROOT/src/bash/run/check-pre-push.func.sh"

fails=0 n=0
pass() { n=$((n + 1)); echo "PASS: $1"; }
fail() { n=$((n + 1)); echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
has() { [[ "$3" == *"$2"* ]] && pass "$1" || fail "$1" "want '$2' in: $3"; }
hasnt() { [[ "$3" != *"$2"* ]] && pass "$1" || fail "$1" "did not want '$2' in: $3"; }

do_log() { :; }
# shellcheck source=../run/check-pre-push.func.sh
. "$FUNC"
# shellcheck disable=SC1090
[[ -n "${PP_FUNC_FROM:-}" ]] && . "$PP_FUNC_FROM"
_pp_load_read() { _PP_LOAD="0.5 16"; }

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT
CALLS="$ROOT/calls"

# Prints each flag line but 'rc=N'; exits with that rc (default 1), 0 for 'good'.
_stub() {
  local l rc=1
  echo call >>"$CALLS"
  grep -qx good "$1/flag" && return 0
  while IFS= read -r l; do
    if [[ "$l" == rc=* ]]; then rc="${l#rc=}"; else printf '%s\n' "$l"; fi
  done <"$1/flag"
  return "$rc"
}

run() {  # <base-flag> <head-flag> -> verdict + log lines + "RESULT <failed>|<stat>|<name>"
  local R; R="$ROOT/r$RANDOM$RANDOM"
  { git init -q "$R"; printf '%b\n' "$1" >"$R/flag"; git -C "$R" add flag; git -C "$R" commit -qm base
    git -C "$R" branch trunkbase; printf '%b\n' "$2" >"$R/flag"; git -C "$R" commit -qam head --allow-empty; } >/dev/null 2>&1
  : >"$CALLS"
  ( local -a _PP_NAMES=() _PP_STAT=() _PP_SECS=(); local _PP_FAILED=0 _PP_BASE_WT="" _PP_PREEXIST=0
    do_log() { echo "LOG $*"; }
    _pp_verdict() { echo "VERDICT $*"; }
    _pp_run "stub" _stub "$R" trunkbase stub >"$R.out" 2>/dev/null  # no pipe: _pp_run sets this shell's _PP_ arrays
    grep -E '^(LOG FATAL|LOG WARN|VERDICT)' "$R.out"
    _pp_baseline_cleanup "$R" >/dev/null 2>&1
    echo "RESULT $_PP_FAILED|${_PP_STAT[0]:-}|${_PP_NAMES[0]:-}" )
}
# _pp_run with a <part> reads the cache: keep it out of the way
_pp_cache_has() { return 1; }; _pp_cache_add() { :; }; _pp_missing_tools() { :; }
_pp_key() { echo k; }; _pp_paths() { echo x; }

# What hub-pg.tst.sh prints when store group a's go test hits -timeout 20m.
GO_TO='panic: test timed out after 20m0s\n\trunning tests:\n\t\tTestDocAssetHeldDoorCatalogue (1m2s)\nFAIL\tgithub.com/x/spool-hub-api/internal/store\t1200.512s\nFAIL - store group a after 1201 s: go test TIMED OUT (-timeout 20m; raise it with SPOOL_TEST_GO_TIMEOUT)'

out="$(run good "$GO_TO")"
has   "a. go timeout panic, rc 1, trunk green -> FAIL" "RESULT 1|FAIL" "$out"
has   "a. ... logged as TIMED OUT, not proven your break" "not proven your break" "$out"
has   "a. ... the note names the group and its seconds" "go test TIMED OUT after 20m0s (store group a at 1201 s)" "$out"
has   "a. ... the note names the knob" "raise it with SPOOL_TEST_GO_TIMEOUT" "$out"
has   "a. ... verdict trunk=not-checked timed-out-not-compared" "trunk=not-checked timed-out-not-compared" "$(grep VERDICT <<<"$out")"
has   "a. ... the verdict counts as TIMED OUT (report-pre-push-part-times)" "TIMED OUT" "$(grep VERDICT <<<"$out")"
hasnt "a. ... never 'a NEW failure your commits introduce'" "a NEW failure" "$out"

out="$(run 'rc=1\n--- FAIL: TestA' "$GO_TO")"
has   "b. go timeout panic, trunk red with another item -> FAIL" "RESULT 1|FAIL" "$out"
hasnt "b. ... never 'NEW on your tree'" "NEW on your tree" "$out"

run good "$GO_TO" >/dev/null
calls="$(wc -l <"$CALLS")"
[[ "$calls" -eq 1 ]] && pass "c. go timeout panic -> the part ran once (tree only)" || fail "c. go timeout panic -> the part ran once (tree only)" "calls=$calls"

out="$(run good 'panic: test timed out after 10m0s\n\trunning tests:')"
has   "d. a go timeout panic with no group line -> TIMED OUT" "not proven your break" "$out"
has   "d. ... names the -timeout and the knob" "go test TIMED OUT after 10m0s; raise it with SPOOL_TEST_GO_TIMEOUT" "$out"

out="$(run good '--- FAIL: TestB (0.1s)\nFAIL - store group b after 30 s')"
has   "e. CONTROL: a real assertion FAIL, trunk green -> FAIL" "RESULT 1|FAIL" "$out"
has   "e. CONTROL: ... still a NEW failure your commits introduce" "a NEW failure your commits introduce" "$out"
hasnt "e. CONTROL: ... never TIMED OUT" "TIMED OUT" "$out"

out="$(run 'rc=1\n--- FAIL: TestA' "--- FAIL: TestB (0.1s)\n$GO_TO")"
has   "f. CONTROL: timeout beside a real FAIL -> compared with trunk" "NEW on your tree" "$out"
hasnt "f. CONTROL: ... never 'not proven your break'" "not proven your break" "$out"

out="$(run good 'panic: runtime error: invalid memory address or nil pointer dereference')"
has   "g. CONTROL: another panic, trunk green -> still NEW" "a NEW failure your commits introduce" "$out"

echo "--- $((n - fails))/$n passed ---"
[[ "$fails" -eq 0 ]]
