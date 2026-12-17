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
#      refused (rc 3), so a stuck holder never makes it wait for ever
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
#  10. SPL-8277, aging, 1 slot, a land waiter joining every ~1.2 s:
#      (a) counting: with SPL_GATE_SLOT_AGE_SEC=3 the stream of 8 land turns
#      holds the review ticket r for at most 3 of them, r waits <= 6 s;
#      (b) below the age cut land still goes first (A=60 s: L, joining
#      after r, takes the free slot first); (c) RED CONTROL: age 0 (off),
#      the same stream holds r behind all 8 (the defect)
#  11. an aged review ticket never passes a land ticket older than it
#  12. N=3, R=1, 2 review holders: the reserve refuses the aged review
#      ticket, and a land waiter after it takes the free slot at once
#  13. the age cut's source: SPL_GATE_SLOT_AGE_SEC, else cnf
#      env.prepush.gate_slot_age_sec, else 1800; a bad env value WARNs
#   RED CONTROL: GATE_SLOT_LIB=<the lib before SPL-8277> -> 10a FAILs.
#   RED CONTROL: GATE_SLOT_LIB=<the lib before SPL-7731> -> 1 and 2 FAIL
#   (the land waiter waits behind the three earlier tickets);
#   GATE_SLOT_LIB=<the lib before SPL-8110> -> 6 FAILs (REFUSED at the cap).
#   GATE_SLOT_LIB=<the lib before SPL-8230> -> 8 FAILs (r takes the free slot).
#------------------------------------------------------------------------------
# test-timeout: 240
set -uo pipefail
unset SPL_GATE_SLOT_HELD SPL_GATE_SLOTS GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_WAIT_MAX \
  SPL_GATE_SLOT_PRIO SPL_PUSH_MASTER_TOKEN SPL_PUSH_MASTER_STATE SPL_GATE_SLOT_LAND_RESERVE SPL_GATE_SLOT_AGE_SEC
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

# 10-13. SPL-8277, aging: a non-land ticket older than A seconds
# (SPL_GATE_SLOT_AGE_SEC) is served ahead of the land tickets that joined
# after it. 1 slot, so the reserve plays no part (N <= R).
# held_o <case> <name> [VAR=value]...: a waiter that, on the slot, appends its
# name to order-<case>, writes <name>.in and holds it until <name>.go
held_o() {
  local c="$1" name="$2"; shift 2
  env "$@" LIB="$LIB" D="$T" N="$name" C="$c" SPOOL_AGENT_ID="x-$name" bash -c '
    . "$LIB"
    gate_slot_acquire "fake $N"
    echo "$N" >>"$D/order-$C"; touch "$D/$N.in"
    while [[ ! -e "$D/$N.go" ]]; do sleep 0.1; done
    gate_slot_release' >"$T/$c-$name.log" 2>&1 &
  pids+=("$!")
  wait_event 20 logs "$c-$name" 'busy' || fail "$c: waiter $name never queued: $(cat "$T/$c-$name.log")"
}
# stream <case> <age s>: the slot is held, the review waiter r queues, then a
# stream of 8 land waiters: each joins BEFORE the holder ends, so a land
# ticket newer than r waits at every free slot; each holds ~1.2 s. Sets
# STREAM_N, the number of land waiters served before r (no subshell: fail
# counts).
stream() {
  local c="$1" cur i t
  export SPL_GATE_SLOT_AGE_SEC="$2" SPL_GATE_SLOT_DIR="$T/slots$c"
  echo tok-1 >"$T/push/push.token"
  holder "h$c"
  waiter "$c" r
  held_o "$c" "${c}L1" "${LAND[@]}"
  cur="h$c"
  for i in 2 3 4 5 6 7 8 9; do
    (( i <= 8 )) && held_o "$c" "${c}L$i" "${LAND[@]}"
    t="$(now_ms)"; wait_event 20 past "$t" 1200 || true
    touch "$T/$cur.go"
    cur="${c}L$((i - 1))"
    wait_event 20 has "$cur.in" || fail "$c: $cur never got the slot: $(cat "$T/$c-$cur.log")"
  done
  touch "$T/$cur.go"
  wait_event 30 count "$c" 9 || fail "$c: not every waiter got the slot: $(order "$c")"
  STREAM_N="$(order "$c" | tr ' ' '\n' | grep -nx r | cut -d: -f1 | awk '{ print $1 - 1 }')"
}
waited_of() { grep -o 'got slot-[0-9]* after [0-9]*s' "$T/$1.log" | grep -o '[0-9]*s$' | tr -d s; }

# 10a. counting: with A=3 s and a land waiter joining every >= 1.2 s, the
# 3rd free slot comes >= 3.6 s after r joined, so r is served after at most
# 3 land turns (fewer when the setup itself took time), while later land
# turns still wait
stream 10 3; n10="${STREAM_N:-99}"
(( n10 <= 3 )) && pass "10a: a stream of 8 land turns held the aged review ticket for $n10 of them, then it went ahead of the rest ($(order 10))" \
  || fail "10a: the review ticket waited behind $n10 land turns despite the age cut: $(order 10)"
w10="$(waited_of 10-r)"
(( ${w10:-999} <= 6 )) && pass "10a: r waited ${w10}s, under A + 3 s" || fail "10a: r waited ${w10:-?}s, want <= 6 s"

