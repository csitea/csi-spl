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
#   6. SPL-8110: a land waiter at place 3 whose whole wait passes
#      SPL_GATE_SLOT_WAIT_MAX, while the line moves up within the cap at each
#      step, keeps its place and takes the slot (rc 0, never REFUSED)
#   7. control: a land waiter that does not move up for the cap is still
#      refused (rc 3), so a stuck holder never makes it wait for ever;
#      7b (SPL-8853): a 2 s cap refuses no sooner than 2000 ms (the cap on
#      EPOCHREALTIME; on whole $SECONDS it refused after 1000..2000 ms)
#   8. SPL-8230, the land slot reserve, N=3, R=1 (the repo's cnf), 2 review
#      holders: (a) a review waiter r waits while the 3rd slot is free;
#      (b) land waiters L1 then L2 arriving after r each take that slot at
#      once; r gets a slot only once a review holder ends (L1 L2 r).
#      (c) RED CONTROL: SPL_GATE_SLOT_LAND_RESERVE=0 = the old behaviour, the
#      same review waiter takes the 3rd slot at once.
#      Cases 1-3 run with N=1 <= R: a 1-slot box keeps the old behaviour.
#   9. the reserve's source: SPL_GATE_SLOT_LAND_RESERVE, else cnf
#      env.prepush.gate_slot_land_reserve (the repo's cnf reads 1), else 1;
#      a bad env value is ignored with a WARN
#  10. SPL-9526, the reserve is lent, N=2, R=1: (a) no live push worker in the
#      lane root: a review run takes the kept place at once; (b) a live one
#      (its push-master lock in /proc/locks): the review waiter leaves it and
#      a land waiter after it goes first; (c) so does one in .retired/ today;
#      (d) no lane root (cannot be read): the reserve holds; (d2) so it does
#      while a held lock is behind a push-master, lifetime, lane or .retired
#      folder this user cannot enter; CONTROL: lent with that folder open and
#      no lock held, with a folder missing, and with an unreadable folder that
#      is no lane's; (e) N=3, R=2:
#      one lent place per box, the next review waiter waits
#  11. SPL-8277, a review check behind back-to-back land turns, N=1, a land
#      waiter always queued: (a) past the land age cut (2 s) it goes ahead of
#      the land turns that joined after it: at most 4 of 6 go first; (b) below
#      the cut land still goes first; (c) CONTROL: cut 0 (off), all 6 go first;
#      (d) it never passes a land turn that joined before it
#  12. the same on N=2, R=1, both slots held by land turns: the aged review
#      ticket r takes the first freed slot, ahead of the land waiter L; a second
#      aged one, r2, then finds the reserve kept, so L takes the next freed
#      slot at once, ahead of r2 (r L r2)
#  13. the land age cut's source: SPL_GATE_SLOT_LAND_AGE_SEC (never on the real
#      slot dir), else cnf env.prepush.gate_slot_land_age_sec, else 1800
#   RED CONTROL: GATE_SLOT_LIB=<the lib before SPL-7731> -> 1 and 2 FAIL
#   (the land waiter waits behind the three earlier tickets);
#   GATE_SLOT_LIB=<the lib before SPL-8110> -> 6 FAILs (REFUSED at the cap).
#   GATE_SLOT_LIB=<the lib before SPL-8230> -> 8 FAILs (r takes the free slot).
#   GATE_SLOT_LIB=<the lib before SPL-8853> -> 7b FAILs (refused early).
#   GATE_SLOT_LIB=<the lib before SPL-9526> -> 10a and 10e FAIL (never lent).
#   GATE_SLOT_LIB=<the lib before this SPL-8277 rule> -> 11a, 12 and 13 FAIL.
#   GATE_SLOT_LIB=<the lib of 55c806d22> -> the unreadable cases of 10d2 FAIL.
#------------------------------------------------------------------------------
# test-timeout: 180
set -uo pipefail
unset SPL_GATE_SLOT_HELD SPL_GATE_SLOTS GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_WAIT_MAX \
  SPL_GATE_SLOT_PRIO SPL_PUSH_MASTER_TOKEN SPL_PUSH_MASTER_STATE SPL_GATE_SLOT_LAND_RESERVE \
  SPL_GATE_SLOT_AGE_SEC SPL_GATE_SLOT_LAND_AGE_SEC
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
source "$APP_ROOT/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
LIB="${GATE_SLOT_LIB:-$PROJ_ROOT/lib/bash/funcs/gate-slot.func.sh}"
fails=0
pids=()
tmp_dir
# every process this test starts is stopped by its recorded pid, never a pattern
shut=() # folders a case makes unreadable: opened again before the cleanup
trap 'kill "${pids[@]}" 2>/dev/null; chmod 755 "${shut[@]}" 2>/dev/null; rm -rf "$T"' EXIT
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
# held <case> <name> [VAR=value]...: a waiter that, on the slot, writes
# <name>.in and holds it until <name>.go
held() {
  local c="$1" name="$2"; shift 2
  env "$@" LIB="$LIB" D="$T" N="$name" SPOOL_AGENT_ID="x-$name" bash -c '
    . "$LIB"
    gate_slot_acquire "fake $N"; echo "rc=$?"
    touch "$D/$N.in"
    while [[ ! -e "$D/$N.go" ]]; do sleep 0.1; done
    gate_slot_release' >"$T/$c-$name.log" 2>&1 &
  pids+=("$!")
  wait_event 20 logs "$c-$name" 'busy' || fail "$c: waiter $name never queued: $(cat "$T/$c-$name.log")"
}
# keeper <case> <name> [VAR=value]...: as held, but on the slot it also
# appends its name to order-<case>; it does not wait for the "busy" line
keeper() {
  local c="$1" name="$2"; shift 2
  env "$@" LIB="$LIB" D="$T" N="$name" C="$c" SPOOL_AGENT_ID="x-$name" bash -c '
    . "$LIB"
    gate_slot_acquire "fake $N"
    echo "$N" >>"$D/order-$C"; touch "$D/$C-$N.in"
    while [[ ! -e "$D/$C-$N.go" ]]; do sleep 0.1; done
    gate_slot_release' >"$T/$c-$name.log" 2>&1 &
  pids+=("$!")
}
queued() { wait_event 20 logs "$1-$2" 'busy' || fail "$1: waiter $2 never queued: $(cat "$T/$1-$2.log")"; }
# <t0 ms> <ms>: that much wall time has passed since t0 (the cap is time, so
# is this event). EPOCHREALTIME, not SECONDS: SECONDS is whole seconds, so a
# "3 s" step could be ~4 s against a cap that fires from ~4 s.
now_ms() { local t="${EPOCHREALTIME/[.,]/}"; echo "${t:0:-3}"; }
past() { (( $(now_ms) - $1 >= $2 )); }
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

