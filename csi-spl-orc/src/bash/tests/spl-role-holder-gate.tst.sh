#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9992 - do_spl_spawn_enqueue and do_spl_take refuse a role seat
#          that does not hold its role (spl_role_holder_gate). The caller is its
#          PROVEN id: a fake /proc and a tmux stub that names the window. The
#          hub side of the enqueue is stubbed: a queued row is one QUEUED line;
#          a take is one line of the fake desk reply. Fixed clock (LEASE_NOW).
# Red control: without the two gate calls every "refused" case fails; without
#          the load of spool-env.inc.sh in the gate the "bare" standby fails.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export SPOOL_TEST=1 IN_ORC_RUN="spl-dispatch-lease spl-lane-map spl-asks-open spl-spawn-queue spl-spawn-place spl-spawn-enqueue spl-take"
NOW=1798542200 R="$T/root" P="$T/proc" C="$T/app/csi-spl-cnf/csi-spl"
mkdir -p "$R/dispatch" "$C" "$T/stub"
printf 'LEASE_MACHINE=box-a\nLEASE_PRIORITY=box-a,box-b\n' >"$R/dispatch/lease.conf"
mkp() {  # PID PPID COMM [CGROUP]
  mkdir -p "$P/$1"; echo "$3" >"$P/$1/comm"; printf 'PPid:\t%s\n' "$2" >"$P/$1/status"
  [[ -z "${4:-}" ]] || echo "$4" >"$P/$1/cgroup"
}
mkp 99 1 'tmux: server'; mkp 41 99 claude; mkp 42 41 bash
mkp 30 1 cron '0::/system.slice/cron.service'; mkp 31 30 bash '0::/system.slice/cron.service'
# shellcheck disable=SC2016 # expanded by the stub
printf '#!/bin/sh\nprintf "41\\t%%s\\n" "$SEAT_WINDOW"\n' >"$T/stub/tmux"
printf '#!/bin/sh\necho "TAKEN $DESK_TASK" >>"$ACTS"\n' >"$T/stub/reply"
chmod +x "$T/stub/"*

mode() { printf 'env:\n  box:\n    role_holder_gate: %s\n' "$1" >"$C/all.env.yaml"; }
lease() {  # DISPATCH_HOLDER ORCH_HOLDER [AGE]; "" = no file
  rm -f "$R/dispatch/lease" "$R/dispatch/lease.orch"
  [[ -z "$1" ]] || echo "$1 $((NOW - ${3:-10}))" >"$R/dispatch/lease"
  [[ -z "$2" ]] || echo "$2 $((NOW - ${3:-10}))" >"$R/dispatch/lease.orch"
}
# run <enqueue|take> <window|cron> [VAR=value]...: output in $T/o, the acts in $T/acts
run() {
  local act="$1" win="$2" pid=42; shift 2
  [[ "$win" != cron ]] || pid=31
  : >"$T/acts"; rm -f "$R/dispatch/take.log"
  # shellcheck disable=SC2016 # expanded by in_orc's shell
  SNIPPET='
spl_spawn_q_init() { ASKS_BOX=box-a; }
spl_asks_discussion_ok() { :; }
spl_asks_by() { echo c-001@box-a; }
spl_spawn_q_resolve() { echo 11111111-0000-4000-8000-000000000001; }
for f in parent takeover enqueue_archived enqueue_paused discussion reply box_pin_ok; do eval "spl_spawn_q_$f() { :; }"; done
spl_spawn_q_enqueue() { echo "QUEUED $3" >>"$ACTS"; echo "{\"position\":1,\"queue_len\":1}"; }
if [ "$ACT" = take ]; then do_spl_take; else do_spl_spawn_enqueue; fi' \
    in_orc APP_PATH="$T/app" ACT="$act" ACTS="$T/acts" SPOOL_ROOT="$R" LEASE_NOW="$NOW" LEASE_MACHINE=box-a \
    SPOOL_FROM_GUARD_PROC="$P" SPOOL_FROM_GUARD_PID="$pid" SEAT_WINDOW="$win" SPOOL_TMUX_SOCKET="$T/sock" SPOOL_BOX_USER="$(id -un)" \
    TENANT_ID=t1 DESK_AGENT=c-003 DESK_TO=HUM-10 DESK_TASK=44444444-4444-4444-8444-444444444444 TAKE_PLAN=x TAKE_BOX=box-a \
    TAKE_REPLY_CMD="$T/stub/reply" ACK_DEFER_S=0 DRY_RUN=0 "$@" >"$T/o" 2>&1
  rc=$?
}
passes() { local d="$1"; shift; run "$@"; if [[ $rc == 0 && "$(wc -l <"$T/acts")" == 1 ]]; then pass "$d"; else fail "$d: rc $rc, acts '$(cat "$T/acts")': $(tail -n 3 "$T/o")"; fi; }
# refused <case> <text its one FATAL line holds> <run args>
refused() {
  local d="$1" want="$2"; shift 2; run "$@"
  if [[ $rc != 0 && ! -s "$T/acts" && "$(grep -c FATAL "$T/o")" == 1 ]] && [[ "$(grep FATAL "$T/o")" == *"$want"* ]]; then pass "$d"
  else fail "$d: rc $rc, acts '$(cat "$T/acts")': $(tail -n 3 "$T/o")"; fi
}

mode on; lease c-003@box-a c-001@box-b
for a in enqueue take; do
  passes  "$a: the dispatch holder passes" $a c-003
  refused "$a: a standby dispatcher is refused, the holder named" c-003@box-a $a c-002
  refused "$a: a standby dispatcher of another vendor too" c-003@box-a $a g-002
  passes  "$a: a lane is not asked" $a c-394
  passes  "$a: a cron is not asked" $a cron
