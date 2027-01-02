#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8958 -- a lane whose gate waits for a box gate slot or the
#          orc-features lock reads wait-gate on the fleet lane map, and its
#          phase from before the wait comes back when the gate starts
#          (lib/bash/funcs/gate-slot.func.sh _gs_phase). The writer is a stub
#          (SPL_GATE_SLOT_PHASE_CMD) with do_spl_lane_phase's contract: it logs
#          LANE_AGENT LANE_PHASE LANE_PHASE_IF, and a write with LANE_PHASE_SAVE
#          puts the replaced phase (wait-land here) in that file.
#   1. N=1: a holder takes the free slot and writes no phase; a waiter
#      (SPOOL_AGENT_ID=c-101) writes wait-gate once while it waits, and when
#      it gets the slot puts wait-land back with LANE_PHASE_IF=wait-gate; the
#      saved file is gone. RED on master: no writer call at all.
#   2. the agent id comes from AGENT_ID when SPOOL_AGENT_ID is unset
#   3. no write: no agent id; an id that is no agent id; SPL_GATE_SLOT_PHASE=0
#   4. SPL_GATE_SLOT_ON_MAX=refuse at the cap: wait-gate, then the saved
#      phase back, rc 3
#   5. a second waiter of the same lane while the first already wrote
#      wait-gate (the writer saw wait-gate: it saves nothing) restores nothing
#   6. the orc-features lock (_ppf_lock_take): a waiter behind a held lock
#      writes wait-gate, and the saved phase comes back when it takes it
#   7. a test with no writer of its own (_gs_in_test, no SPL_GATE_SLOT_PHASE_CMD)
#      calls no writer: a test never writes a real lane
#   8. SPL_GATE_SLOT_AGENT (do_spl_push_master's worker: it unsets AGENT_ID
#      for the hook, R7 a-052 W2): the agent id from it alone, and it wins
#      over AGENT_ID. RED: the lib of 29e4b88fec (no SPL_GATE_SLOT_AGENT) ->
#      8 FAILs, no writer call.
#   RED CONTROL: GATE_SLOT_LIB=<origin/master's lib> -> 1, 2, 4, 5 and 7 FAIL;
#   PPF_FILE=<origin/master's check-pre-push-features.func.sh in a copy of
#   the iac tree with this lib> -> 6 FAILs.
#------------------------------------------------------------------------------
# test-timeout: 120
set -uo pipefail
unset SPL_GATE_SLOT_HELD SPL_GATE_SLOTS GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_WAIT_MAX SPL_GATE_SLOT_ON_MAX
unset SPOOL_DESK_BOX SPOOL_BOX_TAG SPOOL_TEST SPOOL_AGENT_ID AGENT_ID SPL_GATE_SLOT_PHASE SPL_GATE_SLOT_AGENT
unset SPL_GATE_SLOT_PRIO SPL_PUSH_MASTER_TOKEN SPL_PUSH_MASTER_STATE SPL_PPF_LOCK_HELD PRE_PUSH_FEATURES_LOCK
export SPL_GATE_SLOT_LAND_RESERVE=0 SPOOL_BOX_ENV=/dev/null
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
source "$APP_ROOT/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
LIB="${GATE_SLOT_LIB:-$PROJ_ROOT/lib/bash/funcs/gate-slot.func.sh}"
PPF="${PPF_FILE:-$PROJ_ROOT/src/bash/run/check-pre-push-features.func.sh}"
fails=0
pids=()
tmp_dir
trap 'kill "${pids[@]}" 2>/dev/null; rm -rf "$T"' EXIT
export SPL_GATE_SLOT_DIR="$T/slots" SPL_GATE_SLOT_POLL=0.1 SPL_GATE_SLOTS=1

# the writer stub: one line per call; a save writes the replaced phase
cat >"$T/writer" <<'STUB'
#!/usr/bin/env bash
echo "$LANE_AGENT $LANE_PHASE if=${LANE_PHASE_IF:-} save=${LANE_PHASE_SAVE:+yes}" >>"$WRITER_LOG"
[[ -n "${LANE_PHASE_SAVE:-}" && "${WRITER_WAS:-wait-land}" != "$LANE_PHASE" ]] && echo "${WRITER_WAS:-wait-land}" >"$LANE_PHASE_SAVE"
exit 0
STUB
chmod +x "$T/writer"
export SPL_GATE_SLOT_PHASE_CMD="$T/writer"