# 6. SPL-8110: the line moves up every ~2.5 s, the land waiter's cap is 5 s
# and its whole wait ~7.5 s. Before, it was REFUSED at 5 s and its lane's next push
# joined at the back; now it keeps its place and takes the slot. Case 5 took
# the push token away: the land waiters need it live again.
echo tok-1 >"$T/push/push.token"
holder h6
held 6 L1 "${LAND[@]}"
held 6 L2 "${LAND[@]}"
held 6 L3 "${LAND[@]}" SPL_GATE_SLOT_WAIT_MAX=5 SPL_GATE_SLOT_ON_MAX=refuse
logs 6-L3 'place 3 of 3 in line' && logs 6-L3 'land turn' && pass "6: the capped land waiter queued at place 3, as a land turn" \
  || fail "6: L3's wait line: $(grep busy "$T/6-L3.log")"
t6="$(now_ms)"
for step in "h6 L1" "L1 L2" "L2 L3"; do
  read -r go next <<<"$step"
  wait_event 20 past "$t6" 2500 || true
  touch "$T/$go.go"
  wait_event 20 has "$next.in" || fail "6: $next never got the slot: $(cat "$T/6-$next.log")"
  t6="$(now_ms)"
done
logs 6-L3 'rc=0' && ! logs 6-L3 REFUSED && pass "6: a land waiter that moved up within the cap at each step kept its place and took the slot past its whole cap" \
  || fail "6: the land waiter was sent away while the line moved: $(grep -E 'REFUSED|rc=' "$T/6-L3.log")"
