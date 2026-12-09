#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the gate's side of do_spl_push_master's fast path (SPL-7579):
#          PRE_PUSH_CARRY_PARTS, set by the pre-push hook only on the worker's
#          own marked push after a gate that PASSED lost the push to a master
#          move on paths disjoint from the lane's. STUB parts (iac and api
#          pass iff <tree>/<dir>/flag says 'good'; hygiene and iac count their
#          runs), so nothing heavy runs; SPL_GATE_SLOTS=0, no box slot is taken.
#     1. carry "iac": iac (a slot part) does not run, logs PART iac PASS-carried;
#        hygiene (cheap) runs; rc 0; the run writes no tree-pass record
#        CONTROL: the same tree without the carry runs iac
#     2. a cheap part named in the carry still runs (hygiene)
#     3. a part that takes no slot (PRE_PUSH_SLOT_PARTS='') is never carried
#     4. a carried run is no blank check: a red api part not in the carry
#        still FAILs the gate (rc 1)
#     5. the carry never reaches a part's processes
#------------------------------------------------------------------------------
set -uo pipefail
unset PRE_PUSH_NO_CACHE PRE_PUSH_MODE PRE_PUSH_SKIP_PASSED PRE_PUSH_ONLY PRE_PUSH_LINT PRE_PUSH_LINT_ONLY PRE_PUSH_CROSS PRE_PUSH_E2E PRE_PUSH_FEATURES PRE_PUSH_CARRY_PARTS PRE_PUSH_SLOT_PARTS 2>/dev/null || true
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
FUNC="$(cd "$TEST_DIR/../run" && pwd)/check-pre-push.func.sh"

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1" "want '$2' got '$3'"; }

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT
R="$ROOT/repo"; LOG="$ROOT/pp.log"; PASSF="$ROOT/tree.pass"; HYG="$ROOT/hyg.runs"; IAC="$ROOT/iac.runs"
git init -q "$R"
for d in csi-spl-api csi-spl-iac; do mkdir -p "$R/$d"; echo good >"$R/$d/flag"; done
git -C "$R" add -A; git -C "$R" commit -qm seed; git -C "$R" branch trunk; git -C "$R" checkout -q -b lane
echo x >"$R/csi-spl-iac/a.sh"; git -C "$R" add -A; git -C "$R" commit -qm "lane: iac"

gate() {  # [env...] -> rc; this run's verdict lines in $LOG
  : >"$LOG"; : >"$HYG"; : >"$IAC"
  ( env "$@" PRE_PUSH_TREE="$R" PRE_PUSH_BASE=trunk PRE_PUSH_LOG="$LOG" PRE_PUSH_CACHE="$ROOT/parts.green" \
      PRE_PUSH_PASS="$PASSF" PRE_PUSH_NO_CACHE=1 PRE_PUSH_EXTRA_PATH='' SPL_GATE_SLOTS=0 HYG="$HYG" IAC="$IAC" \
      bash -c '. "$0"
        do_log() { :; }
        do_check_dist_hygiene() { echo x >>"$HYG"; }
        _pp_missing_tools() { :; }; _ppl_plan() { _PPL_SELECTED=""; }; _ppl_typos() { :; }; _pp_release_note() { :; }
        _pp_part_iac() { echo x >>"$IAC"; [ -n "${SEEN:-}" ] && bash -c '"'"'echo "${PRE_PUSH_CARRY_PARTS-unset}"'"'"' >"$SEEN"
          grep -q good "$1/csi-spl-iac/flag"; }
        _pp_part_api() { grep -q good "$1/csi-spl-api/flag" || { echo "FAIL: api flag is not good"; return 1; }; }
        do_check_pre_push' "$FUNC" ) >/dev/null 2>&1
}
n() { wc -l <"$1" | tr -d ' '; }
recs() { wc -l 2>/dev/null <"$PASSF" | tr -d ' ' || echo 0; }

# 1
gate PRE_PUSH_CARRY_PARTS="iac"; eq "1. carry iac -> rc 0" 0 "$?"
eq "1. ... iac (a slot part) did not run" 0 "$(n "$IAC")"
grep -q ' PART iac PASS-carried 0s .*fast-path=SPL-7579' "$LOG" && pass "1. ... logged PART iac PASS-carried" \
  || fail "1. ... logged PART iac PASS-carried" "$(grep ' PART iac ' "$LOG")"
eq "1. ... hygiene (cheap) ran" 1 "$(n "$HYG")"
eq "1. ... a carried run writes no tree-pass record" 0 "$(recs)"
gate; eq "1. CONTROL: no carry -> rc 0" 0 "$?"
eq "1. CONTROL: ... iac ran" 1 "$(n "$IAC")"

# 2
gate PRE_PUSH_CARRY_PARTS="hygiene iac"; eq "2. a cheap part named in the carry still runs (hygiene)" "1 0" "$(n "$HYG") $(n "$IAC")"

# 3
gate PRE_PUSH_CARRY_PARTS="iac" PRE_PUSH_SLOT_PARTS=""; eq "3. a part that takes no slot is never carried (iac ran)" 1 "$(n "$IAC")"

# 4
echo bad >"$R/csi-spl-api/flag"; echo t >"$R/csi-spl-api/t.go"; git -C "$R" add -A; git -C "$R" commit -qm "lane: api red"
gate PRE_PUSH_CARRY_PARTS="iac"; eq "4. carry iac, a red api part -> the gate FAILs (rc 1)" 1 "$?"
grep -q ' PART api FAIL ' "$LOG" && pass "4. ... api logged FAIL" || fail "4. ... api logged FAIL" "$(grep ' PART api ' "$LOG")"
echo good >"$R/csi-spl-api/flag"; git -C "$R" commit -qam "lane: api green"

# 5
gate PRE_PUSH_CARRY_PARTS="api" SEEN="$ROOT/seen5"; eq "5. the carry never reaches a part's processes" unset "$(cat "$ROOT/seen5" 2>/dev/null)"

echo "-- check-pre-push-carry.tst.sh: $fails failed"
[ "$fails" -eq 0 ]
