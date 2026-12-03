#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a pre-push part's ./run children decide their log form by their
#          own stdout, whatever the hook's terminal (SPL-7139). From a TTY the
#          hook's ./run exports RUN_LOG_COMPACT=0; a test's `out=$(./run ...)`
#          inherited it and printed full `[REFUSED] <date> ...` lines in place
#          of the compact ones its asserts read: iac-cross failed
#          customer-box-role-set.tst.sh with 76 FAILs (n=2).
#   1. with RUN_LOG_COMPACT=0 exported, a part that captures a real
#      `./run -a do_spl_customer_box_role_check` gets the compact
#      `OK the customer box role set ...` line, no ANSI, and passes
#   2. the part itself sees RUN_LOG_COMPACT empty (each child detects)
#   3. the hook's own RUN_LOG_COMPACT=0 is unchanged after the part
#   RED CONTROL: with the old `_pp_capture` (no `RUN_LOG_COMPACT=''` on the
#   call; PP_LOG_MODE_FUNC=<old copy>) 1 and 2 fail.
#------------------------------------------------------------------------------
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC="${PP_LOG_MODE_FUNC:-$PROJ_ROOT/src/bash/run/check-pre-push.func.sh}"

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/tree"

# the part: what customer-box-role-set.tst.sh's check() does, on the shipped set
cat >"$T/part.sh" <<EOF_PART
echo "part saw RUN_LOG_COMPACT='\${RUN_LOG_COMPACT-unset}'" >"$T/seen"
out=\$(cd "$PROJ_ROOT" && CUSTOMER_BOX_ROLE_DIR="$PROJ_ROOT/src/ansible/customer-box" ./run -a do_spl_customer_box_role_check 2>&1)
printf '%s\n' "\$out" >"$T/child"
grep -q '^OK the customer box role set' <<<"\$out" && ! grep -q \$'\e' <<<"\$out"
EOF_PART

cat >"$T/run.sh" <<EOF_RUN
set -uo pipefail
export RUN_LOG_COMPACT=0
do_log() { echo "\$*" >>"$T/log"; }
. "$FUNC"
_pp_fake_part() { bash "$T/part.sh"; }
_PP_NAMES=() _PP_STAT=() _PP_SECS=() _PP_FAILED=0 _PP_BASE_WT=""
_pp_run fake _pp_fake_part "$T/tree" nobase
echo "after=\$RUN_LOG_COMPACT" >"$T/after"
EOF_RUN
: >"$T/log"
timeout 60 bash "$T/run.sh" >"$T/out" 2>&1 </dev/null

grep -q '^INFO pre-push: PASS fake' "$T/log" \
  && pass "1. under RUN_LOG_COMPACT=0 the child ./run prints the compact line and the part passes" \
  || fail "1. the part passes with compact child output" "$(cat "$T/log" "$T/child" 2>/dev/null | sed -n 1,5p)"
grep -qx "part saw RUN_LOG_COMPACT=''" "$T/seen" 2>/dev/null \
  && pass "2. the part sees RUN_LOG_COMPACT empty" || fail "2. the part sees RUN_LOG_COMPACT empty" "$(cat "$T/seen" 2>/dev/null)"
grep -qx 'after=0' "$T/after" 2>/dev/null \
  && pass "3. the hook's own RUN_LOG_COMPACT=0 is kept" || fail "3. the hook's RUN_LOG_COMPACT is kept" "$(cat "$T/after" 2>/dev/null)"

echo ""
[[ "$fails" -eq 0 ]] && { echo "ALL PASSED"; exit 0; }
echo "$fails FAILED"; exit 1