touch "$T/L3.go"

# 7. control: nothing moves (the holder keeps the slot), and the land waiter's
# cap of 2 s refuses it as before
holder h7
held 7 L4 "${LAND[@]}" SPL_GATE_SLOT_WAIT_MAX=2 SPL_GATE_SLOT_ON_MAX=refuse
wait_event 20 logs 7-L4 'rc=' || fail "7: L4 never returned: $(cat "$T/7-L4.log")"
logs 7-L4 'rc=3' && logs 7-L4 REFUSED && pass "7: control: a land waiter that does not move up for the cap is refused (rc 3)" \
  || fail "7: a stuck land waiter was not refused: $(cat "$T/7-L4.log")"
# 7b. SPL-8853: the cap is the whole cap. On whole $SECONDS it fired as soon
# as the clock crossed its 2nd second boundary, after 1000..2000 ms; on
# EPOCHREALTIME it fires no sooner than 2000 ms. $SECONDS ticks on the wall
# clock's second boundary, so L5 starts half way into a second: the old
# count then refuses at ~1500 ms every time, not only by chance
env "${LAND[@]}" LIB="$LIB" SPL_GATE_SLOT_WAIT_MAX=2 SPL_GATE_SLOT_ON_MAX=refuse SPOOL_AGENT_ID=x-L5 bash -c '
  . "$LIB"
  until [[ "${EPOCHREALTIME#*[.,]}" == [56]* ]]; do sleep 0.02; done
  a="${EPOCHREALTIME/[.,]/}"
  gate_slot_acquire "fake L5"; rc=$?; b="${EPOCHREALTIME/[.,]/}"
  echo "rc=$rc ms=$(( (b - a) / 1000 ))"' >"$T/7-L5.log" 2>&1 &
pids+=("$!")
wait_event 20 logs 7-L5 'rc=' || fail "7b: L5 never returned: $(cat "$T/7-L5.log")"
ms7="$(sed -n 's/^rc=3 ms=\([0-9]*\)$/\1/p' "$T/7-L5.log")"
[[ -n "$ms7" ]] && (( ms7 >= 2000 && ms7 < 4000 )) && pass "7b: a 2 s cap refused after its whole cap (${ms7} ms)" \
  || fail "7b: refused before its whole 2 s cap (or not at all): $(grep -E 'rc=' "$T/7-L5.log")"
touch "$T/h7.go" "$T/L4.go"

# 8. SPL-8230: the land slot reserve, N=3 and the repo cnf's R=1
export SPL_GATE_SLOTS=3 SPL_GATE_SLOT_DIR="$T/slots8"
echo tok-1 >"$T/push/push.token"  # the land waiters need the live token
holder h8a
holder h8b
waiter 8 r
waiter_land() {  # <name>: a land waiter; on the slot appends its name to order-8
  env "${LAND[@]}" LIB="$LIB" D="$T" N="$1" SPOOL_AGENT_ID="x-$1" bash -c '
    . "$LIB"
    gate_slot_acquire "fake $N"
    echo "$N" >>"$D/order-8"
    gate_slot_release' >"$T/8-$1.log" 2>&1 &
  pids+=("$!")
}
waiter_land L1
wait_event 20 count 8 1 || fail "8b: the land waiter L1 never got the free slot: $(cat "$T/8-L1.log")"
waiter_land L2
wait_event 20 count 8 2 || fail "8b: the land waiter L2 never got the free slot: $(cat "$T/8-L2.log")"
[[ "$(order 8)" == "L1 L2" ]] && pass "8a/8b: with 2 of 3 slots held by review runs the review waiter r waited, and land waiters L1, L2 arriving after it each took the free slot at once (L1 L2)" \
  || fail "8a/8b: served $(order 8), want L1 L2 (the review waiter took the land slot)"
logs 8-L1 'busy' && fail "8b: the land waiter L1 waited: $(cat "$T/8-L1.log")" || pass "8b: the land waiter took the slot without a wait"
touch "$T/h8a.go"
wait_event 30 count 8 3 || fail "8: r never got a slot after a review holder ended: $(order 8)"
[[ "$(order 8)" == "L1 L2 r" ]] && pass "8: r got a slot once a review holder ended (L1 L2 r)" || fail "8: served $(order 8), want L1 L2 r"
touch "$T/h8b.go"

