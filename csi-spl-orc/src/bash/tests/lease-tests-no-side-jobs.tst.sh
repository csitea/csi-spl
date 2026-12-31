#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a test that ticks the fleet lease never starts the lease's real side
#          jobs (SPL-10288). The tick starts `./run -a do_spl_asks_tick` (and
#          from it the alert tick, which reads Google) beside itself, on by
#          default, off under SPOOL_TEST=1. run-all-tests.sh exports that; a
#          test run by hand had it only when the file sets it: one case of
#          fleet-lease-last-rank.tst.sh started 27 of them.
#   1. every tests/*.tst.sh that calls spl_lease_fleet_tick sources
#      test-lib.inc.sh or exports SPOOL_TEST=1 before anything else runs
#   2. spl_lease_asks_tick starts its run under no SPOOL_TEST and none under
#      SPOOL_TEST=1 (RED CONTROL: the first half)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
n=0
for f in "$TEST_DIR"/*.tst.sh; do
  [[ "$f" != */lease-tests-no-side-jobs.tst.sh ]] && grep -q 'spl_lease_fleet_tick' "$f" || continue
  n=$((n + 1))
  grep -qE '^source .*/test-lib\.inc\.sh"$|^export ([A-Z_]+=[^ ]* )*SPOOL_TEST=1( |$)' "$f" ||
    fail "1. ${f##*/} ticks the lease without SPOOL_TEST=1: run by hand it starts real ./run jobs; add 'export SPOOL_TEST=1' after its set line"
done
(( n >= 9 )) || fail "1. only $n tests call spl_lease_fleet_tick, 11 did: is it renamed?"
(( fails > 0 )) || pass "1. the $n tests that tick the fleet lease set SPOOL_TEST=1"

printf '#!/bin/sh\necho "$*" >>"%s/started"\n' "$T" >"$T/run"; chmod +x "$T/run"
tick() {  # SPOOL_TEST's value; prints how many jobs started
  : >"$T/started"
  # shellcheck disable=SC2016 # expanded by the child
  SPOOL_TEST="$1" SPOOL_ROOT="$T/spool" LEASE_DIR="$T" LEASE_ASKS_RUN="$T/run" SRC="$PROJ_ROOT/src/bash/run/spl-dispatch-lease.func.sh" bash -c '
    do_log() { echo "$*"; }
    source "$SRC"; spl_fleet_action_as() { LAS=(); }
    spl_lease_asks_tick' >/dev/null 2>&1
  [[ "$1" == 1 ]] || wait_event 10 test -s "$T/started"
  wait_event 10 env_idle "LEASE_ASKS_RUN=$T/run"
  grep -c . "$T/started"
}
on="$(tick 0)" off="$(tick 1)"
[[ "$on $off" == "1 0" ]] && pass "2. the asks job starts without SPOOL_TEST=1 and never with it" || fail "2. started $on without, $off with SPOOL_TEST=1"
(( fails == 0 )) || { echo "$fails failure(s)"; exit 1; }
