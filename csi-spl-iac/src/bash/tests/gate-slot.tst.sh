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
#   7. queue order (SPL-7338): 1 slot held, waiters a, b, c queued in that
#      order get it a, b, c in every one of GATE_SLOT_FIFO_N (20) reps; the
#      wait line names the waiter's place in line
#   8. a waiter killed while in line does not block the one behind it, and
#      its ticket is dropped
#   9. after SPL_GATE_SLOT_WAIT_MAX the run goes on without a slot and a
#      suite it starts does not queue again inside a 3 s part budget; the
#      release drops that marker
#  10. pre-push: a part that waited past its own budget for the slot still
#      runs (the budget starts once the slot is held)
#  11. SPL-7428: SPL_GATE_SLOT_ON_MAX=refuse at the cap returns 3, takes no
#      slot, exports no marker and drops its ticket; the holder keeps its
#      slot (CONTROL: case 9, the default, runs without a slot)
#  12. SPL-7913: the count per box: SPL_GATE_SLOTS, then box.env
#      SPOOL_BOX_GATE_SLOTS, then cnf gate_slots_by_box.<box>, then the
#      default; each source alone, the order, and a bad value (a WARN, the next
#      source wins); a cleared env (as through sudo) still reads box.env; two
#      gates on a box with 1 never run at once (CONTROL: on a box with no
#      count of its own both do)
#  13. SPL-8131: the count is read again on every wait pass: a waiter queued
#      at box.env 1 with slot 1 busy takes slot 2 once box.env says 2, slot 1
#      still held; lowered 2 -> 1 while waiting, the waiter takes slot 1 when
#      it frees, no ticket left; a cnf count that drops to 0 lets it go
#      without a slot
#   RED CONTROL: GATE_SLOT_LIB=<a copy whose take skips the flock> -> case 1
#   reads both gates in at once, FAIL. GATE_SLOT_LIB=<the lib before
#   SPL-7338> -> 7 and 9 FAIL (no queue order; a nested wait after the cap).
#------------------------------------------------------------------------------
# test-timeout: 300
set -uo pipefail
unset SPL_GATE_SLOT_HELD SPL_GATE_SLOTS GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_WAIT_MAX
# the box's own count and id never reach a case (SPL-7913)
unset SPOOL_DESK_BOX SPOOL_BOX_TAG SPOOL_TEST
export SPOOL_BOX_ENV=/dev/null
# a land's own gate runs this suite with its land mark and live token (SPL-7731)
unset SPL_GATE_SLOT_PRIO SPL_PUSH_MASTER_TOKEN SPL_PUSH_MASTER_STATE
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
  # the holder lines follow the "busy" line in a separate write: wait for them
  wait_event 20 logs b 'slot 1: x-a' && pass "1: the wait line names the holder (x-a)" \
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


# 7. queue order (SPL-7338): 1 slot held, waiters A, B, C arrive in that order
# (each after the one before is in line); the slot goes A, B, C, every time.
# quick <name> <rep> [VAR=value]...: takes a slot, appends its name to
# order-<rep>, releases.
quick() {
  local name="$1" rep="$2"; shift 2
  env "$@" SPL_GATE_SLOTS=1 LIB="$LIB" D="$T" N="$name" R="$rep" SPOOL_AGENT_ID="x-$name" bash -c '
    . "$LIB"
    gate_slot_acquire "fake $N"
    echo "$N" >>"$D/order-$R"
    gate_slot_release' >"$T/$name-$rep.log" 2>&1 &
  pids+=("$!")
}
qlogs() { grep -q -- "$2" "$T/$1.log" 2>/dev/null; }
ordered() { [[ "$(paste -sd' ' "$T/order-$1" 2>/dev/null)" == "a b c" ]]; }
done3() { [[ "$(cat "$T/order-$1" 2>/dev/null | wc -l)" == 3 ]]; }
reps="${GATE_SLOT_FIFO_N:-20}" good=0 badr=""
for ((r = 1; r <= reps; r++)); do
  gate "h$r" SPL_GATE_SLOTS=1
  wait_event 20 has "h$r.in" || { fail "7: rep $r: the holder never got the slot"; break; }
  for w in a b c; do
    quick "$w" "$r"
    wait_event 20 qlogs "$w-$r" 'busy' || fail "7: rep $r: waiter $w never queued: $(cat "$T/$w-$r.log")"
  done
  touch "$T/h$r.go"
  wait_event 30 done3 "$r" || fail "7: rep $r: not every waiter got the slot: $(paste -sd' ' "$T/order-$r" 2>/dev/null)"
  if ordered "$r"; then good=$((good + 1)); else badr+=" $r:$(paste -sd, "$T/order-$r")"; fi