# 8c. RED CONTROL: reserve 0 = the old behaviour, r takes the 3rd slot at once
export SPL_GATE_SLOT_DIR="$T/slots8c"
holder h8c
holder h8d
LIB="$LIB" D="$T" SPL_GATE_SLOT_LAND_RESERVE=0 SPOOL_AGENT_ID=x-r0 bash -c '
  . "$LIB"; gate_slot_acquire "fake r0"; echo r0 >>"$D/order-8c"; gate_slot_release' >"$T/8c-r0.log" 2>&1 &
pids+=("$!")
wait_event 20 count 8c 1 && pass "8c: control: SPL_GATE_SLOT_LAND_RESERVE=0, the review waiter took the 3rd slot at once" \
  || fail "8c: control: with reserve 0 the review waiter did not get the free slot: $(cat "$T/8c-r0.log")"
grep -q busy "$T/8c-r0.log" && fail "8c: control: with reserve 0 it waited" || true
touch "$T/h8c.go" "$T/h8d.go"
export SPL_GATE_SLOTS=1 SPL_GATE_SLOT_DIR="$T/slots"

# 9. the reserve's source
reserve_of() { env "$@" LIB="$LIB" bash -c '. "$LIB"; _gs_land_reserve' 2>"$T/9.err"; }
printf 'env:\n  prepush:\n    gate_slots: 3\n' >"$T/no-key.yaml"
printf 'env:\n  prepush:\n    gate_slot_land_reserve: 2\n' >"$T/two.yaml"
[[ "$(reserve_of)" == 1 ]] && pass "9: the repo's cnf reads gate_slot_land_reserve 1" || fail "9: the repo's cnf reads $(reserve_of)"
[[ "$(reserve_of SPL_GATE_SLOT_CNF="$T/two.yaml")" == 2 ]] && pass "9: a cnf row of 2 reads 2" || fail "9: a cnf row of 2 reads $(reserve_of SPL_GATE_SLOT_CNF="$T/two.yaml")"
[[ "$(reserve_of SPL_GATE_SLOT_CNF="$T/no-key.yaml")" == 1 ]] && pass "9: a cnf without the key reads the default 1" || fail "9: no key reads $(reserve_of SPL_GATE_SLOT_CNF="$T/no-key.yaml")"
[[ "$(reserve_of SPL_GATE_SLOT_CNF="$T/two.yaml" SPL_GATE_SLOT_LAND_RESERVE=0)" == 0 ]] && pass "9: SPL_GATE_SLOT_LAND_RESERVE=0 wins over the cnf" || fail "9: the env 0 did not win"
[[ "$(reserve_of SPL_GATE_SLOT_CNF="$T/two.yaml" SPL_GATE_SLOT_LAND_RESERVE=x)" == 2 ]] && grep -q WARN "$T/9.err" \
  && pass "9: a bad env value is ignored with a WARN, the cnf reads" || fail "9: a bad env value: $(reserve_of SPL_GATE_SLOT_CNF="$T/two.yaml" SPL_GATE_SLOT_LAND_RESERVE=x) $(cat "$T/9.err")"

# 10. SPL-9526: the reserve is lent while no landing on this box is released.
# N=2, R=1; the lane root holds an idle push worker's lock (c-001)
export SPL_GATE_SLOTS=2 SPL_GATE_SLOT_DIR="$T/slots10" SPL_GATE_SLOT_LANE_ROOT="$T/fleet"
mkdir -p "$T/fleet/c-001/lifetime/push-master" "$T/fleet/c-002/lifetime/push-master" \
  "$T/fleet/.retired/c-003.$(date -u +%Y%m%dT%H%M%SZ)/lifetime/push-master"
touch "$T/fleet/c-001/lifetime/push-master/lock"
holder h10a
holder h10b
has h10b.in && ! grep -q busy "$T/h10b.log" && pass "10a: no landing released: the review run took the kept place at once" \
  || fail "10a: it waited: $(cat "$T/h10b.log")"
