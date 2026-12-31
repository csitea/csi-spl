#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: ONE orc-features run per box at a time, and its tests under
#          nice 19 + ionice -c3 (SPL-8572). On one box, one day: 6 gate STOPs
#          at load5 >= 20, each with both gate slots on the orc-features part.
#          Hermetic: its own gate-slot dir, a stub runner, PATH stubs.
#   1. the part runs its tests as `nice -n 19 ionice -c3 ...` (the PATH stubs
#      record the command line); the stub runner sees niceness 19 and the
#      idle I/O class; no ionice on the box: nice alone, said in one line
#   2. two gate runs on one box: the first holds the orc-features lock, the
#      second waits ("waiting for orc-features held by pid <first>") and
#      gets it only after the first drops it; the part's tests never inherit
#      the lock's fd
#   3. a holder that is gone while a leftover child keeps the lock's fd: the
#      next run takes it over (never kills the child)
#   4. a holder that stays: past PRE_PUSH_FEATURES_LOCK_WAIT_MAX the waiter
#      is refused (rc 3) and names the holder
#   5. through the gate's own take (_pp_slot_take orc-features, gate slots
#      on): the second run takes its gate slot, then waits for the lock
#      (slot first, SPL-8972), then runs only after the first: two plain
#      runs still serialise on the lock; CONTROL: another slot part (iac)
#      takes the third slot and never waits for that lock
#   6. SPL-8635, the line: holder H; waiter A (a feature gate) queues first,
#      L (a land turn: SPL_GATE_SLOT_PRIO=land with its live push token)
#      second, B (a feature gate) third; on the release the lock goes L, A, B
#      (land turn first, then first come), and each wait line names its place
#   7. SPL-8110 for the lock: a land waiter whose whole wait passes
#      PRE_PUSH_FEATURES_LOCK_WAIT_MAX while the line moves up within it at
#      each step keeps its place and takes the lock (rc 0, never REFUSED)
#   8. control: a land waiter that does not move up for the cap is refused
#      (rc 3), so a stuck holder never makes it wait for ever; and not before
#      the whole cap has passed (SPL-8743: on whole seconds a 4 s cap refused
#      after 3.2 s, and 7 went red on CI)
#   9. SPL-8972, the priority inversion: 3 slots, land reserve 1, both
#      plain slots held; plain run A queues for its orc-features part, then
#      land run B arrives: B takes the reserve slot and the lock and runs
#      while A still waits (A holds no lock while it waits for a slot); once
#      a plain slot frees and B is done, A runs
#      RED CONTROL: the func file of origin/master (lock, then slot) -> 9
#      FAIL (A holds the lock while it waits for a plain slot, B waits behind
#      it on the lock with the reserve slot free) and 5 FAIL (H waits for
#      the lock before it takes a slot)
#   0. the test's own ms clock (now_ms, for 7 and 8) is the shell's
#      EPOCHREALTIME, never date(1) (SPL-8805: uutils date 0.9..0.12 drops
#      the leading zeros of %3N, and 8 read a 2 s wait as 1429 ms on CI)
#   RED CONTROL: the func file before SPL-8635 -> 6, 7 FAIL (no line: the
#   pollers race; no place in the wait line; the land cap counts from arrival)
#------------------------------------------------------------------------------
# shellcheck disable=SC1091,SC2015,SC2317 # sourced libs, pass/fail chains, the trap's cleanup
# test-timeout: 180
set -uo pipefail
unset PRE_PUSH_SLOT_PARTS PRE_PUSH_FEATURES_LOCK PRE_PUSH_FEATURES_LOCK_WAIT_MAX SPL_PPF_LOCK_HELD SPL_GATE_SLOT_HELD \
  SPL_GATE_SLOT_PRIO SPL_PUSH_MASTER_TOKEN GITHUB_ACTIONS 2>/dev/null || true
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
# shellcheck source=../../../../csi-spl-orc/src/bash/tests/wait-event.inc.sh
source "$PROJ_ROOT/../csi-spl-orc/src/bash/tests/wait-event.inc.sh"

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1" "want '$2' got '$3'"; }

