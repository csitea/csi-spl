#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7125 -- the box's gate slots (lib/bash/funcs/gate-slot.func.sh):
#          at most N heavy test-gate runs at once, the rest wait.
#   1. N=1, two fake gates: the second waits while the first holds the slot
#      (its wait line names the holder), and starts only after the first ends
#   2. a holder that died while a process it started still holds the lock
#      fd: the next gate reclaims the slot (the orphan's lock no longer counts)
#   3. a holder that released while its orphan still holds the fd: reclaimed
#   4. no slot taken: SPL_GATE_SLOTS=0, CI (GITHUB_ACTIONS=true), and under a
#      gate that already holds one (SPL_GATE_SLOT_HELD) -- each starts at once
#      while the only slot is busy
#   5. the count: SPL_GATE_SLOTS, else cnf env.prepush.gate_slots (the repo's
#      cnf reads 2), else 2
#   6. pre-push: a heavy part (orc) takes a slot, a cheap one (hygiene) none
#   RED CONTROL: GATE_SLOT_LIB=<a copy whose take skips the flock> -> case 1
#   reads both gates in at once, FAIL.
#------------------------------------------------------------------------------
set -uo pipefail
unset SPL_GATE_SLOT_HELD SPL_GATE_SLOTS GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_WAIT_MAX
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
source "$APP_ROOT/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
LIB="${GATE_SLOT_LIB:-$PROJ_ROOT/lib/bash/funcs/gate-slot.func.sh}"
fails=0
pids=()
tmp_dir
# every process this test starts is stopped by its recorded pid, never a pattern
trap 'kill "${pids[@]}" 2>/dev/null; rm -rf "$T"' EXIT
export SPL_GATE_SLOT_DIR="$T/slots" SPL_GATE_SLOT_POLL=0.1

# gate <name> [VAR=value]...: a fake gate in the background. It takes a slot,
# writes <name>.in, waits for <name>.go, writes <name>.out and ends.
gate() {
  local name="$1"; shift
  env "$@" LIB="$LIB" D="$T" N="$name" SPOOL_AGENT_ID="x-$name" bash -c '
    . "$LIB"
    gate_slot_acquire "fake $N"
    touch "$D/$N.in"
    while [[ ! -e "$D/$N.go" ]]; do sleep 0.1; done
    touch "$D/$N.out"
    gate_slot_release' >"$T/$name.log" 2>&1 &
  pids+=("$!")
}
has() { [[ -e "$T/$1" ]]; }
logs() { grep -q -- "$2" "$T/$1.log" 2>/dev/null; }

# 1. serialize at N=1
gate a SPL_GATE_SLOTS=1
wait_event 20 has a.in || fail "1: gate a never got the free slot"
gate b SPL_GATE_SLOTS=1
if wait_event 20 logs b 'busy'; then
  if has b.in; then fail "1: gate b got in while gate a held the only slot"
  else pass "1: gate b waits while gate a holds the only slot"; fi
  logs b 'slot 1: x-a' && pass "1: the wait line names the holder (x-a)" \
    || fail "1: the wait line does not name the holder: $(cat "$T/b.log")"
else
  fail "1: gate b never waited (both in at once?): a.in=$(has a.in && echo y) b.in=$(has b.in && echo y)"
fi
touch "$T/a.go"
wait_event 20 has b.in && pass "1: gate b starts once gate a is done" || fail "1: gate b never started"
has a.out && pass "1: gate a ended before gate b started" || fail "1: gate a had not ended"
touch "$T/b.go"; wait_event 20 has b.out || fail "1: gate b never ended"

# holder <name> <release 0|1>: takes the only slot, starts an orphan that keeps
# its fd (the orphan's pid goes to <name>.orphan), then exits (released or not)
holder() {
  SPL_GATE_SLOTS=1 LIB="$LIB" D="$T" N="$1" R="$2" SPOOL_AGENT_ID="x-$1" bash -c '
    . "$LIB"
    gate_slot_acquire "fake $N"
    sleep 300 & echo "$!" >"$D/$N.orphan"
    [[ "$R" == 1 ]] && gate_slot_release
    exit 0' >"$T/$1.log" 2>&1
  pids+=("$(cat "$T/$1.orphan")")
}
locked() { ! flock -n "$T/slots/slot-1" true; }