touch "$T/h10b.go"
wait_event 20 bash -c 'grep -q "^0 0 released" "$0"/slot-*.who' "$SPL_GATE_SLOT_DIR" || fail "10a: h10b never released its slot"
# push_lock <lock>: a live push worker holds it (in /proc/locks) until <lock>.go
push_lock() {
  flock "$1" bash -c 'while [[ ! -e "$0.go" ]]; do sleep 0.1; done' "$1" &
  pids+=("$!")
  wait_event 20 bash -c '! flock -n "$0" true' "$1" || fail "10: $1 was never held"
}
# 10b: a landing released (c-002's worker holds its lock): the reserve holds,
# and a land waiter after the review waiter still goes first
push_lock "$T/fleet/c-002/lifetime/push-master/lock"
waiter 10b r
logs 10b-r '1 kept for land turns' && pass "10b: a live push worker: the review waiter leaves the kept place" || fail "10b: r's line: $(cat "$T/10b-r.log")"
env "${LAND[@]}" LIB="$LIB" D="$T" bash -c '. "$LIB"; gate_slot_acquire "fake L10"; echo L >>"$D/order-10b"; gate_slot_release' >"$T/10b-L.log" 2>&1 &
pids+=("$!")
wait_event 20 count 10b 1 && [[ "$(order 10b)" == L ]] && pass "10b: the land waiter took the kept place first" || fail "10b: served $(order 10b): $(cat "$T/10b-L.log")"
touch "$T/fleet/c-002/lifetime/push-master/lock.go"
wait_event 20 count 10b 2 && pass "10b: the worker ended: r took the place" || fail "10b: r never got the place: $(order 10b)"
# 10c: a worker whose lane retired today still counts
rl="$(echo "$T"/fleet/.retired/c-003.*/lifetime/push-master)/lock"
push_lock "$rl"
waiter 10c r
logs 10c-r 'kept for land turns' && pass "10c: a retired lane's live push worker: the reserve holds" || fail "10c: r's line: $(cat "$T/10c-r.log")"
touch "$rl.go"
wait_event 20 count 10c 1 || fail "10c: r never got the place"
# 10d: the signal cannot be read (no lane root): the reserve holds as before
waiter 10d r SPL_GATE_SLOT_LANE_ROOT="$T/no-such-root"
logs 10d-r 'kept for land turns' && pass "10d: the signal cannot be read: the reserve holds" || fail "10d: r's line: $(cat "$T/10d-r.log")"
touch "$T/h10a.go"
wait_event 20 count 10d 1 || fail "10d: r never got a slot"
# 10d2: a folder on the way to a held lock cannot be entered: the reserve
# holds (rc 0); the same tree with no lock held, or no such folder, lends (1)
released() { SPL_GATE_SLOT_LANE_ROOT="$T/shut" bash -c '. "$1"; _gs_land_released "$2"; echo $?' _ "$LIB" "$SPL_GATE_SLOT_DIR"; }
S="$T/shut"; R="$S/.retired/c-005.$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$S/c-004/lifetime/push-master" "$R/lifetime/push-master" "$S/c-006/lifetime" "$S/c-007" "$S/salvage"
touch "$S/c-004/lifetime/push-master/lock" "$R/lifetime/push-master/lock"
chmod 000 "$S/salvage"; shut+=("$S/salvage")
[[ "$(released)" == 1 ]] && pass "10d2: control: no lock held, folders missing, an unreadable folder that is no lane's: lent" \
  || fail "10d2: control: not lent, rc $(released)"