done
[[ "$good" == "$reps" ]] && pass "7: the slot went a, b, c in arrival order in $good of $reps reps" \
  || fail "7: arrival order kept in $good of $reps reps (out of order:$badr)"
qlogs b-1 'place 2 of 2 in line' && pass "7: the wait line says the waiter's place (b: place 2 of 2)" \
  || fail "7: b's wait line has no place in line: $(cat "$T/b-1.log")"

# 8. a dead waiter does not block the line: x queues first, y second, x is
# killed; y gets the slot when it frees, and x's ticket is gone
gate dh SPL_GATE_SLOTS=1
wait_event 20 has dh.in || fail "8: the holder never got the slot"
gate x SPL_GATE_SLOTS=1; xpid="${pids[-1]}"
wait_event 20 logs x 'busy' || fail "8: x never queued: $(cat "$T/x.log")"
gate y SPL_GATE_SLOTS=1
wait_event 20 logs y 'busy' || fail "8: y never queued: $(cat "$T/y.log")"
{ kill -9 "$xpid"; wait "$xpid"; } 2>/dev/null
pid_gone "$xpid" || fail "8: x did not die"
touch "$T/dh.go"
wait_event 20 has y.in && pass "8: a dead waiter ahead does not block the next one" || fail "8: y never got the slot: $(cat "$T/y.log")"
noq() { ! compgen -G "$T/slots/q-[0-9]*" >/dev/null; }
wait_event 5 noq && pass "8: the dead waiter's ticket was dropped" || fail "8: tickets left: $(ls "$T/slots")"
touch "$T/y.go"; wait_event 20 has y.out || fail "8: y never ended"

# 9. after the cap (SPL_GATE_SLOT_WAIT_MAX) a run goes on without a slot, and
# a suite it starts does not wait again inside the part's timeout; release
# drops the marker, so the next part queues again.
gate ch SPL_GATE_SLOTS=1
wait_event 20 has ch.in || fail "9: the holder never got the slot"
SPL_GATE_SLOTS=1 SPL_GATE_SLOT_WAIT_MAX=4 LIB="$LIB" D="$T" bash -c '
  . "$LIB"
  gate_slot_acquire outer
  echo "held=${SPL_GATE_SLOT_HELD:-unset}"
  timeout 3 bash -c ". \"\$LIB\"; gate_slot_acquire inner; echo inner-ran" || echo "inner-rc=$?"
  gate_slot_release
  echo "after=${SPL_GATE_SLOT_HELD:-unset}"' >"$T/cap.log" 2>&1
logs cap 'running without a slot' || fail "9: control: the outer run never hit the cap: $(cat "$T/cap.log")"
logs cap 'inner-ran' && pass "9: the nested suite runs at once after the cap" \
  || fail "9: the nested suite waited again past a 3 s part budget: $(cat "$T/cap.log")"
logs cap 'after=unset' && pass "9: release drops the cap marker" || fail "9: the cap marker outlived the release: $(cat "$T/cap.log")"

# 10. pre-push: a part that waited longer than its own budget still runs (the
# budget starts once the slot is held); the holder plays a slow peer
SPL_GATE_SLOTS=1 LIB="$LIB" D="$T" SPOOL_AGENT_ID=x-slow bash -c '
  . "$LIB"; gate_slot_acquire slow; touch "$D/slow.in"; sleep 4; gate_slot_release' >"$T/slow.log" 2>&1 &
pids+=("$!")
touch "$T/ch.go"; wait_event 20 has ch.out || fail "9: the holder never ended"
wait_event 20 has slow.in || fail "10: the slow holder never got the slot"
SPL_GATE_SLOTS=1 LIB="$LIB" bash -c '. "$0"
  _pp_slot_take orc /x/tree
  echo "waited=$_PP_SLOT_WAIT"
  timeout 2 bash -c ". \"\$LIB\"; gate_slot_acquire \"orc suite\"; echo part-ran" || echo "part-rc=$?"
  _pp_slot_drop' "$PROJ_ROOT/src/bash/run/check-pre-push.func.sh" >"$T/part.log" 2>&1