# 2. a dead holder whose orphan keeps the lock
holder dead 0
locked && pass "2: control: the orphan still holds slot 1's lock after its holder died" \
  || fail "2: control: slot 1 is not locked, the case proves nothing"
gate c SPL_GATE_SLOTS=1
wait_event 20 has c.in && pass "2: a dead holder's slot is reclaimed" || fail "2: gate c never got the slot: $(cat "$T/c.log")"
logs c 'reclaimed slot 1' && pass "2: the reclaim is logged" || fail "2: no reclaim line: $(cat "$T/c.log")"
touch "$T/c.go"; wait_event 20 has c.out || fail "2: gate c never ended"

# 3. a released holder whose orphan keeps the lock
holder rel 1
locked || fail "3: control: slot 1 is not locked after the release, the case proves nothing"
gate d SPL_GATE_SLOTS=1
wait_event 20 has d.in && pass "3: a released holder's slot is reclaimed" || fail "3: gate d never got the slot: $(cat "$T/d.log")"

# 4. the opt-outs start at once while gate d holds the only slot
gate e SPL_GATE_SLOTS=0
gate f SPL_GATE_SLOTS=1 GITHUB_ACTIONS=true
gate g SPL_GATE_SLOTS=1 SPL_GATE_SLOT_HELD="$T/slots/slot-1"
for n in e f g; do
  wait_event 20 has "$n.in" && pass "4: gate $n takes no slot and starts at once" || fail "4: gate $n waited: $(cat "$T/$n.log")"
done
gate h SPL_GATE_SLOTS=1
wait_event 20 logs h 'busy' && pass "4: control: a gate with no opt-out does wait" || fail "4: control: gate h did not wait"
touch "$T/d.go" "$T/e.go" "$T/f.go" "$T/g.go" "$T/h.go"
wait_event 20 has h.out || fail "4: gate h never ended"

# 5. the count
cnt() { env -u SPL_GATE_SLOTS "$@" bash -c '. "$0"; gate_slot_count' "$LIB"; }
printf 'env:\n  prepush:\n    gate_slots: 3\n    part_budget_s:\n      default: 300\n' >"$T/cnf.yaml"
[[ "$(cnt SPL_GATE_SLOT_CNF="$T/cnf.yaml")" == 3 ]] && pass "5: the cnf row sets the count" || fail "5: cnf gate_slots 3 read as $(cnt SPL_GATE_SLOT_CNF="$T/cnf.yaml")"
[[ "$(cnt SPL_GATE_SLOTS=5 SPL_GATE_SLOT_CNF="$T/cnf.yaml")" == 5 ]] && pass "5: SPL_GATE_SLOTS wins over the cnf" || fail "5: SPL_GATE_SLOTS did not win"
[[ "$(cnt SPL_GATE_SLOT_CNF="$T/none.yaml")" == 2 ]] && pass "5: no cnf row reads 2" || fail "5: no cnf row read $(cnt SPL_GATE_SLOT_CNF="$T/none.yaml")"
[[ "$(cnt)" == 2 ]] && pass "5: the repo cnf reads 2" || fail "5: the repo cnf reads $(cnt)"

# 6. pre-push: which parts take a slot
pp() {  # <part> -> the slot file the part held, or "none"
  SPL_GATE_SLOTS=1 bash -c '. "$0"; _pp_slot_take "$1" /x/tree; echo "${SPL_GATE_SLOT_HELD:-none}"; _pp_slot_drop' \
    "$PROJ_ROOT/src/bash/run/check-pre-push.func.sh" "$1" 2>&1 | tail -1
}
[[ "$(pp orc)" == "$T/slots/slot-1" ]] && pass "6: the orc part holds a slot" || fail "6: the orc part held: $(pp orc)"
[[ "$(pp hygiene)" == none ]] && pass "6: the hygiene part takes none" || fail "6: the hygiene part held: $(pp hygiene)"

[[ "$fails" -eq 0 ]] || { echo "gate-slot: $fails failure(s)"; exit 1; }
echo "gate-slot: all passed"