# 10b. below the age cut land still goes first: A=60 s, r joins, then a land
# waiter; the first free slot goes to the land waiter
export SPL_GATE_SLOT_AGE_SEC=60 SPL_GATE_SLOT_DIR="$T/slots10b"
holder h10b
waiter 10b r
waiter 10b L "${LAND[@]}"
touch "$T/h10b.go"
wait_event 30 count 10b 2 || fail "10b: not every waiter got the slot: $(order 10b)"
[[ "$(order 10b)" == "L r" ]] && pass "10b: below the age cut the land waiter, joining after r, took the free slot first (L r)" \
  || fail "10b: served $(order 10b), want L r"

# 10c. RED CONTROL: A=0 (aging off) = the defect: the land stream holds r to
# the end, all 8 land turns go first
stream 10c 0; n10c="${STREAM_N:-99}"
(( n10c == 8 )) && pass "10c: control: with aging off the same stream held r behind all $n10c land turns (the defect)" \
  || fail "10c: control: with aging off r went after $n10c land turns, want 8: $(order 10c)"

# 11. an aged review ticket never passes a land ticket OLDER than it
export SPL_GATE_SLOT_AGE_SEC=2 SPL_GATE_SLOT_DIR="$T/slots11"
holder h11
held_o 11 L0 "${LAND[@]}"
waiter 11 r11
t11="$(now_ms)"; wait_event 20 past "$t11" 3200 || true
touch "$T/h11.go"
wait_event 20 has L0.in || fail "11: L0 never got the slot: $(cat "$T/11-L0.log")"
touch "$T/L0.go"
wait_event 20 count 11 2 || fail "11: not every waiter got the slot: $(order 11)"
[[ "$(order 11)" == "L0 r11" ]] && pass "11: the aged review ticket stayed behind the older land ticket (L0 r11)" \
  || fail "11: served $(order 11), want L0 r11"

# 12. with the reserve full (N=3, R=1, 2 review holders) an aged review
# ticket does not hold back a land waiter that joins after it
export SPL_GATE_SLOTS=3 SPL_GATE_SLOT_AGE_SEC=1 SPL_GATE_SLOT_DIR="$T/slots12"
holder h12a
holder h12b
waiter 12 r12
t12="$(now_ms)"; wait_event 20 past "$t12" 2200 || true
env "${LAND[@]}" LIB="$LIB" D="$T" SPOOL_AGENT_ID=x-L12 bash -c '
  . "$LIB"; gate_slot_acquire "fake L12"; echo L12 >>"$D/order-12"; gate_slot_release' >"$T/12-L12.log" 2>&1 &
pids+=("$!")
wait_event 20 count 12 1 || fail "12: the land waiter never got the reserved slot: $(cat "$T/12-L12.log")"
logs 12-L12 busy && fail "12: the land waiter waited behind the aged review ticket the reserve refuses" \
  || pass "12: the reserve refused the aged review ticket, and the land waiter after it took the free slot at once"
touch "$T/h12a.go"
wait_event 20 count 12 2 || fail "12: r12 never got a slot after a review holder ended: $(order 12)"
[[ "$(order 12)" == "L12 r12" ]] && pass "12: r12 got a slot once a review holder ended (L12 r12)" || fail "12: served $(order 12), want L12 r12"
touch "$T/h12b.go"
export SPL_GATE_SLOTS=1 SPL_GATE_SLOT_DIR="$T/slots"
unset SPL_GATE_SLOT_AGE_SEC

# 13. the age cut's source
age_of() { env "$@" LIB="$LIB" bash -c '. "$LIB"; _gs_age_sec' 2>"$T/13.err"; }
printf 'env:\n  prepush:\n    gate_slot_age_sec: 600 # ten minutes\n' >"$T/age.yaml"
[[ "$(age_of SPL_GATE_SLOT_CNF="$T/no-key.yaml")" == 1800 ]] && pass "13: a cnf without the key reads the default 1800 s" || fail "13: no key reads $(age_of SPL_GATE_SLOT_CNF="$T/no-key.yaml")"
[[ "$(age_of SPL_GATE_SLOT_CNF="$T/age.yaml")" == 600 ]] && pass "13: a cnf row of 600 reads 600" || fail "13: a cnf row of 600 reads $(age_of SPL_GATE_SLOT_CNF="$T/age.yaml")"
[[ "$(age_of SPL_GATE_SLOT_CNF="$T/age.yaml" SPL_GATE_SLOT_AGE_SEC=0)" == 0 ]] && pass "13: SPL_GATE_SLOT_AGE_SEC=0 (off) wins over the cnf" || fail "13: the env 0 did not win"
[[ "$(age_of SPL_GATE_SLOT_CNF="$T/age.yaml" SPL_GATE_SLOT_AGE_SEC=x)" == 600 ]] && grep -q WARN "$T/13.err" \
  && pass "13: a bad env value is ignored with a WARN, the cnf reads" || fail "13: a bad env value: $(cat "$T/13.err")"

[[ "$fails" -eq 0 ]] || { echo "gate-slot-land-prio: $fails failure(s)"; exit 1; }
echo "gate-slot-land-prio: all passed"