shut_case() { # <lock> <folder>...: rc 0 with each folder shut while the lock is held
  local lk="$1" p rc; shift
  push_lock "$lk"
  for p in "$@"; do
    shut+=("$p"); chmod 000 "$p"; rc="$(released)"; chmod 755 "$p"
    [[ "$rc" == 0 ]] && pass "10d2: unreadable ${p#"$S"/}: the reserve holds" || fail "10d2: unreadable ${p#"$S"/}: lent, rc $rc"
  done
  touch "$lk.go"
  wait_event 20 flock -n "$lk" true || fail "10d2: $lk was never released"
}
shut_case "$S/c-004/lifetime/push-master/lock" "$S/c-004/lifetime/push-master" "$S/c-004/lifetime" "$S/c-004"
shut_case "$R/lifetime/push-master/lock" "$R/lifetime/push-master" "$S/.retired"
[[ "$(released)" == 1 ]] && pass "10d2: control: every folder open again, no lock held: lent" || fail "10d2: control: not lent at the end"
# 10e: one lent place per box: N=3, R=2, one review holder, a second takes
# the one lent place, a third waits
export SPL_GATE_SLOTS=3 SPL_GATE_SLOT_LAND_RESERVE=2 SPL_GATE_SLOT_DIR="$T/slots10e"
holder h10e
holder h10f
has h10f.in && pass "10e: the first lent place was taken" || fail "10e: no lent place: $(cat "$T/h10f.log")"
waiter 10e r
logs 10e-r '2 of 3 gate slots of this box are busy, 2 kept' && pass "10e: one lent place only: the next review waiter waits" || fail "10e: r's line: $(cat "$T/10e-r.log")"
touch "$T/h10e.go" "$T/h10f.go"
wait_event 20 count 10e 1 || fail "10e: r never got a slot"
export SPL_GATE_SLOTS=1 SPL_GATE_SLOT_DIR="$T/slots"; unset SPL_GATE_SLOT_LANE_ROOT SPL_GATE_SLOT_LAND_RESERVE

# 11. SPL-8277: land turns arrive back to back, so one always waits when the
# slot is freed. stream <case> <cut s>: h holds the slot, the review check r
# queues, then 6 land turns: each joins BEFORE the holder ends and holds the
# slot >= 700 ms. Sets STREAM_N, the land turns served before r
stream() {
  local c="$1" cur=h i t
  export SPL_GATE_SLOT_LAND_AGE_SEC="$2" SPL_GATE_SLOT_DIR="$T/slots$c"
  keeper "$c" h "${LAND[@]}"; wait_event 20 has "$c-h.in" || fail "$c: h never got the slot"
  waiter "$c" r
  keeper "$c" L1 "${LAND[@]}"; queued "$c" L1
  for i in 2 3 4 5 6 7; do
    (( i > 6 )) || { keeper "$c" "L$i" "${LAND[@]}"; queued "$c" "L$i"; }
    t="$(now_ms)"; wait_event 20 past "$t" 700 || true
    touch "$T/$c-$cur.go"; cur="L$((i - 1))"
    wait_event 20 has "$c-$cur.in" || fail "$c: $cur never got the slot: $(cat "$T/$c-$cur.log")"
  done
  touch "$T/$c-$cur.go"
  wait_event 20 count "$c" 8 || fail "$c: not every waiter got the slot: $(order "$c")"
  STREAM_N="$(order "$c" | tr ' ' '\n' | grep -v '^h$' | grep -nx r | cut -d: -f1)"
  STREAM_N=$(( ${STREAM_N:-99} - 1 ))
}
stream 11a 2
(( STREAM_N <= 4 )) && pass "11a: past the cut the review check went ahead of the later land turns, after $STREAM_N of 6 ($(order 11a))" \
  || fail "11a: the review check waited behind $STREAM_N of 6 back-to-back land turns: $(order 11a)"
stream 11c 0
(( STREAM_N == 6 )) && pass "11c: control: cut 0 (off), the same stream held it behind all 6 (the defect)" \
  || fail "11c: control: with the cut off it went after $STREAM_N land turns, want 6: $(order 11c)"
# 11b: below the cut; 11d: a land turn that joined before it
export SPL_GATE_SLOT_LAND_AGE_SEC=60 SPL_GATE_SLOT_DIR="$T/slots11b"
holder h11b
waiter 11b r
waiter 11b L "${LAND[@]}"
touch "$T/h11b.go"
wait_event 20 count 11b 2 || true
[[ "$(order 11b)" == "L r" ]] && pass "11b: below the cut the later land turn still goes first (L r)" || fail "11b: served $(order 11b), want L r"
export SPL_GATE_SLOT_LAND_AGE_SEC=1 SPL_GATE_SLOT_DIR="$T/slots11d"
holder h11d
waiter 11d L0 "${LAND[@]}"
waiter 11d r
t="$(now_ms)"; wait_event 20 past "$t" 1500 || true
waiter 11d L1 "${LAND[@]}"
touch "$T/h11d.go"
wait_event 20 count 11d 3 || true
[[ "$(order 11d)" == L0* ]] && pass "11d: the aged review check stayed behind the older land turn ($(order 11d))" || fail "11d: served $(order 11d), want L0 first"

