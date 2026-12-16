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
#   6. SPL-8120, a steady stream of land turns on 1, 2 and 3 slots: every
#      slot held, an ordinary waiter o queues, its ticket ages past
#      SPL_GATE_SLOT_AGE_MAX, then one land waiter arrives before each slot
#      frees: o takes the first freed slot (o L1 L2 ..)
#   7. control (SPL-7731 kept): the same stream with o younger than the bound
#      serves every land first and o never (L1 L2 ..), on 1, 2 and 3 slots;
#      and with the bound off (SPL_GATE_SLOT_AGE_MAX=0) an aged o waits too
#   8. the bound: SPL_GATE_SLOT_AGE_MAX, else cnf
#      env.prepush.gate_slot_age_max_s, else 1200; a bad value is a WARN
#   RED CONTROL: GATE_SLOT_LIB=<the lib before SPL-7731> -> 1 and 2 FAIL
#   (the land waiter waits behind the three earlier tickets).
#   GATE_SLOT_LIB=<the lib before SPL-8120> -> 6 and 8 FAIL (the aged o is
#   never served while land turns keep coming).
#------------------------------------------------------------------------------
# test-timeout: 300
set -uo pipefail
unset SPL_GATE_SLOT_HELD SPL_GATE_SLOTS GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_WAIT_MAX \
  SPL_GATE_SLOT_AGE_MAX SPL_GATE_SLOT_PRIO SPL_PUSH_MASTER_TOKEN SPL_PUSH_MASTER_STATE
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

# 6-7. a steady stream of land turns (SPL-8120). A stream waiter holds its
# slot until <name>.go, so each release frees exactly one slot.
swaiter() {  # <case> <name> [VAR=value]...: queues, then holds the slot it gets
  local c="$1" name="$2"; shift 2
  env "$@" LIB="$LIB" D="$T" N="$name" C="$c" SPOOL_AGENT_ID="x-$name" bash -c '
    . "$LIB"
    gate_slot_acquire "fake $N"
    echo "$N" >>"$D/order-$C"
    while [[ ! -e "$D/$C-$N.go" ]]; do sleep 0.1; done
    gate_slot_release' >"$T/$c-$name.log" 2>&1 &
  pids+=("$!")
}
# stream <case> <slots> <age bound> <backdate 0|1>: fills every slot, queues
# o, ages its ticket by an hour when asked, then <slots>+1 rounds of: a land
# waiter queues, the oldest holder releases, one waiter takes the slot.
# Leaves order-<case>; releases everything at the end. Every .go file is
# <case>-<name>.go, so no case reuses another's.
stream() {
  local c="$1" n="$2" age="$3" old="$4" r i held=() tk
  local E=(SPL_GATE_SLOTS="$n" SPL_GATE_SLOT_AGE_MAX="$age")
  for ((i = 1; i <= n; i++)); do
    env "${E[@]}" LIB="$LIB" D="$T" N="$c-h$i" SPOOL_AGENT_ID="x-$c-h$i" bash -c '
      . "$LIB"; gate_slot_acquire "fake $N"; touch "$D/$N.in"
      while [[ ! -e "$D/$N.go" ]]; do sleep 0.1; done; gate_slot_release' >"$T/$c-h$i.log" 2>&1 &
    pids+=("$!"); held+=("$c-h$i")
    wait_event 20 has "$c-h$i.in" || fail "$c: holder h$i never got a free slot"
  done
  swaiter "$c" "o" "${E[@]}"
  wait_event 20 logs "$c-o" 'busy' || fail "$c: o never queued: $(cat "$T/$c-o.log")"
  if (( old )); then
    tk="$(grep -l "fake o\$" "$SPL_GATE_SLOT_DIR"/q-[0-9]* 2>/dev/null | head -1)"
    [[ -n "$tk" ]] && touch -d "@$(( $(date +%s) - 3600 ))" "$tk" || fail "$c: no ticket for o to age"
  fi
  for ((r = 1; r <= n + 1; r++)); do
    swaiter "$c" "L$r" "${E[@]}" "${LAND[@]}"
    wait_event 20 logs "$c-L$r" 'busy' || fail "$c: L$r never queued: $(cat "$T/$c-L$r.log")"
    logs "$c-L$r" 'land turn' || fail "$c: L$r is no land turn: $(cat "$T/$c-L$r.log")"
    touch "$T/${held[0]}.go"; held=("${held[@]:1}")
    wait_event 30 count "$c" "$r" || fail "$c: round $r: no waiter took the freed slot: $(order "$c")"
    held+=("$c-$(tail -n 1 "$T/order-$c")")
  done
  touch "$T/$c-o.go"; for ((r = 1; r <= n + 1; r++)); do touch "$T/$c-L$r.go"; done
  for i in "${held[@]}"; do touch "$T/$i.go"; done
  wait_event 30 count "$c" "$((n + 2))" || fail "$c: the stream did not drain: $(order "$c")"
}
echo tok-1 >"$T/push/push.token"  # case 5 removed it, as the worker does
for n in 1 2 3; do
  stream "6n$n" "$n" 600 1
  [[ "$(order "6n$n" | cut -d' ' -f1)" == o ]] \
    && pass "6: $n slot(s): the aged ordinary waiter took the first freed slot ahead of a stream of land turns ($(order "6n$n"))" \
    || fail "6: $n slot(s): served $(order "6n$n"), want o first (starved behind the land stream)"
  stream "7n$n" "$n" 600 0
  want="$(seq 1 $((n + 1)) | sed 's/^/L/' | paste -sd' ') o"
  [[ "$(order "7n$n")" == "$want" ]] \
    && pass "7: control, $n slot(s): o younger than the bound waits behind every land turn ($want)" \
    || fail "7: control, $n slot(s): served $(order "7n$n"), want $want (SPL-7731 land-first lost)"