done
refused "take: an orchestrator without the orch lease" c-001@box-b take c-001
passes  "enqueue: a standby orchestrator, no placement" enqueue c-001
passes  "enqueue: a standby orchestrator, an unpinned row" enqueue c-001 SPAWN_PLACE=claude:x
passes  "enqueue: a standby orchestrator, a row pinned to its own box" enqueue c-001 SPAWN_PLACE=claude:hand-box-a-x
refused "enqueue: a standby orchestrator, a row pinned to another box" c-001@box-b enqueue c-001 SPAWN_PLACE=claude:hand-box-b-x
refused "enqueue: a standby dispatcher, its own box is no pass" c-003@box-a enqueue c-002 SPAWN_PLACE=claude:hand-box-a-x
lease c-003@box-b c-001@box-a
refused "enqueue: the holder's id on another box" c-003@box-b enqueue c-003
passes  "enqueue: the orch holder, a row for another box" enqueue c-001 SPAWN_PLACE=claude:hand-box-b-x
passes  "take: the orch holder" take c-001
# SPL-5029: the seat picked for a topic of a hub that is not LEASE_ENV's
lease c-003@box-a c-001@box-b; echo LEASE_ENV=prd >>"$R/dispatch/lease.conf"
mkdir -p "$R/dispatch/nolease-seat"; echo "c-002 m-1" >"$R/dispatch/nolease-seat/44444444-4444-4444-8444-444444444444"
passes  "take: the standby seat picked for a dev topic" take c-002 ENV=dev
refused "take: another standby seat on that dev topic" c-003@box-a take g-002 ENV=dev
refused "take: the pick counts for nothing on the lease's own hub" c-003@box-a take c-002 ENV=prd
lease c-003@box-a c-001@box-a 180; passes "a lease of 180 s is fresh" enqueue c-003
lease c-003@box-a c-001@box-a 181; refused "a lease of 181 s is nobody's" "181 s old" enqueue c-003
lease none@unreachable none@unreachable; refused "a lease that names none" none@unreachable enqueue c-003
lease "" ""; passes "no lease file: not asked" enqueue c-002
grep -q 'INFO role holder gate.*no lease' "$T/o" && pass "and one line says why" || fail "no line: $(cat "$T/o")"
lease c-003@box-a c-001@box-b; mode off; passes "switch off: a standby passes as today" enqueue c-002
grep -q 'INFO role holder gate.*off' "$T/o" && pass "and one line says why" || fail "no line: $(cat "$T/o")"
mode maybe; passes "a switch that is neither on nor off is off" enqueue c-002
grep -q 'WARN role holder gate' "$T/o" && pass "with a WARN" || fail "no WARN: $(cat "$T/o")"

# SPL-10395: the gate with only its own file loaded (no ./run, spool-env.inc.sh
# not sourced) loads spl_is_role_seat itself; a lib it cannot read refuses.
# [PRE=1] bare <seat> [lib path]: rc in $rc, output in $T/o; PRE=1 preloads a
# spl_is_role_seat that answers "no role seat"
bare() {
  # shellcheck disable=SC2016 # expanded by the child bash
  LIBF="$PROJ_ROOT/lib/bash/funcs/spl-desk-lease-gate.func.sh" SEAT="$1" ENVLIB="${2:-}" SPOOL_ROOT="$R" \
    LEASE_NOW="$NOW" LEASE_MACHINE=box-a bash -c '
do_log() { echo "$*"; }; spl_asks_proven_id() { echo "$SEAT"; }
source "$LIBF"; spl_box_ws_cnf() { echo on; }
[ -z "${PRE:-}" ] || spl_is_role_seat() { return 1; }
[ -z "$ENVLIB" ] || SPL_DESK_LEASE_ENV_LIB="$ENVLIB"
declare -F spl_is_role_seat >/dev/null && echo "PRELOADED"
spl_role_holder_gate do_spl_take' >"$T/o" 2>&1
  rc=$?
}
lease c-003@box-a c-001@box-b
bare c-002; [[ $rc == 1 && "$(grep -c FATAL "$T/o")" == 1 ]] && grep -q 'c-002 does not hold its role' "$T/o" && ! grep -q PRELOADED "$T/o" \
  && pass "bare: a standby dispatcher is refused with spl_is_role_seat not loaded" || fail "bare standby: rc $rc: $(cat "$T/o")"
bare c-003; [[ $rc == 0 ]] && pass "bare: the holder passes" || fail "bare holder: rc $rc: $(cat "$T/o")"
bare c-394; [[ $rc == 0 ]] && ! grep -q FATAL "$T/o" && pass "bare: a lane is not asked" || fail "bare lane: rc $rc: $(cat "$T/o")"
bare c-394 "$T/no-such-lib"; [[ $rc == 1 && "$(grep -c FATAL "$T/o")" == 1 ]] && grep -q 'spl_is_role_seat is not loaded' "$T/o" \
  && pass "bare: an unreadable lib refuses, one FATAL" || fail "bare no lib: rc $rc: $(cat "$T/o")"
PRE=1 bare c-002 "$T/no-such-lib"; [[ $rc == 0 ]] && ! grep -q FATAL "$T/o" \
  && pass "bare: a loaded spl_is_role_seat is used, no second load" || fail "bare preloaded: rc $rc: $(cat "$T/o")"

(( fails == 0 )) || { echo "$fails FAILED"; exit 1; }
echo "ALL PASS"
