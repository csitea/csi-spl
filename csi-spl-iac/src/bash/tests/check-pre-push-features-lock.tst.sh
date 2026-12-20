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
#      on): the second run waits for the lock, without a gate slot, then
#      runs; CONTROL: another slot part (iac) never waits for that lock
#   6. land turn first (SPL-8545): a land waiter (the push worker's live
#      token) and a non-land one wait for one holder; the land waiter gets
#      the lock first although it polls 50 times slower, the other's waiting
#      line names it, and its mark is gone after; CONTROL: a mark whose
#      waiter is gone blocks nobody and is dropped
#------------------------------------------------------------------------------
# shellcheck disable=SC1091,SC2015,SC2317 # sourced libs, pass/fail chains, the trap's cleanup
set -uo pipefail
unset PRE_PUSH_FEATURES_LOCK PRE_PUSH_FEATURES_LOCK_WAIT_MAX SPL_PPF_LOCK_HELD SPL_GATE_SLOT_HELD \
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

# 5: the gate's own take, gate slots on (2 slots in its own dir)
# shellcheck source=../run/check-pre-push.func.sh
. "$PROJ_ROOT/src/bash/run/check-pre-push.func.sh"
do_log() { :; }
export SPL_GATE_SLOTS=2 PRE_PUSH_SLOT_SKIP_P50=0 SPL_GATE_SLOT_LAND_RESERVE=0  # no land reserve: the CONTROL part takes the free slot
( _pp_slot_take orc-features "$ROOT/tree-g" >"$ROOT/g.out"; echo "$BASHPID $SPL_GATE_SLOT_HELD" >"$ROOT/g.held"
  wait_event 60 test -e "$ROOT/go-g"; _pp_slot_drop ) &
KIDS+=($!)
wait_event 20 test -s "$ROOT/g.held"; read -r gpid gslot <"$ROOT/g.held"
[[ "$gslot" == "$ROOT/slots/slot-"* ]] && pass "5. run G holds a gate slot and the lock" || fail "5. run G holds a slot" "$(cat "$ROOT/g.held" "$ROOT/g.out")"
( _pp_slot_take orc-features "$ROOT/tree-h" >"$ROOT/h.out"; echo "rc=$? wait=$_PP_SLOT_WAIT" >"$ROOT/h.held"; _pp_slot_drop ) &
KIDS+=($!)
wait_event 20 grep -q "^orc-features: waiting for orc-features held by pid $gpid " "$ROOT/h.out" \
  && pass "5. run H waits for orc-features held by run G" || fail "5. run H waits" "$(cat "$ROOT/h.out" 2>/dev/null)"
eq "5. run H holds no gate slot while it waits" 1 "$(grep -l "^$gpid " "$ROOT"/slots/slot-*.who 2>/dev/null | wc -l)"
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

# 6: holder J (not land); land waiter L polls every 5 s, waiter N every 0.1 s
unset SPL_GATE_SLOTS
mkdir -p "$ROOT/pm"; echo tok-6 >"$ROOT/pm/push.token"; : >"$ROOT/order"
( _ppf_lock_take "$ROOT/tree-j" >/dev/null; echo "$BASHPID" >"$ROOT/j.held"; wait_event 60 test -e "$ROOT/go-j"; _ppf_lock_drop ) &
KIDS+=($!)
wait_event 20 test -s "$ROOT/j.held"; jpid="$(cat "$ROOT/j.held")"
( SPL_GATE_SLOT_PRIO=land SPL_PUSH_MASTER_TOKEN=tok-6 SPL_PUSH_MASTER_STATE="$ROOT/pm" SPOOL_AGENT_ID=c-land \
  SPL_GATE_SLOT_POLL=5 _ppf_lock_take "$ROOT/tree-l" >"$ROOT/l.out"; echo "L rc=$?" >>"$ROOT/order"; _ppf_lock_drop ) &
KIDS+=($!)
wait_event 20 grep -q "^orc-features: waiting for orc-features held by pid $jpid " "$ROOT/l.out" \
  || fail "6. the land waiter waits for run J" "$(cat "$ROOT/l.out" 2>/dev/null)"
( _ppf_lock_take "$ROOT/tree-n" >"$ROOT/n.out"; echo "N rc=$?" >>"$ROOT/order"; _ppf_lock_drop ) &
KIDS+=($!)
wait_event 20 grep -q "^orc-features: waiting for orc-features held by pid $jpid " "$ROOT/n.out" \
  || fail "6. run N waits for run J" "$(cat "$ROOT/n.out" 2>/dev/null)"
grep -q "; the land turn of c-land goes first$" "$ROOT/n.out" \
  && pass "6. run N's waiting line names the land turn ahead of it" || fail "6. run N names the land turn" "$(cat "$ROOT/n.out")"
: >"$ROOT/go-j"
wait_event 30 test "$(wc -l <"$ROOT/order")" -ge 2
eq "6. the land waiter gets the lock before run N" "L rc=0|N rc=0" "$(paste -sd'|' "$ROOT/order")"
eq "6. no land mark is left once the land waiter took the lock" 0 "$(find "$ROOT/slots" -name 'orc-features.land-*' | wc -l)"
wait
echo "999999 0 c-gone tree-gone" >"$ROOT/slots/orc-features.land-999999"
out="$(PRE_PUSH_FEATURES_LOCK_WAIT_MAX=5 _ppf_lock_take "$ROOT/tree-o"; echo "rc=$?"; _ppf_lock_drop)"
grep -qx 'rc=0' <<<"$out" && ! grep -q 'land turn' <<<"$out" \
  && pass "6. CONTROL: a gone land waiter's mark blocks nobody" || fail "6. CONTROL: gone mark" "$out"
[[ -e "$ROOT/slots/orc-features.land-999999" ]] && fail "6. CONTROL: the gone mark is dropped" \
  || pass "6. CONTROL: the gone mark is dropped"

echo "-- check-pre-push-features-lock.tst.sh: $fails failed"
[[ "$fails" -eq 0 ]]
