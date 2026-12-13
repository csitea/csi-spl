#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the pglast step of do_install_lint_tools leaves an installed pglast
#          alone. pglast's __version__ is 'v6.17', with a v, and the probe
#          compared it with the bare pin: every run called pip again, so a box
#          that HAD the pinned version failed once PyPI no longer served it
#          (6.16 is gone from PyPI).
#   1. the pinned version with its v -> rc 0, pip not called
#   2. the pinned version without a v -> rc 0, pip not called
#   3. another version -> pip is called with the pin
#   4. the pin is a 6.x: 7 and 8 parse the PG17/18 grammar
# Hermetic: a stub python and pip in a throwaway venv, no network.
#------------------------------------------------------------------------------
set -uo pipefail
PROJ_ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
# the file under test; a red control points it at a copy
SUT="${PGLAST_TST_SUT:-$PROJ_ROOT/src/bash/run/install-lint-tools.func.sh}"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

do_log() { echo "$*"; }
# shellcheck source=/dev/null
source "$SUT"
PIN="$_ILT_PGLAST_VER"

# The venv's python is the real one, with a stub pglast module on its path.
_ILT_VENV="$T/venv"
BIN="$T/venv-pglast/bin"
mkdir -p "$BIN" "$T/mod"
printf '#!/bin/sh\nPYTHONDONTWRITEBYTECODE=1 PYTHONPATH="%s" exec python3 "$@"\n' "$T/mod" >"$BIN/python"
printf '#!/bin/sh\necho "$*" >>"%s"\n' "$T/pip.log" >"$BIN/pip"
chmod +x "$BIN/python" "$BIN/pip"

probe() {  # <__version__>: sets rc and calls (the pip command lines)
  printf '__version__ = "%s"\n' "$1" >"$T/mod/pglast.py"
  : >"$T/pip.log"
  _ilt_pglast >"$T/out" 2>&1; rc=$?
  calls="$(cat "$T/pip.log")"
}

probe "v$PIN"
[[ "$rc" == 0 && -z "$calls" ]] && grep -q "already installed" "$T/out" \
  && pass "1. v$PIN is the pinned version: pip not called" \
  || fail "1. v$PIN (rc=$rc, pip: ${calls:-none})"

probe "$PIN"
[[ "$rc" == 0 && -z "$calls" ]] && grep -q "already installed" "$T/out" \
  && pass "2. $PIN without a v: pip not called" \
  || fail "2. $PIN (rc=$rc, pip: ${calls:-none})"

probe "v5.10"
[[ "$rc" == 0 && "$calls" == *"pglast==$PIN.*"* ]] \
  && pass "3. another version: pip installs the pin" \
  || fail "3. v5.10 (rc=$rc, pip: ${calls:-none})"

[[ "$PIN" == 6.* ]] \
  && pass "4. the pin $PIN is a 6.x, the PG16 grammar" \
  || fail "4. the pin $PIN is not a 6.x"

echo "install-lint-tools-pglast: $fails failure(s)"
[[ "$fails" -eq 0 ]]