w="$(sed -n 's/^waited=//p' "$T/part.log")"
[[ "${w:-0}" -ge 2 ]] || fail "10: control: the part waited ${w:-?}s, not past its 2 s budget: $(cat "$T/part.log")"
logs part 'part-ran' && pass "10: a part that waited ${w}s for its slot still runs inside a 2 s budget" \
  || fail "10: the part did not run after its wait: $(cat "$T/part.log")"
# 11. refuse at the cap (SPL-7428): rc 3, no slot, no marker, no ticket left
gate rf SPL_GATE_SLOTS=1
wait_event 20 has rf.in || fail "11: the holder never got the slot"
SPL_GATE_SLOTS=1 SPL_GATE_SLOT_WAIT_MAX=2 SPL_GATE_SLOT_ON_MAX=refuse LIB="$LIB" bash -c '
  . "$LIB"; gate_slot_acquire refusee; rc=$?
  echo "rc=$rc held=${SPL_GATE_SLOT_HELD:-unset} fd=${GATE_SLOT_FD:-none}"' >"$T/refuse.log" 2>&1
logs refuse 'rc=3 held=unset fd=none' && pass "11: refuse at the cap: rc 3, no slot, no marker" \
  || fail "11: refuse at the cap: $(cat "$T/refuse.log")"
logs refuse 'REFUSED refusee waited' && logs refuse 'slot 1: x-rf' && pass "11: the refusal names the wait and the holder" \
  || fail "11: the refusal line: $(cat "$T/refuse.log")"
wait_event 5 noq && pass "11: the refused waiter's ticket was dropped" || fail "11: tickets left: $(ls "$T/slots")"
touch "$T/rf.go"; wait_event 20 has rf.out || fail "11: the holder never ended"

# 12. the count per box (SPL-7913)
printf 'env:\n  other:\n    gate_slots_by_box:\n      boxa: 9\n  prepush:\n    gate_slots: 2\n    # a comment\n    gate_slots_by_box:\n      # why\n      boxa: 3 # crowded\n      boxa-2: 4\n      "boxq": "5"\n      boxz: 0\n      boxbad: lots\n    part_budget_s:\n      boxp: 7\n  box:\n    boxo: 6\n' >"$T/box.yaml"
printf 'env:\n  prepush:\n    gate_slots: 2\n    gate_slots_by_box: {boxf: 1, boxg: 3} # flow\n' >"$T/flow.yaml"
printf 'env:\n  prepush:\n    gate_slots: 2\n    gate_slots_by_box: {}\n' >"$T/empty.yaml"
printf 'SPOOL_BOX_TAG=boxa\nSPOOL_BOX_GATE_SLOTS=1\n' >"$T/box.env"
printf 'SPOOL_BOX_TAG=boxa\n' >"$T/tag.env"
bcnt() { cnt SPL_GATE_SLOT_CNF="$T/box.yaml" "$@" 2>"$T/cnt.err"; }
eq() {  # <want> <got> <what>
  [[ "$2" == "$1" ]] && pass "12: $3 reads $1" || fail "12: $3 read '$2', want $1"
}
warned() { grep -q -- "WARN $1 is " "$T/cnt.err" && pass "12: $1: a WARN names it" || fail "12: $1: no WARN: $(cat "$T/cnt.err")"; }
# each source alone, then the order
eq 5 "$(cnt SPL_GATE_SLOT_CNF="$T/empty.yaml" SPL_GATE_SLOTS=5)" "source 1 alone (SPL_GATE_SLOTS)"
eq 1 "$(cnt SPL_GATE_SLOT_CNF="$T/empty.yaml" SPOOL_BOX_ENV="$T/box.env")" "source 2 alone (box.env)"
eq 3 "$(bcnt SPOOL_BOX_ENV="$T/tag.env")" "source 3 alone (the cnf row, the tag from box.env)"
eq 2 "$(bcnt SPOOL_BOX_TAG=boxn)" "no source (a box with no count of its own)"
eq 5 "$(bcnt SPOOL_BOX_ENV="$T/box.env" SPL_GATE_SLOTS=5)" "SPL_GATE_SLOTS over box.env and the cnf row"
eq 0 "$(bcnt SPOOL_BOX_ENV="$T/box.env" SPL_GATE_SLOTS=0)" "SPL_GATE_SLOTS=0 (off) over box.env"
eq 1 "$(bcnt SPOOL_BOX_ENV="$T/box.env")" "box.env over the cnf row"
eq 1 "$(env -i PATH="$PATH" HOME="$T" SPOOL_LIVE_ROOT="$T" SPL_GATE_SLOT_CNF="$T/box.yaml" bash -c '. "$0"; gate_slot_count' "$LIB")" \
  "a cleared env (as through sudo), the box's own box.env"