ROOT=$(mktemp -d)
KIDS=()
cleanup() { local p; for p in "${KIDS[@]}"; do kill "$p" 2>/dev/null; done; rm -rf "$ROOT"; }
trap cleanup EXIT
do_log() { :; }
_pp_budget() { echo 60; }
# shellcheck source=../run/check-pre-push-features.func.sh
. "$PROJ_ROOT/src/bash/run/check-pre-push-features.func.sh"
export SPL_GATE_SLOT_DIR="$ROOT/slots" SPL_GATE_SLOT_REAL_DIR="$ROOT/real-slots" SPL_GATE_SLOT_POLL=0.1

T="$ROOT/tree"; F="$T/csi-spl-orc/src/bash/features"
mkdir -p "$F/alpha/tests" "$T/csi-spl-api/src/bash" "$ROOT/bin"
printf 'exit 0\n' >"$F/alpha/tests/test-alpha.sh"
# the stub runner: its niceness, I/O class and open lock fds
cat >"$F/run-ci-tests.sh" <<'EOF'
calls="$(cd "$(dirname "$0")" && pwd)/../../../../calls"
s="$(cat /proc/$$/stat)"; s="${s##*) }"
echo "NICE $(awk '{ print $17 }' <<<"$s")" >>"$calls"
echo "IOCLASS $(ionice -p $$ 2>/dev/null | cut -d: -f1)" >>"$calls"
echo "LOCKFDS $(find /proc/$$/fd -lname '*orc-features.lock*' 2>/dev/null | wc -l)" >>"$calls"
printf '%-55s %-11s %6.1f\n' "alpha/test-alpha.sh" PASS 1.0
EOF
real_nice="$(command -v nice)" real_ionice="$(command -v ionice)"
printf '#!/bin/sh\necho "STUB nice $*" >>"%s"\nexec %s "$@"\n' "$T/calls" "$real_nice" >"$ROOT/bin/nice"
printf '#!/bin/sh\necho "STUB ionice $*" >>"%s"\nexec %s "$@"\n' "$T/calls" "$real_ionice" >"$ROOT/bin/ionice"
chmod +x "$ROOT/bin/nice" "$ROOT/bin/ionice"

# 1
_PPF_FEATS="alpha"; : >"$T/calls"
out="$(PATH="$ROOT/bin:$PATH" _pp_part_orc_features "$T")"; rc=$?
eq "1. the part passes" 0 "$rc"
grep -qx 'STUB nice -n 19 ionice -c3 env .*' "$T/calls" \
  && pass "1. the tests run as nice -n 19 ionice -c3 ..." || fail "1. nice -n 19 ionice -c3" "$(cat "$T/calls")"
eq "1. the runner runs at niceness 19" "NICE 19" "$(grep '^NICE' "$T/calls")"
eq "1. the runner runs in the idle I/O class" "IOCLASS idle" "$(grep '^IOCLASS' "$T/calls")"
: >"$T/calls"
out="$(PATH="$ROOT/bin:$PATH" _PPF_IONICE="$ROOT/no-such-ionice" _pp_part_orc_features "$T")"; rc=$?
eq "1. no ionice: the part still passes" 0 "$rc"
grep -q '^STUB nice -n 19 env ' "$T/calls" && ! grep -q 'STUB ionice -c3' "$T/calls" \
  && pass "1. no ionice: nice alone" || fail "1. no ionice: nice alone" "$(cat "$T/calls")"
grep -qx "orc-features: no $ROOT/no-such-ionice on this box -- the tests run under nice 19 only" <<<"$out" \
  && pass "1. no ionice: said in one line" || fail "1. no ionice: said in one line" "$out"

# 2: run A holds the lock until $ROOT/go-a; run B waits for it
( _ppf_lock_take "$ROOT/tree-a" >"$ROOT/a.out"; echo "$BASHPID" >"$ROOT/a.held"
  : >"$T/calls"; _pp_part_orc_features "$T" >>"$ROOT/a.out"
  wait_event 60 test -e "$ROOT/go-a"; _ppf_lock_drop; echo dropped >>"$ROOT/a.out" ) &