# gate <name> [VAR=value]...: a fake gate in the background (gate-slot.tst.sh)
gate() {
  local name="$1"; shift
  env WRITER_LOG="$T/$name.calls" "$@" LIB="$LIB" D="$T" N="$name" bash -c '
    . "$LIB"
    gate_slot_acquire "fake $N"; echo "rc=$?" >"$D/$N.rc"
    touch "$D/$N.in"
    while [[ ! -e "$D/$N.go" ]]; do sleep 0.1; done
    gate_slot_release' >"$T/$name.log" 2>&1 &
  pids+=("$!")
}
has() { [[ -e "$T/$1" ]]; }
lines() { [[ -e "$T/$1.calls" ]] && wc -l <"$T/$1.calls" | tr -d ' ' || echo 0; }
calls() { cat "$T/$1.calls" 2>/dev/null; }

# 1. a waiter's wait-gate and its way back
gate a SPOOL_AGENT_ID=c-100
wait_event 20 has a.in || fail "1: gate a never got the free slot"
gate b SPOOL_AGENT_ID=c-101
wait_event 20 grep -qs wait-gate "$T/b.calls" || fail "1: the waiter wrote no wait-gate: $(calls b)"
[[ ! -e "$T/b.in" && -s "$T/slots/phase-c-101.prev" ]] &&
  pass "1a. the waiter wrote wait-gate while it waits and saved its phase" || fail "1a. in=$(has b.in && echo yes) calls=$(calls b)"
[[ "$(lines a)" == 0 ]] && pass "1b. the holder that never waited wrote no phase" || fail "1b. $(calls a)"
touch "$T/a.go"
wait_event 20 has b.in || fail "1: gate b never got the slot"
want=$'c-101 wait-gate if= save=yes\nc-101 wait-land if=wait-gate save='
[[ "$(calls b)" == "$want" && ! -e "$T/slots/phase-c-101.prev" ]] &&
  pass "1c. the gate started: wait-land back, only while wait-gate; the saved file is gone" || fail "1c. calls=$(calls b)"
touch "$T/b.go"

