#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Shared preamble of the orc action tests (CLE-77915, refactor item 6): 38 tests
# carried the same 7 lines, 17 the same in_orc runner and 12 the same stub
# loop, copied. Source it right after TEST_DIR is set:
#   TEST_DIR=$(cd "$(dirname "$0")" && pwd)
#   source "$TEST_DIR/test-lib.inc.sh"
# It sets PROJ_ROOT, APP_ROOT, pass(), fail() and T (a temp dir removed on
# exit). The test owns its verdict counter: it sets fails=0 right after the
# source line (shellcheck, which does not follow the source, then sees it
# assigned). Not a test itself: run-all-tests.sh runs *.tst.sh only.
#------------------------------------------------------------------------------
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
# SPL-1874: a test never reads or writes the box's private overlay (a
# provision test would add its fake tenant to it); a test that needs one
# points SPL_PRIVATE_CNF at its own synthetic file.
export SPL_PRIVATE_CNF="${SPL_PRIVATE_CNF_FOR_TESTS:-/nonexistent/spl-private-cnf-for-tests.yaml}"
export SPL_PRIVATE_WARN=0
# SPL-2911: a stale git-ignored bin/spool in a lane worktree is still skipped,
# but its WARN no longer lands in a test that captures 2>&1.
export SPOOL_BIN_STALE_WARN=0
# specs/061 FR-004: pin the clock the legacy agent-id cutoff reads, so the
# CLE-/PRB-/ORC- fixtures here do not turn the suite red at
# SPOOL_LEGACY_ID_UNTIL on their own. The cutoff itself is tested in
# features/spawn-agents/tests/test-agent-id.sh; L9c drops this pin when it
# converts the fixtures to c-NNN.
export SPOOL_NOW="${SPOOL_NOW:-2026-10-01T00:00:00Z}"
# Hermetic by default (refactor r3-14). SPOOL_TEST=1 makes the spool test
# guard refuse the live root. An empty SPOOL_BOX_ENV makes
# spl_desk_box_default skip the live box.env, so this machine's box id
# cannot change a verdict; a test that needs its own file sets SPOOL_BOX_ENV
# again after this line. Exporting these here does not prove every test is
# hermetic: a test that never sources this file can still read the live box.
export SPOOL_TEST=1
# SPL-7374: a watchdog tick asks systemd whether the box is going down; a
# test never asks the real one (a case that needs `stopping` sets its own)
export WD_SYSTEM_STATE_CMD="${WD_SYSTEM_STATE_CMD:-echo running}"
# SPL-7844: an empty no-push repo list, never this box's (a missing one refuses
# the wip push of every fixture repo)
export WIP_NO_PUSH_FILE=/dev/null
: "${SPOOL_BOX_ENV=}"
export SPOOL_BOX_ENV
# SPL-5525: wait_event, the one bounded poll (wait on the event, never sleep N)
# shellcheck source=wait-event.inc.sh
source "$TEST_DIR/wait-event.inc.sh"
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# SPL-4566: the loops a test starts (lease, watchdog) end once this shell is
# gone (spl_test_owner_gone, spool-env.inc.sh): a SIGKILLed test runs no EXIT
# trap, and on 2026-10-30 its loops ran on for 5 days. <pid>:<start time>.
SPL_TEST_OWNER="$$:$(awk '{ sub(/^.*\) /, ""); print $20 }' "/proc/$$/stat")"
export SPL_TEST_OWNER

# orc_stub <exit-code> <bin>... - a stub per bin in $T/stub that appends
# "<bin> <args>" to $STUB_LOG and exits <exit-code>: the test's proof of which
# external calls an action made (none, in a dry run).
orc_stub() {
  local code="$1" b; shift
  mkdir -p "$T/stub"
  for b in "$@"; do
    printf '#!/bin/sh\necho "%s $*" >>"$STUB_LOG"\nexit %s\n' "$b" "$code" >"$T/stub/$b"
  done
  chmod +x "$T/stub/"*
}

# in_orc [VAR=value]... - every orc lib + action sourced in a fresh bash, the
# stubs first on PATH, ENV=dev, then eval "$SNIPPET".
# IN_ORC_RUN="<stem>..." (perf p15-01, SPL-5851; a test sets it once, or passes
# it as an arg): source only those src/bash/run/<stem>.func.sh, not all of
# them (each file forks dirname at load). Unset or empty = every run file. A
# stem with no file fails the call (rc 3), never skipped: a typo must not pass
# on a missing function.
in_orc() {
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state/dev" STUB_LOG="$T/calls.log" \
    PATH="$T/stub:$PATH" ENV=dev IN_ORC_RUN="${IN_ORC_RUN:-}" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh; do source "$f"; done
    if [ -z "$IN_ORC_RUN" ]; then
      for f in "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
    else
      for f in $IN_ORC_RUN; do
        [ -f "$PROJ_PATH/src/bash/run/$f.func.sh" ] || { echo "in_orc: IN_ORC_RUN stem $f: no src/bash/run/$f.func.sh" >&2; exit 3; }
        source "$PROJ_PATH/src/bash/run/$f.func.sh"
      done
    fi
    eval "$SNIPPET"'
}