KIDS+=($!)
wait_event 20 test -s "$ROOT/a.held" || fail "2. run A took the lock" "$(cat "$ROOT/a.out" 2>/dev/null)"
apid="$(cat "$ROOT/a.held" 2>/dev/null)"
wait_event 20 grep -q '^LOCKFDS' "$T/calls"
eq "2. the part's tests never inherit the lock's fd" "LOCKFDS 0" "$(grep '^LOCKFDS' "$T/calls")"
( _ppf_lock_take "$ROOT/tree-b" >"$ROOT/b.out"; echo "rc=$?" >"$ROOT/b.held"; _ppf_lock_drop ) &
KIDS+=($!)
wait_event 20 grep -q "^orc-features: waiting for orc-features held by pid $apid " "$ROOT/b.out" \
  && pass "2. run B says it waits for orc-features held by pid $apid" || fail "2. run B's waiting line" "$(cat "$ROOT/b.out" 2>/dev/null)"
[[ -e "$ROOT/b.held" ]] && fail "2. run B does not run beside run A" "$(cat "$ROOT/b.held")" \
  || pass "2. run B does not run beside run A"
: >"$ROOT/go-a"
wait_event 20 test -s "$ROOT/b.held"
eq "2. run B gets the lock once run A dropped it" "rc=0" "$(cat "$ROOT/b.held" 2>/dev/null)"
grep -q '^dropped$' "$ROOT/a.out" && pass "2. ... after run A's drop" || fail "2. after run A's drop" "$(cat "$ROOT/a.out")"
wait

# 3: holder C exits without a drop; its leftover child keeps the fd open
( _ppf_lock_take "$ROOT/tree-c" >/dev/null; sleep 300 & echo "$!" >"$ROOT/c.child"; exit 0 ) &
wait $!
child="$(cat "$ROOT/c.child")"; KIDS+=("$child")
[[ "$(find "/proc/$child/fd" -lname '*orc-features.lock*' 2>/dev/null | wc -l)" -ge 1 ]] \
  && pass "3. the leftover child holds the lock's fd" || fail "3. the leftover child holds the lock's fd" "pid $child"
out="$(PRE_PUSH_FEATURES_LOCK_WAIT_MAX=10 _ppf_lock_take "$ROOT/tree-d"; echo "rc=$?"; _ppf_lock_drop)"
grep -qx 'rc=0' <<<"$out" && pass "3. the next run takes over a gone holder's lock" || fail "3. take-over" "$out"
grep -q '^orc-features: took over the box.s orc-features lock: its holder is gone' <<<"$out" \
  && pass "3. ... and says so" || fail "3. says it took over" "$out"
kill -0 "$child" 2>/dev/null && pass "3. the leftover child is never killed" || fail "3. the child is never killed" "$child"

# 4: holder E stays; a waiter with a 1 s cap is refused
( _ppf_lock_take "$ROOT/tree-e" >/dev/null; echo "$BASHPID" >"$ROOT/e.held"; wait_event 60 test -e "$ROOT/go-e"; _ppf_lock_drop ) &
KIDS+=($!)
wait_event 20 test -s "$ROOT/e.held"; epid="$(cat "$ROOT/e.held")"
out="$(PRE_PUSH_FEATURES_LOCK_WAIT_MAX=1 _ppf_lock_take "$ROOT/tree-f"; echo "rc=$?")"
grep -qx 'rc=3' <<<"$out" && pass "4. past the wait max the waiter is refused (rc 3)" || fail "4. refused rc 3" "$out"
grep -q "^orc-features: REFUSED waited [0-9]*s for orc-features held by pid $epid " <<<"$out" \
  && pass "4. ... naming the holder" || fail "4. names the holder" "$out"
kill -0 "$epid" 2>/dev/null && pass "4. the holder is never killed" || fail "4. holder alive" "$epid"
: >"$ROOT/go-e"; wait