# 12. two slots, one reserved, both held by land turns
export SPL_GATE_SLOTS=2 SPL_GATE_SLOT_DIR="$T/slots12"
keeper 12 H1 "${LAND[@]}"; keeper 12 H2 "${LAND[@]}"
wait_event 20 count 12 2 || fail "12: the land holders never got the slots"
rm -f "$T/order-12"
keeper 12 r; queued 12 r
keeper 12 r2; queued 12 r2
t="$(now_ms)"; wait_event 20 past "$t" 1500 || true
keeper 12 L "${LAND[@]}"; queued 12 L
touch "$T/12-H1.go"; wait_event 20 count 12 1 || true
[[ "$(order 12)" == r ]] && pass "12: the aged review check took the first freed slot, ahead of the later land turn" || fail "12: the first freed slot went to '$(order 12)', want r"
touch "$T/12-H2.go"; wait_event 20 count 12 2 || true
[[ "$(order 12)" == "r L" ]] && pass "12: the land turn took the next freed slot: the reserve keeps the second aged review check out (r L)" || fail "12: served '$(order 12)', want r L"
touch "$T/12-r.go" "$T/12-L.go" "$T/12-r2.go"
wait_event 20 count 12 3 && pass "12: nobody is stuck ($(order 12))" || fail "12: not every waiter got a slot: $(order 12)"
export SPL_GATE_SLOTS=1 SPL_GATE_SLOT_DIR="$T/slots"; unset SPL_GATE_SLOT_LAND_AGE_SEC

# 13. the land age cut's source
cut_of() { env "$@" bash -c '. "$1"; _gs_age_sec "$2" land' _ "$LIB" "$SPL_GATE_SLOT_DIR" 2>"$T/13.err"; }
printf 'env:\n  prepush:\n    gate_slot_age_sec: 5\n    gate_slot_land_age_sec: 600\n' >"$T/age.yaml"
[[ "$(cut_of SPL_GATE_SLOT_CNF="$T/no-key.yaml")" == 1800 ]] && pass "13: a cnf without the key reads 1800 s" || fail "13: no key reads '$(cut_of SPL_GATE_SLOT_CNF="$T/no-key.yaml")'"
[[ "$(cut_of SPL_GATE_SLOT_CNF="$T/age.yaml")" == 600 ]] && pass "13: a cnf row of 600 reads 600" || fail "13: the cnf row reads '$(cut_of SPL_GATE_SLOT_CNF="$T/age.yaml")'"
[[ "$(cut_of SPL_GATE_SLOT_CNF="$T/age.yaml" SPL_GATE_SLOT_LAND_AGE_SEC=0)" == 0 ]] && pass "13: 0 (off) wins over the cnf" || fail "13: the env 0 did not win"
[[ "$(cut_of SPL_GATE_SLOT_CNF="$T/age.yaml" SPL_GATE_SLOT_LAND_AGE_SEC=x)" == 600 ]] && grep -q WARN "$T/13.err" \
  && pass "13: a bad value is ignored with a WARN" || fail "13: a bad value: $(cat "$T/13.err")"
[[ "$(SPL_GATE_SLOT_CNF="$T/age.yaml" SPL_GATE_SLOT_LAND_AGE_SEC=1 bash -c '. "$1"; _gs_age_sec /var/tmp/csi-spl-gate-slots land' _ "$LIB")" == 600 ]] \
  && pass "13: on the real slot dir a variable does not move a check past land turns early" || fail "13: the variable counted on the real slot dir"

[[ "$fails" -eq 0 ]] || { echo "gate-slot-land-prio: $fails failure(s)"; exit 1; }
echo "gate-slot-land-prio: all passed"