done
stream 7off 2 0 1
[[ "$(order 7off)" == "L1 L2 L3 o" ]] && pass "7: control: SPL_GATE_SLOT_AGE_MAX=0 turns it off (an aged o waits: L1 L2 L3 o)" \
  || fail "7: control: with the bound off, served $(order 7off), want L1 L2 L3 o"

# 8. the bound
amax() { env -u SPL_GATE_SLOT_AGE_MAX "$@" LIB="$LIB" bash -c '. "$LIB"; gate_slot_age_max' 2>"$T/amax.err"; }
printf 'env:\n  other:\n    gate_slot_age_max_s: 9\n  prepush:\n    gate_slots: 2\n    gate_slot_age_max_s: 900 # why\n' >"$T/age.yaml"
printf 'env:\n  prepush:\n    gate_slots: 2\n' >"$T/noage.yaml"
[[ "$(amax SPL_GATE_SLOT_AGE_MAX=45 SPL_GATE_SLOT_CNF="$T/age.yaml")" == 45 ]] && pass "8: SPL_GATE_SLOT_AGE_MAX wins" \
  || fail "8: SPL_GATE_SLOT_AGE_MAX=45 read as $(amax SPL_GATE_SLOT_AGE_MAX=45 SPL_GATE_SLOT_CNF="$T/age.yaml")"
[[ "$(amax SPL_GATE_SLOT_CNF="$T/age.yaml")" == 900 ]] && pass "8: cnf env.prepush.gate_slot_age_max_s sets it (not another block's key)" \
  || fail "8: cnf 900 read as $(amax SPL_GATE_SLOT_CNF="$T/age.yaml")"
[[ "$(amax SPL_GATE_SLOT_CNF="$T/noage.yaml")" == 1200 ]] && pass "8: no cnf row: 1200" \
  || fail "8: the default read as $(amax SPL_GATE_SLOT_CNF="$T/noage.yaml")"
[[ "$(amax SPL_GATE_SLOT_AGE_MAX=soon SPL_GATE_SLOT_CNF="$T/age.yaml")" == 900 ]] && grep -q 'WARN SPL_GATE_SLOT_AGE_MAX' "$T/amax.err" \
  && pass "8: a bad SPL_GATE_SLOT_AGE_MAX is a WARN, the cnf wins" || fail "8: a bad value: $(cat "$T/amax.err")"
[[ "$(amax)" == "$(awk '/^    gate_slot_age_max_s:/ { print $2; exit }' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")" ]] \
  && pass "8: the repo cnf reads $(amax)" || fail "8: the repo cnf reads $(amax)"

[[ "$fails" -eq 0 ]] || { echo "gate-slot-land-prio: $fails failure(s)"; exit 1; }
echo "gate-slot-land-prio: all passed"