# 6-8: the line (SPL-8635). w <case> <name> [VAR=value...]: a waiter that
# takes the lock, appends "<name> rc=<rc>" to order-<case>, holds it until
# go-<name>, then drops it
mkdir -p "$ROOT/push"; echo tok-6 >"$ROOT/push/push.token"
LAND=(SPL_GATE_SLOT_PRIO=land SPL_PUSH_MASTER_TOKEN=tok-6 SPL_PUSH_MASTER_STATE="$ROOT/push")
w() {
  local c="$1" n="$2"; shift 2
  # shellcheck disable=SC2163 # "$@" are VAR=value words
  ( (( $# )) && export "$@"
    _ppf_lock_take "$ROOT/tree-$n" >"$ROOT/$c-$n.out"; echo "$n rc=$?" >>"$ROOT/order-$c"
    wait_event 60 test -e "$ROOT/go-$n"; _ppf_lock_drop ) &
  KIDS+=($!)
}
waits() { wait_event 20 grep -q '^orc-features: waiting for' "$ROOT/$1.out" || fail "$1 never waits" "$(cat "$ROOT/$1.out" 2>/dev/null)"; }
rows() { [[ "$({ wc -l <"$ROOT/order-$1"; } 2>/dev/null)" -ge "$2" ]]; }
# the test's ms clock is the shell's own, never date(1): uutils date 0.9..0.12
# prints %3N of .045123456 s as 451, not 045 (0.13 and GNU: 045), so a wait
# that starts in the first 100 ms of a second reads short. 8 read 1429 ms
# for its 2 s cap on CI (wf 10 run 50718902012, an Ubuntu 26.04 runner, its
# date unchecked; SPL-8805); here, uutils 0.12 as date: 8 red 2 of 12
now_ms() { local t="${EPOCHREALTIME//[!0-9]/}"; echo "$((t / 1000))"; }
past() { (( $(now_ms) - $1 >= $2 )); }
# 0: the clock above never calls date: a stub date on PATH that prints 0
mkdir -p "$ROOT/bad-date"; printf '#!/bin/sh\necho 0\n' >"$ROOT/bad-date/date"; chmod +x "$ROOT/bad-date/date"
ms0="$(PATH="$ROOT/bad-date:$PATH" now_ms)"
(( ms0 / 1000 == EPOCHSECONDS || ms0 / 1000 + 1 == EPOCHSECONDS )) \
  && pass "0. the test's ms clock reads the shell's clock, never date(1)" || fail "0. the test's ms clock ignores date(1)" "$ms0 ms vs $EPOCHSECONDS s"

# 6
w 6 H; wait_event 20 rows 6 1
w 6 A; waits 6-A
w 6 L "${LAND[@]}"; waits 6-L
w 6 B; waits 6-B
grep -q 'A at place 1 of 1 in line' "$ROOT/6-A.out" && pass "6. A waits at place 1 of 1" || fail "6. A's place" "$(cat "$ROOT/6-A.out")"
grep -q 'L \[land turn\] at place 1 of 2 in line' "$ROOT/6-L.out" && pass "6. the land turn L goes ahead of A: place 1 of 2" \
  || fail "6. L's place" "$(cat "$ROOT/6-L.out")"
grep -q 'B at place 3 of 3 in line' "$ROOT/6-B.out" && pass "6. B waits behind L and A: place 3 of 3" || fail "6. B's place" "$(cat "$ROOT/6-B.out")"
touch "$ROOT/go-H" "$ROOT/go-A" "$ROOT/go-L" "$ROOT/go-B"
wait_event 30 rows 6 4 || fail "6. every waiter got the lock" "$(cat "$ROOT/order-6")"
eq "6. on the release the lock goes L (land turn), then A, then B (first come)" \
  "H rc=0,L rc=0,A rc=0,B rc=0" "$(paste -sd, "$ROOT/order-6")"
wait

# 7: H7 holds, land waiters L1 then L2 (cap 4 s); the line moves every ~2.5 s,
# so L2 waits ~5 s in all but never 4 s without moving up
w 7 H7; wait_event 20 rows 7 1
w 7 L1 "${LAND[@]}"; waits 7-L1
w 7 L2 "${LAND[@]}" PRE_PUSH_FEATURES_LOCK_WAIT_MAX=4; waits 7-L2
grep -q 'L2 \[land turn\] at place 2 of 2 in line' "$ROOT/7-L2.out" && pass "7. L2 queued at place 2 as a land turn" \
  || fail "7. L2's place" "$(cat "$ROOT/7-L2.out")"
t7="$(now_ms)"
for step in "H7 2" "L1 3"; do
  read -r go n <<<"$step"
  wait_event 20 past "$t7" 2500 || true
  : >"$ROOT/go-$go"
  wait_event 20 rows 7 "$n" || fail "7. the next waiter got the lock after $go" "$(cat "$ROOT/order-7")"
  t7="$(now_ms)"
done
eq "7. a land waiter that moved up within the cap at each step took the lock past its whole cap" \
  "H7 rc=0,L1 rc=0,L2 rc=0" "$(paste -sd, "$ROOT/order-7")"
grep -q REFUSED "$ROOT/7-L2.out" && fail "7. L2 never REFUSED" "$(cat "$ROOT/7-L2.out")" || pass "7. L2 never REFUSED"
: >"$ROOT/go-L2"; wait

# 8: control, nothing moves: a land waiter's cap of 2 s refuses it
w 8 H8; wait_event 20 rows 8 1
t8="$(now_ms)"
out="$(export "${LAND[@]}" PRE_PUSH_FEATURES_LOCK_WAIT_MAX=2; _ppf_lock_take "$ROOT/tree-L8"; echo "rc=$?")"
t8=$(( $(now_ms) - t8 ))
grep -qx 'rc=3' <<<"$out" && grep -q '^orc-features: REFUSED waited' <<<"$out" \
  && pass "8. control: a land waiter that does not move up for the cap is refused (rc 3)" || fail "8. stuck land waiter refused" "$out"
(( t8 >= 2000 )) && pass "8. ... not before its whole 2 s cap (${t8} ms)" || fail "8. refused before its whole 2 s cap" "${t8} ms"
: >"$ROOT/go-H8"; wait

# 5: the gate's own take, gate slots on (2 slots in its own dir)
# shellcheck source=../run/check-pre-push.func.sh
. "$PROJ_ROOT/src/bash/run/check-pre-push.func.sh"
do_log() { :; }
export SPL_GATE_SLOTS=3 PRE_PUSH_SLOT_SKIP_P50=0 SPL_GATE_SLOT_LAND_RESERVE=0  # no land reserve: the CONTROL part takes the third slot
( _pp_slot_take orc-features "$ROOT/tree-g" >"$ROOT/g.out"; echo "$BASHPID $SPL_GATE_SLOT_HELD" >"$ROOT/g.held"
  wait_event 60 test -e "$ROOT/go-g"; _pp_slot_drop ) &
KIDS+=($!)
wait_event 20 test -s "$ROOT/g.held"; read -r gpid gslot <"$ROOT/g.held"
[[ "$gslot" == "$ROOT/slots/slot-"* ]] && pass "5. run G holds a gate slot and the lock" || fail "5. run G holds a slot" "$(cat "$ROOT/g.held" "$ROOT/g.out")"
( _pp_slot_take orc-features "$ROOT/tree-h" >"$ROOT/h.out"; echo "rc=$? wait=$_PP_SLOT_WAIT" >"$ROOT/h.held"; _pp_slot_drop ) &
KIDS+=($!)
wait_event 20 grep -q "^orc-features: waiting for orc-features held by pid $gpid " "$ROOT/h.out" \
  && pass "5. run H waits for orc-features held by run G" || fail "5. run H waits" "$(cat "$ROOT/h.out" 2>/dev/null)"
eq "5. run H holds its gate slot while it waits for the lock (slot first, SPL-8972)" 2 \
  "$(grep -Lx '0 0 released' "$ROOT"/slots/slot-*.who 2>/dev/null | wc -l)"
out="$(_pp_slot_take iac "$ROOT/tree-i"; echo "rc=$?"; _pp_slot_drop)"
grep -qx 'rc=0' <<<"$out" && ! grep -q 'waiting for orc-features' <<<"$out" \
  && pass "5. CONTROL: an iac part takes the free slot, no lock wait" || fail "5. CONTROL: iac" "$out"
[[ -e "$ROOT/h.held" ]] && fail "5. run H does not run beside run G" "$(cat "$ROOT/h.held")" \
  || pass "5. run H does not run beside run G"
: >"$ROOT/go-g"
wait_event 20 test -s "$ROOT/h.held"
grep -qE '^rc=0 wait=[0-9]+$' "$ROOT/h.held" && pass "5. run H takes its turn once run G dropped the lock" \
  || fail "5. run H runs after G" "$(cat "$ROOT/h.held" 2>/dev/null)"
wait

# 9: SPL-8972. Plain holders P1 P2 fill the 2 plain slots (3 slots, reserve 1)
export SPL_GATE_SLOT_DIR="$ROOT/slots9" SPL_GATE_SLOTS=3 SPL_GATE_SLOT_LAND_RESERVE=1
# shellcheck source=../../../lib/bash/funcs/gate-slot.func.sh
. "$PROJ_ROOT/lib/bash/funcs/gate-slot.func.sh"
for n in P1 P2; do
  ( gate_slot_acquire "fake $n" >/dev/null; touch "$ROOT/$n.in"; wait_event 60 test -e "$ROOT/go-$n"; gate_slot_release ) &
  KIDS+=($!)
  wait_event 20 test -e "$ROOT/$n.in" || fail "9. holder $n got a plain slot"
done
# r9 <name> [VAR=value...]: the gate's take of orc-features; "rc=<rc>" to
# <name>.held, holds slot and lock until go-<name>, then drops them
r9() {
  local n="$1"; shift
  # shellcheck disable=SC2163 # "$@" are VAR=value words
  ( (( $# )) && export "$@"
    _pp_slot_take orc-features "$ROOT/tree-$n" >"$ROOT/$n.out"; echo "rc=$?" >"$ROOT/$n.held"
    wait_event 60 test -e "$ROOT/go-$n"; _pp_slot_drop ) &
  KIDS+=($!)
}
r9 A9
wait_event 20 grep -q 'A9 waits' "$ROOT/A9.out" && pass "9. plain run A waits: both plain slots are held" \
  || fail "9. plain run A waits for a plain slot" "$(cat "$ROOT/A9.out" 2>/dev/null)"
r9 B9 "${LAND[@]}"
if wait_event 20 test -s "$ROOT/B9.held"; then
  eq "9. land run B takes the reserve slot and the lock while plain run A waits" rc=0 "$(cat "$ROOT/B9.held")"
else
  fail "9. land run B runs on the free reserve slot, never behind A on the lock" "$(tail -n 2 "$ROOT/B9.out" 2>/dev/null)"
fi
[[ -e "$ROOT/A9.held" ]] && fail "9. A still waits while P1 P2 hold the plain slots" "$(cat "$ROOT/A9.held")" \
  || pass "9. A still waits while P1 P2 hold the plain slots"
: >"$ROOT/go-B9"; : >"$ROOT/go-P1"
wait_event 20 test -s "$ROOT/A9.held" && eq "9. A runs once a plain slot is free and B dropped the lock" rc=0 "$(cat "$ROOT/A9.held")" \
  || fail "9. A runs once a plain slot is free" "$(tail -n 2 "$ROOT/A9.out" 2>/dev/null)"
: >"$ROOT/go-A9"; : >"$ROOT/go-P2"
wait

echo "-- check-pre-push-features-lock.tst.sh: $fails failed"
[[ "$fails" -eq 0 ]]