# 2. AGENT_ID
rm -rf "$T/slots" "$T"/*.in "$T"/*.go
gate a2
wait_event 20 has a2.in || fail "2: no slot"
gate b2 AGENT_ID=c-102
wait_event 20 grep -qs 'c-102 wait-gate' "$T/b2.calls" && pass "2. the agent id from AGENT_ID" || fail "2. $(calls b2)"
touch "$T/a2.go"; wait_event 20 has b2.in; touch "$T/b2.go"

# 3. no write
for v in "AGENT_ID=-" "SPOOL_AGENT_ID=BOX-0" "SPOOL_AGENT_ID=c-103 SPL_GATE_SLOT_PHASE=0"; do
  rm -rf "$T/slots" "$T"/*.in "$T"/*.go "$T"/c3*.calls
  gate a3
  wait_event 20 has a3.in || fail "3: no slot"
  # shellcheck disable=SC2086
  gate c3 $v
  wait_event 20 grep -q 'waits' "$T/c3.log" || fail "3 ($v): the waiter never waited"
  touch "$T/a3.go"; wait_event 20 has c3.in
  [[ "$(lines c3)" == 0 ]] && pass "3. no writer call with $v" || fail "3. ($v) $(calls c3)"
  touch "$T/c3.go"
done

# 4. refused at the cap
rm -rf "$T/slots" "$T"/*.in "$T"/*.go
gate a4
wait_event 20 has a4.in || fail "4: no slot"
gate b4 SPOOL_AGENT_ID=c-104 SPL_GATE_SLOT_WAIT_MAX=1 SPL_GATE_SLOT_ON_MAX=refuse
wait_event 20 has b4.in
want=$'c-104 wait-gate if= save=yes\nc-104 wait-land if=wait-gate save='
[[ "$(cat "$T/b4.rc")" == rc=3 && "$(calls b4)" == "$want" ]] &&
  pass "4. refused at the cap (rc 3): wait-gate, then the saved phase back" || fail "4. rc=$(cat "$T/b4.rc" 2>/dev/null) calls=$(calls b4)"
touch "$T/a4.go" "$T/b4.go"

# 5. the writer finds the row already wait-gate: nothing saved, nothing restored
rm -rf "$T/slots" "$T"/*.in "$T"/*.go
gate a5
wait_event 20 has a5.in || fail "5: no slot"
gate b5 SPOOL_AGENT_ID=c-105 WRITER_WAS=wait-gate
wait_event 20 grep -qs wait-gate "$T/b5.calls" || fail "5: no wait-gate"
touch "$T/a5.go"; wait_event 20 has b5.in
[[ "$(lines b5)" == 1 ]] && pass "5. a row already wait-gate: no save, no restore" || fail "5. $(calls b5)"
touch "$T/b5.go"

# 6. the orc-features lock
rm -rf "$T/slots" "$T"/*.in "$T"/*.go
lock() {
  local name="$1"; shift
  env WRITER_LOG="$T/$name.calls" "$@" PPF="$PPF" D="$T" N="$name" bash -c '
    do_log() { echo "$*"; }
    . "$PPF"
    _ppf_lock_take "$D/tree-$N"; echo "rc=$?" >"$D/$N.rc"
    touch "$D/$N.in"
    while [[ ! -e "$D/$N.go" ]]; do sleep 0.1; done
    _ppf_lock_drop' >"$T/$name.log" 2>&1 &
  pids+=("$!")
}
lock l1 SPOOL_AGENT_ID=c-106
wait_event 20 has l1.in || fail "6: no lock"
lock l2 SPOOL_AGENT_ID=c-107
wait_event 20 grep -qs wait-gate "$T/l2.calls" || fail "6: the lock waiter wrote no wait-gate: $(cat "$T/l2.log")"
touch "$T/l1.go"; wait_event 20 has l2.in
want=$'c-107 wait-gate if= save=yes\nc-107 wait-land if=wait-gate save='
[[ "$(calls l2)" == "$want" && "$(lines l1)" == 0 ]] &&
  pass "6. the orc-features lock: wait-gate while in line, the saved phase back at the take" || fail "6. l1=$(calls l1) l2=$(calls l2) log=$(tail -3 "$T/l2.log")"
touch "$T/l2.go"

# 7. a test with no writer of its own writes nothing
out="$(env -u SPL_GATE_SLOT_PHASE_CMD SPOOL_AGENT_ID=c-108 LIB="$LIB" D="$T" bash -c '. "$LIB"; mkdir -p "$D/s7"; _gs_phase wait "$D/s7"; echo "rc=$?"' 2>&1)"
[[ "$out" == "rc=0" && ! -e "$T/s7/phase-c-108.prev" ]] &&
  pass "7. in a test, no SPL_GATE_SLOT_PHASE_CMD: no writer runs" || fail "7. $out"

# 8. SPL_GATE_SLOT_AGENT: alone, and over AGENT_ID
for v in "SPL_GATE_SLOT_AGENT=c-109" "SPL_GATE_SLOT_AGENT=c-109 AGENT_ID=c-110"; do
  rm -rf "$T/slots" "$T"/*.in "$T"/*.go "$T"/b8.calls
  gate a8
  wait_event 20 has a8.in || fail "8: no slot"
  # shellcheck disable=SC2086
  gate b8 $v
  wait_event 20 grep -q 'waits' "$T/b8.log" || fail "8 ($v): the waiter never waited"
  touch "$T/a8.go"; wait_event 20 has b8.in
  want=$'c-109 wait-gate if= save=yes\nc-109 wait-land if=wait-gate save='
  [[ "$(calls b8)" == "$want" ]] && pass "8. the agent id from SPL_GATE_SLOT_AGENT ($v)" || fail "8. ($v) calls=$(calls b8)"
  touch "$T/b8.go"
done

echo
if (( fails == 0 )); then echo "ALL PASS"; exit 0; fi
echo "$fails FAILED"; exit 1
