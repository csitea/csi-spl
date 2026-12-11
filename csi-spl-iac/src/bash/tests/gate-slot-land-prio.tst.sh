#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7731 -- the land turn goes first in the box's gate-slot queue
#          (lib/bash/funcs/gate-slot.func.sh, "Land turn first").
#   1. 1 slot held, waiters a, b, c queue in that order, then L, a land waiter
#      (SPL_GATE_SLOT_PRIO=land with its live push token): the slot goes
#      L, a, b, c -- L takes the next free slot, a b c stay FIFO behind it
#      (control: two non-land tickets keep arrival order); L's wait line says
#      place 1
#   2. two land waiters keep arrival order among themselves: L1, L2, then a
#   3. a forged mark (SPL_GATE_SLOT_PRIO=land, no matching push token) queues
#      FIFO: a, F
#   4. do_spl_push_master's git push carries SPL_GATE_SLOT_PRIO=land to
#      master only; a push to any other branch carries it empty
#   5. so does its own gate before the push (SPL-7697, _spl_push_master_pregate_run):
#      the gate run sees the mark with a live token; the token is gone after
#   RED CONTROL: GATE_SLOT_LIB=<the lib before SPL-7731> -> 1 and 2 FAIL
#   (the land waiter waits behind the three earlier tickets).
#------------------------------------------------------------------------------
# test-timeout: 180
set -uo pipefail
unset SPL_GATE_SLOT_HELD SPL_GATE_SLOTS GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_WAIT_MAX \
  SPL_GATE_SLOT_PRIO SPL_PUSH_MASTER_TOKEN SPL_PUSH_MASTER_STATE
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
source "$APP_ROOT/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
LIB="${GATE_SLOT_LIB:-$PROJ_ROOT/lib/bash/funcs/gate-slot.func.sh}"
fails=0
pids=()
tmp_dir
# every process this test starts is stopped by its recorded pid, never a pattern
trap 'kill "${pids[@]}" 2>/dev/null; rm -rf "$T"' EXIT
export SPL_GATE_SLOT_DIR="$T/slots" SPL_GATE_SLOT_POLL=0.1 SPL_GATE_SLOTS=1
mkdir -p "$T/push"; echo tok-1 >"$T/push/push.token"
LAND=(SPL_GATE_SLOT_PRIO=land SPL_PUSH_MASTER_TOKEN=tok-1 SPL_PUSH_MASTER_STATE="$T/push")

has() { [[ -e "$T/$1" ]]; }
logs() { grep -q -- "$2" "$T/$1.log" 2>/dev/null; }

# holder <name>: takes the only slot, writes <name>.in, holds it until <name>.go
holder() {
  LIB="$LIB" D="$T" N="$1" SPOOL_AGENT_ID="x-$1" bash -c '
    . "$LIB"
    gate_slot_acquire "fake $N"
    touch "$D/$N.in"
    while [[ ! -e "$D/$N.go" ]]; do sleep 0.1; done
    gate_slot_release' >"$T/$1.log" 2>&1 &
  pids+=("$!")
  wait_event 20 has "$1.in" || fail "holder $1 never got the free slot"
}
# waiter <case> <name> [VAR=value]...: queues (waits for its "busy" line),
# then on the slot appends its name to order-<case> and releases
waiter() {
  local c="$1" name="$2"; shift 2
  env "$@" LIB="$LIB" D="$T" N="$name" C="$c" SPOOL_AGENT_ID="x-$name" bash -c '
    . "$LIB"
    gate_slot_acquire "fake $N"
    echo "$N" >>"$D/order-$C"
    gate_slot_release' >"$T/$c-$name.log" 2>&1 &
  pids+=("$!")
  wait_event 20 logs "$c-$name" 'busy' || fail "$c: waiter $name never queued: $(cat "$T/$c-$name.log")"
}
order() { paste -sd' ' "$T/order-$1" 2>/dev/null; }
count() { [[ "$(cat "$T/order-$1" 2>/dev/null | wc -l)" == "$2" ]]; }

# 1. the land waiter arrives 4th and is served 1st
holder h1
for w in a b c; do waiter 1 "$w"; done
waiter 1 L "${LAND[@]}"
touch "$T/h1.go"
wait_event 30 count 1 4 || fail "1: not every waiter got the slot: $(order 1)"
[[ "$(order 1)" == "L a b c" ]] && pass "1: the land waiter took the next free slot ahead of 3 earlier tickets (L a b c)" \
  || fail "1: served $(order 1), want L a b c (the land waiter waited behind earlier tickets)"
[[ "$(order 1 | tr ' ' '\n' | grep -vx L | paste -sd' ')" == "a b c" ]] \
  && pass "1: control: the non-land tickets kept arrival order (a b c)" || fail "1: control: non-land order broke: $(order 1)"
logs 1-L 'place 1 of 4 in line' && pass "1: the land waiter's wait line says place 1 of 4" \
  || fail "1: the land waiter's wait line: $(grep busy "$T/1-L.log")"
