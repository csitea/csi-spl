#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8958 -- a lane whose gate waits for a box gate slot or the
#          orc-features lock reads wait-gate on the fleet lane map, and its
#          phase from before the wait comes back when the wait ends
#          (lib/bash/funcs/gate-slot.func.sh _gs_phase and its keeper). The
#          writer is a stub with do_spl_lane_phase's contract (_IF, _SAVE) on a
#          file as the hub row; each case has its own dir D and ends with no
#          keeper left (env_idle).
#   Cases: 1 a wait and its way back; 2 the agent id; 3 no write, no live row from a test; 4 refused at
#   the cap; 5 TERM and KILL; 6 a writer that hangs or fails; 7 two gates of one
#   lane; 8 one process waits twice; 9 a failed way back; 10 the gate's own
#   lock; 11 the orc-features lock.
#   RED on origin/master: GATE_SLOT_LIB=<its lib> PPF_FILE=<its features file>
#------------------------------------------------------------------------------
# test-timeout: 180
set -uo pipefail
for _v in $(compgen -e); do case "$_v" in SPL_GATE_SLOT* | SPOOL_* | SPL_PUSH_MASTER_* | SPL_PPF_* | PRE_PUSH_* | AGENT_ID | GITHUB_ACTIONS) unset "$_v" ;; esac; done
export SPL_GATE_SLOT_LAND_RESERVE=0 SPOOL_BOX_ENV=/dev/null
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
source "$APP_ROOT/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
export LIB="${GATE_SLOT_LIB:-$PROJ_ROOT/lib/bash/funcs/gate-slot.func.sh}"
export PPF="${PPF_FILE:-$PROJ_ROOT/src/bash/run/check-pre-push-features.func.sh}"
fails=0 pids=()
tmp_dir
trap 'kill "${pids[@]}" 2>/dev/null; rm -rf "${T:?}"' EXIT
export SPL_GATE_SLOT_POLL=0.1 SPL_GATE_SLOTS=1 SPL_GATE_SLOT_PHASE_TIMEOUT=3

cat >"$T/writer" <<'STUB'
#!/usr/bin/env bash
echo "$LANE_AGENT $LANE_PHASE" >>"$D/calls"
[[ "${WRITER:-}" == hang ]] && { sleep 60; exit 0; }
[[ "${WRITER:-}" == fail ]] && exit 2
[[ "${WRITER:-}" == fail-back && "$LANE_PHASE" != wait-gate && ! -e "$D/failed" ]] && { touch "$D/failed"; exit 2; }
was="$(cat "$D/row")"
[[ "$was" == "$LANE_PHASE" || ( -n "$LANE_PHASE_IF" && "$was" != "$LANE_PHASE_IF" ) ]] && exit 0
[[ -n "$LANE_PHASE_SAVE" ]] && echo "$was" >"$LANE_PHASE_SAVE"
echo "$LANE_PHASE" >"$D/row"
STUB
chmod +x "$T/writer"
export SPL_GATE_SLOT_PHASE_CMD="$T/writer"