eq 3 "$(env -i PATH="$PATH" HOME="$T" SPOOL_TEST=1 SPOOL_LIVE_ROOT="$T" SPOOL_BOX_TAG=boxa SPL_GATE_SLOT_CNF="$T/box.yaml" bash -c '. "$0"; gate_slot_count' "$LIB")" \
  "SPOOL_TEST=1: the live box.env is not read"
eq 3 "$(bcnt SPOOL_BOX_ENV="$T/none.env" SPOOL_BOX_TAG=boxa)" "a missing box.env"
[[ ! -s "$T/cnt.err" ]] && pass "12: a missing box.env is no WARN" || fail "12: a missing box.env: $(cat "$T/cnt.err")"
if (( EUID != 0 )); then  # root reads a mode-000 file
  cp "$T/box.env" "$T/shut.env"; chmod 000 "$T/shut.env"
  eq 3 "$(bcnt SPOOL_BOX_ENV="$T/shut.env" SPOOL_BOX_TAG=boxa)" "a box.env this user cannot read"
  grep -q "WARN cannot read $T/shut.env" "$T/cnt.err" && pass "12: the unreadable box.env is a WARN" || fail "12: no WARN for the unreadable box.env: $(cat "$T/cnt.err")"
fi
# the forms of a box.env line
for f in 'SPOOL_BOX_GATE_SLOTS="1"' "SPOOL_BOX_GATE_SLOTS='1'" 'export SPOOL_BOX_GATE_SLOTS=1' $'SPOOL_BOX_GATE_SLOTS=1\r' $'SPOOL_BOX_GATE_SLOTS=4\nSPOOL_BOX_GATE_SLOTS=1'; do
  printf '%s' "$f" >"$T/form.env"; eq 1 "$(bcnt SPOOL_BOX_ENV="$T/form.env" SPOOL_BOX_TAG=boxa)" "box.env $(printf '%q' "$f")"
done
printf 'XSPOOL_BOX_GATE_SLOTS=1\nSPOOL_BOX_GATE_SLOTS_X=1\n#SPOOL_BOX_GATE_SLOTS=1\n' >"$T/form.env"
eq 3 "$(bcnt SPOOL_BOX_ENV="$T/form.env" SPOOL_BOX_TAG=boxa)" "a box.env with only look-alike keys"
# a bad value: a WARN, the next source wins
eq 1 "$(bcnt SPOOL_BOX_ENV="$T/box.env" SPL_GATE_SLOTS=two)" "a bad SPL_GATE_SLOTS, then box.env"; warned SPL_GATE_SLOTS
for v in 0 -1 1.5 two 01 100 '1 2'; do
  printf 'SPOOL_BOX_GATE_SLOTS=%s\n' "$v" >"$T/form.env"
  eq 3 "$(bcnt SPOOL_BOX_ENV="$T/form.env" SPOOL_BOX_TAG=boxa)" "a box.env value '$v', then the cnf row"; warned 'box.env SPOOL_BOX_GATE_SLOTS'