logs 1-L 'land turn' && pass "1: the land waiter's label names the land turn" || fail "1: no land-turn label: $(cat "$T/1-L.log")"

# 2. land waiters keep arrival order among themselves
holder h2
waiter 2 a
waiter 2 L1 "${LAND[@]}"
waiter 2 L2 "${LAND[@]}"
touch "$T/h2.go"
wait_event 30 count 2 3 || fail "2: not every waiter got the slot: $(order 2)"
[[ "$(order 2)" == "L1 L2 a" ]] && pass "2: two land waiters keep arrival order, both ahead of a (L1 L2 a)" \
  || fail "2: served $(order 2), want L1 L2 a"

# 3. a forged mark (no live push token) stays FIFO
holder h3
waiter 3 a
waiter 3 F SPL_GATE_SLOT_PRIO=land SPL_PUSH_MASTER_TOKEN=forged SPL_PUSH_MASTER_STATE="$T/push"
touch "$T/h3.go"
wait_event 30 count 3 2 || fail "3: not every waiter got the slot: $(order 3)"
[[ "$(order 3)" == "a F" ]] && pass "3: SPL_GATE_SLOT_PRIO=land without the push token queues FIFO (a F)" \
  || fail "3: served $(order 3), want a F (a forged mark jumped the line)"

# 4. the push worker marks a master push only. git is a PATH stub: the worker
# runs it through env(1), which never sees a shell function.
PM="$APP_ROOT/csi-spl-orc/src/bash/run/spl-push-master.func.sh"
mkdir -p "$T/bin"
printf '%s\n' '#!/usr/bin/env bash' \
  '[[ "$1" == push ]] && echo "prio=[${SPL_GATE_SLOT_PRIO-unset}]" >"$PUSH_STATE/seen"' \
  '[[ "$1" == rev-parse ]] && echo deadbeef' 'exit 0' >"$T/bin/git"
chmod +x "$T/bin/git"
prio_of() {  # <branch> -> the SPL_GATE_SLOT_PRIO the git push saw
  rm -f "$T/push/seen"
  PATH="$T/bin:$PATH" PM="$PM" PUSH_STATE="$T/push" SPL_GATE_SLOT_PRIO=stale bash -c '
    . "$PM" >/dev/null 2>&1
    _spl_push_master_git_push origin "$1" /dev/null deadbeef
    cat "$PUSH_STATE/seen"' _ "$1"
}
[[ "$(prio_of master)" == "prio=[land]" ]] && pass "4: a push to master carries SPL_GATE_SLOT_PRIO=land" \
  || fail "4: a push to master carries $(prio_of master)"
[[ "$(prio_of refs/heads/master)" == "prio=[land]" ]] && pass "4: refs/heads/master is master too" \
  || fail "4: refs/heads/master carries $(prio_of refs/heads/master)"
[[ "$(prio_of wip/c-1-x)" == "prio=[]" ]] && pass "4: a wip push carries it empty (an inherited mark is cleared)" \
  || fail "4: a wip push carries $(prio_of wip/c-1-x)"

# 5. the worker's own gate before the push (SPL-7697) is the land turn too:
# its slot waiters see the mark with a live token, which is gone after
mkdir -p "$T/wt/csi-spl-iac"
printf '%s\n' '#!/usr/bin/env bash' \
  'echo "prio=[${SPL_GATE_SLOT_PRIO-unset}] live=$([[ -n "${SPL_PUSH_MASTER_TOKEN:-}" && "$(cat "$SPL_PUSH_MASTER_STATE/push.token" 2>/dev/null)" == "$SPL_PUSH_MASTER_TOKEN" ]] && echo 1 || echo 0)"' \
  >"$T/wt/csi-spl-iac/run"
chmod +x "$T/wt/csi-spl-iac/run"
pregate_of() {  # <branch> -> what the gate saw, then whether the token is left
  rm -f "$T/push/push.token"
  PATH="$T/bin:$PATH" PM="$PM" PUSH_STATE="$T/push" PUSH_WT="$T/wt" SPL_PREPUSH_LOG_DIR="$T/pplog" bash -c '
    . "$PM" >/dev/null 2>&1
    _spl_push_master_pregate_run "$1" "$PUSH_STATE/gate.out" >/dev/null
    cat "$PUSH_STATE/gate.out"; [[ -e "$PUSH_STATE/push.token" ]] && echo token-left' _ "$1"
}
[[ "$(pregate_of master)" == "prio=[land] live=1" ]] && pass "5: the pre-push gate run of a master push is the land turn (mark + live token, token removed after)" \
  || fail "5: the master pre-gate saw: $(pregate_of master)"
[[ "$(pregate_of hand)" == "prio=[] live=1" ]] && pass "5: a pre-gate for any other branch carries the mark empty" \
  || fail "5: a non-master pre-gate saw: $(pregate_of hand)"

[[ "$fails" -eq 0 ]] || { echo "gate-slot-land-prio: $fails failure(s)"; exit 1; }
echo "gate-slot-land-prio: all passed"