# gate <name> [VAR=value]...: a fake gate in the background; it holds what it took until <name>.go
gate() {
  local name="$1"; shift
  env "$@" N="$name" bash -c '
    do_log() { echo "$*"; }
    . "$LIB"; . "$PPF"
    [[ -z "${OWN_LOCK:-}" ]] || { exec 7>"$OWN_LOCK"; flock 7; }
    if [[ -n "${FEATURES:-}" ]]; then _ppf_lock_take "$D/tree-$N"; else gate_slot_acquire "fake $N"; fi
    echo "$?" >"$D/$N.rc"
    while [[ ! -e "$D/$N.go" ]]; do sleep 0.1; done
    if [[ -n "${FEATURES:-}" ]]; then _ppf_lock_drop; else gate_slot_release; fi' >"$D/$name.log" 2>&1 &
  pids+=("$!")
}
new_dir() { D="$(mktemp -d "$T/case.XXXXXX")"; export D SPL_GATE_SLOT_DIR="$D/slots"; echo wait-land >"$D/row"; : >"$D/calls"; }
# fresh [VAR=value]...: a new case dir, and gate h holding its only slot
fresh() { new_dir; gate h "$@"; wait_event 20 test -s "$D/h.rc" || fail "gate h got no slot"; }
row_is() { [[ "$(cat "$D/row")" == "$1" ]]; }
reads_gate() { wait_event 20 row_is wait-gate || fail "$1: the row does not read wait-gate while it waits"; }
go() { local g; for g in "$@"; do touch "$D/$g.go"; done; }
members() { local m=("$D/slots/phase-$B.d"/*.m); [[ -e "${m[0]}" && ${#m[@]} == "$1" ]]; }
# no process of this case is left: every gate, keeper and writer ended
idle() { wait_event 30 env_idle "SPL_GATE_SLOT_DIR=$D/slots" || fail "$1: a process is left"; }
# done_as <case> <calls, comma-joined> <text>
done_as() {
  local got; got="$(paste -sd, "$D/calls")"
  if [[ "$got" == "$2" ]] && row_is wait-land; then pass "$1. $3"; else fail "$1. $3: row=$(cat "$D/row") calls=$got"; fi
}
B=c-101
BOTH="$B wait-gate,$B wait-land"

fresh AGENT_ID=c-100
gate b SPOOL_AGENT_ID=$B; reads_gate 1; go h
wait_event 20 row_is wait-land || fail "1: wait-gate outlives the wait"
go b; idle 1; done_as 1 "$BOTH" "a waiter reads wait-gate, then its phase again; the holder writes nothing"

for v in "AGENT_ID=$B" "SPL_GATE_SLOT_AGENT=$B AGENT_ID=c-110"; do
  fresh; # shellcheck disable=SC2086
  gate b $v; reads_gate 2; go h b; idle 2; done_as 2 "$BOTH" "the agent id from $v"
done

for v in "A=1" "SPOOL_AGENT_ID=BOX-0" "AGENT_ID=$B SPL_GATE_SLOT_PHASE=0" "AGENT_ID=$B SPL_GATE_SLOT_PHASE_CMD="; do
  fresh; # shellcheck disable=SC2086
  gate b $v; wait_event 20 grep -q waits "$D/b.log" || fail "3: no wait"
  go h b; idle 3; done_as 3 "" "no write with $v"
done

# a test's detached gate has no test ancestor: its own slot dir still keeps the
# real writer out (gate-slot-test-sandbox wrote a live lane row, 2027-01-02)
new_dir; mkdir -p "$D/slots"
got="$(AGENT_ID=$B SPL_GATE_SLOT_PHASE_CMD="" LANE_PHASE_OFF=1 bash -c '. "$LIB"; _gs_in_test() { return 1; }
  _gs_phase wait "$D/slots"; echo "end=${_GS_PHASE_END:-none}"; _gs_phase back "$D/slots"' 2>&1)"
[[ "$got" == end=none ]] && pass "3. a detached gate on a dir that is not the box's: no keeper" || fail "3: $got"
idle 3

fresh
gate b AGENT_ID=$B SPL_GATE_SLOT_WAIT_MAX=2 SPL_GATE_SLOT_ON_MAX=refuse; reads_gate 4
wait_event 20 test -s "$D/b.rc"; go b h; idle 4
[[ "$(cat "$D/b.rc")" == 3 ]] || fail "4: rc $(cat "$D/b.rc")"
done_as 4 "$BOTH" "refused at the cap (rc 3): the phase back"

for sig in TERM KILL; do
  fresh
  gate b AGENT_ID=$B; p=$!; reads_gate 5; kill -"$sig" "$p"
  wait_event 20 row_is wait-land || fail "5: $sig: the row still reads wait-gate"
  go h; idle 5; done_as 5 "$BOTH" "the waiter ended by $sig: the phase back"
done

for v in hang fail; do
  fresh
  gate b AGENT_ID=$B WRITER=$v SPL_GATE_SLOT_PHASE_TIMEOUT=10
  wait_event 20 grep -q "$B wait-gate" "$D/calls" || fail "6: no write"
  go h; wait_event 5 test -s "$D/b.rc"
  [[ "$(cat "$D/b.rc" 2>/dev/null)" == 0 ]] && pass "6. writer $v: the gate took its slot within 5 s" || fail "6 $v: the gate waited for the write"
  go b; idle 6
done

fresh
gate b AGENT_ID=$B; reads_gate 7
gate c AGENT_ID=$B; wait_event 20 members 2 || fail "7: the second gate did not join"
go h; wait_event 20 members 1; row_is wait-gate || fail "7: one gate still waits, row=$(cat "$D/row")"
go b c; idle 7; done_as 7 "$BOTH" "two gates of one lane: one write, one way back, after the last"

# 8. the second wait's keeper starts before the first one saw its end (poll 1 s)
new_dir
AGENT_ID=$B SPL_GATE_SLOT_POLL=1 bash -c '. "$LIB"; . "$1"; r() { [[ "$(cat "$D/row")" == "$1" ]]; }
  mkdir -p "$D/slots"; _gs_phase wait "$D/slots"; wait_event 20 r wait-gate; _gs_phase back "$D/slots"
  _gs_phase wait "$D/slots"; _gs_phase back "$D/slots"; wait_event 20 r wait-land' _ "$APP_ROOT/csi-spl-orc/src/bash/tests/wait-event.inc.sh" >"$D/8.log" 2>&1 &&
  grep -q wait-gate "$D/calls" && pass "8. two waits of one process: back while it still runs" || fail "8: row=$(cat "$D/row") $(tail -2 "$D/8.log")"
idle 8

fresh
gate b AGENT_ID=$B WRITER=fail-back; reads_gate 9; go h b; idle 9
done_as 9 "$BOTH,$B wait-land" "a way back that fails is tried again"

fresh
gate b AGENT_ID=$B OWN_LOCK="$D/own" WRITER=hang SPL_GATE_SLOT_PHASE_TIMEOUT=10; p=$!
wait_event 20 grep -q "$B wait-gate" "$D/calls"; kill -KILL "$p"
wait_event 3 flock -n "$D/own" true && ! env_idle WRITER=hang && pass "10. the keeper, still running, holds no lock of its gate" || fail "10: the lock outlives the gate"
go h; idle 10

fresh FEATURES=1 AGENT_ID=c-100
gate b FEATURES=1 AGENT_ID=$B; reads_gate 11; go h b; idle 11; done_as 11 "$BOTH" "the orc-features lock: wait-gate in line, the phase back"

echo
if (( fails == 0 )); then echo "ALL PASS"; exit 0; fi
echo "$fails FAILED"; exit 1