done
eq 2 "$(bcnt SPOOL_BOX_TAG=boxbad)" "a bad cnf row, then the default"; warned 'cnf gate_slots_by_box.boxbad'
eq 2 "$(bcnt SPOOL_BOX_TAG=boxz)" "a cnf row of 0, then the default"; warned 'cnf gate_slots_by_box.boxz'
printf 'SPOOL_BOX_GATE_SLOTS=\n' >"$T/form.env"
eq 3 "$(bcnt SPOOL_BOX_ENV="$T/form.env" SPOOL_BOX_TAG=boxa)" "an empty box.env value"
[[ ! -s "$T/cnt.err" ]] && pass "12: an empty value is no WARN" || fail "12: an empty value: $(cat "$T/cnt.err")"
# the cnf map
eq 4 "$(bcnt SPOOL_BOX_TAG=boxa-2)" "a box whose id starts with another's"
eq 5 "$(bcnt SPOOL_BOX_TAG=boxq)" "a quoted row"
eq 2 "$(bcnt SPOOL_BOX_TAG=box)" "a prefix of a row's id"
eq 2 "$(bcnt SPOOL_BOX_TAG=boxp)" "a key of the next map"
eq 2 "$(bcnt SPOOL_BOX_TAG=boxo)" "a key of the next section"
eq 1 "$(cnt SPL_GATE_SLOT_CNF="$T/flow.yaml" SPOOL_BOX_TAG=boxf)" "a one-line map"
eq 3 "$(cnt SPL_GATE_SLOT_CNF="$T/flow.yaml" SPOOL_BOX_TAG=boxg)" "a one-line map's second row"
eq 2 "$(cnt SPL_GATE_SLOT_CNF="$T/empty.yaml" SPOOL_BOX_TAG=boxa)" "an empty map"
# the owner's counts, 2026-12-14 (t1 fe1786b9 msg ea5587d7): two boxes 3, one 5,
# each from its own box.env with the shipped empty map; a box with none = 2
for v in 3 5; do
  printf 'SPOOL_BOX_TAG=boxa\nSPOOL_BOX_GATE_SLOTS=%s\n' "$v" >"$T/own.env"
  eq "$v" "$(cnt SPL_GATE_SLOT_CNF="$T/empty.yaml" SPOOL_BOX_ENV="$T/own.env")" "the owner's count $v in box.env"
  eq 7 "$(cnt SPL_GATE_SLOT_CNF="$T/empty.yaml" SPOOL_BOX_ENV="$T/own.env" SPL_GATE_SLOTS=7)" "control: SPL_GATE_SLOTS over box.env $v"
done
eq 2 "$(cnt SPL_GATE_SLOT_CNF="$T/empty.yaml" SPOOL_BOX_ENV="$T/tag.env")" "an unknown box, the shipped empty map"

# two gates on one box, no SPL_GATE_SLOTS: <prefix> [VAR=value]...
two() {
  local p="$1"; shift
  gate "${p}1" "$@"; wait_event 20 has "${p}1.in" || fail "12: gate ${p}1 never started"
  gate "${p}2" "$@"
}
two ba SPOOL_BOX_ENV="$T/box.env" SPL_GATE_SLOT_CNF="$T/empty.yaml" SPL_GATE_SLOT_DIR="$T/slots-a"
wait_event 20 logs ba2 'all 1 gate slots of this box are busy' && ! has ba2.in &&
  pass "12: a box with 1: the second gate waits" || fail "12: a box with 1 ran two gates at once: $(cat "$T/ba2.log")"
touch "$T/ba1.go"; wait_event 20 has ba2.in && has ba1.out && pass "12: it starts once the first is done" || fail "12: gate ba2 never started"
touch "$T/ba2.go"; wait_event 20 has ba2.out || fail "12: gate ba2 never ended"
two bn SPOOL_BOX_TAG=boxn SPL_GATE_SLOT_CNF="$T/box.yaml" SPL_GATE_SLOT_DIR="$T/slots-n"
wait_event 20 has bn2.in && ! has bn1.out && pass "12: control: a box with no count runs two at once" || fail "12: control: gate bn2 waited: $(cat "$T/bn2.log")"
touch "$T/bn1.go" "$T/bn2.go"; wait_event 20 has bn2.out || fail "12: gate bn2 never ended"
# 13. the count is read again on every wait pass (SPL-8131), through the
# box.env and cnf seams of case 12; each part has its own slot dir
printf 'env:\n  prepush:\n    gate_slots: 2\n    gate_slots_by_box: {}\n' >"$T/live.yaml"
printf 'SPOOL_BOX_GATE_SLOTS=1\n' >"$T/live.env"
lv=(SPOOL_BOX_ENV="$T/live.env" SPL_GATE_SLOT_CNF="$T/live.yaml" SPL_GATE_SLOT_DIR="$T/slots-r")
gate ra "${lv[@]}"; wait_event 20 has ra.in || fail "13: gate ra never got the free slot"
gate rb "${lv[@]}"
wait_event 20 logs rb 'all 1 gate slots of this box are busy' && ! has rb.in \
  || fail "13: control: gate rb did not wait at a count of 1: $(cat "$T/rb.log")"
