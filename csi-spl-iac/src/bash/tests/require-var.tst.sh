#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_require_var stamps its log lines in UTC, ISO 8601 with Z,
#          whatever the box zone (spec 207 T09, SPL-7986).
#   1. a missing value: exit 1, both lines stamped 2026-10-02T23:30:00Z at that
#      instant under TZ=Europe/Helsinki (local time: 02:30 the next day)
#   2. CONTROL: a value that is set prints nothing and returns 0
#------------------------------------------------------------------------------
set -uo pipefail

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
FUNC="$PROJ_ROOT/lib/bash/funcs/require-var.func.sh"
fails=0

# require <value> -> rc and output of do_require_var with the clock held still
require() {
  # shellcheck disable=SC2016  # expanded by the child bash
  TZ=Europe/Helsinki bash -c 'date() { command date -d 2026-10-02T23:30:00Z "$@"; }
    . "$1"; do_require_var SOME_VAR "$2"' _ "$FUNC" "$1" 2>&1
}

out="$(require "")"; rc=$?
[[ $rc -eq 1 ]] && pass "a missing value exits 1" || fail "missing value: rc=$rc out=$out"
n="$(grep -cE '^ \[(FATAL|INFO)\] 2026-10-02T23:30:00Z \[[0-9]+\] ' <<<"$out")"
[[ "$n" -eq 2 ]] && pass "both log lines are stamped in UTC, ISO 8601 Z" || fail "stamps: $out"
out="$(require value)"; rc=$?
[[ $rc -eq 0 && -z "$out" ]] && pass "CONTROL: a set value passes in silence" || fail "set value: rc=$rc out=$out"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