printf 'SPOOL_BOX_GATE_SLOTS=2\n' >"$T/live.env.new"; mv -f "$T/live.env.new" "$T/live.env"
wait_event 20 has rb.in && ! has ra.out && pass "13: a raise to 2 reaches the waiting run: it starts while slot 1 is still held" \
  || fail "13: the waiting run never took the raised slot: $(cat "$T/rb.log")"
# the holder record, not the "got" line: that one is printed only after a wait of 1 s or more
holds() { grep -q -- " x-$2 " "$T/slots-r/slot-$1.who" 2>/dev/null; }
logs rb 'is now 2 (was 1)' && holds 2 rb && holds 1 ra && pass "13: the waiter says the new count and holds slot 2, ra still slot 1" \
  || fail "13: the raise is not in the waiter's log: $(cat "$T/rb.log")"
touch "$T/ra.go" "$T/rb.go"; wait_event 20 has rb.out || fail "13: gate rb never ended"
# lowered while waiting: 2 held, a third waits, the count drops to 1
gate rc "${lv[@]}"; wait_event 20 has rc.in || fail "13: gate rc never started"
gate rd "${lv[@]}"; wait_event 20 has rd.in || fail "13: gate rd never started"
gate re "${lv[@]}"
wait_event 20 logs re 'all 2 gate slots of this box are busy' || fail "13: gate re never waited: $(cat "$T/re.log")"
printf 'SPOOL_BOX_GATE_SLOTS=1\n' >"$T/live.env.new"; mv -f "$T/live.env.new" "$T/live.env"
wait_event 20 logs re 'is now 1 (was 2)' || fail "13: the waiter never read the lower count: $(cat "$T/re.log")"
touch "$T/rc.go"
wait_event 20 has re.in && holds 1 re && pass "13: lowered to 1 while waiting, the waiter takes slot 1 when it frees" \
  || fail "13: the waiter was stranded after the lower count: $(cat "$T/re.log")"
noqr() { ! compgen -G "$T/slots-r/q-[0-9]*" >/dev/null; }
wait_event 5 noqr && pass "13: no ticket is left after the lower count" || fail "13: tickets left: $(ls "$T/slots-r")"
touch "$T/rd.go" "$T/re.go"; wait_event 20 has re.out || fail "13: gate re never ended"
# off while waiting: the cnf count drops to 0 (box.env takes 1..99 only)
lz=(SPOOL_BOX_ENV=/dev/null SPL_GATE_SLOT_CNF="$T/zero.yaml" SPL_GATE_SLOT_DIR="$T/slots-z")
printf 'env:\n  prepush:\n    gate_slots: 1\n' >"$T/zero.yaml"
gate za "${lz[@]}"; wait_event 20 has za.in || fail "13: gate za never got the free slot"
gate zb "${lz[@]}"
wait_event 20 logs zb 'all 1 gate slots of this box are busy' || fail "13: control: gate zb did not wait: $(cat "$T/zb.log")"
printf 'env:\n  prepush:\n    gate_slots: 0\n' >"$T/zero.yaml.new"; mv -f "$T/zero.yaml.new" "$T/zero.yaml"
wait_event 20 has zb.in && ! has za.out && logs zb 'off now (count 0)' && pass "13: a count of 0 while waiting lets the run go without a slot" \
  || fail "13: the waiter did not go at count 0: $(cat "$T/zb.log")"
noqz() { ! compgen -G "$T/slots-z/q-[0-9]*" >/dev/null; }
wait_event 5 noqz && pass "13: the off waiter's ticket was dropped" || fail "13: tickets left: $(ls "$T/slots-z")"
touch "$T/za.go" "$T/zb.go"; wait_event 20 has zb.out || fail "13: gate zb never ended"
[[ "$fails" -eq 0 ]] || { echo "gate-slot: $fails failure(s)"; exit 1; }
echo "gate-slot: all passed"
