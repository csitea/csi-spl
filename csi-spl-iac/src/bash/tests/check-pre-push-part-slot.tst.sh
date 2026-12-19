#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8545 -- one orc-features per box: the gate's orc-features part
#          takes the box's one part slot on top of its gate slot, and its
#          fixtures run at nice 19 (ionice -c 3 where it works). Measured
#          before it (one 25-cpu box, 2026-12-19, n=2): the load STOP fired at
#          05:15Z and 05:29Z from two gate runs' orc-features at once.
#   1. two gate runs on one box (3 gate slots, so those are not the limit):
#      the second's orc-features waits for the first (its part-slot ticket is
#      in line, its body has not started), runs when the first ends, and its
#      PART line carries slot-wait=<s> and part-slot-holder=<the first>
#   2. CONTROL: a part not in the list (orc) runs beside it at once
#   3. the land turn goes first: A holds, B (review) waits, then L (land
#      turn) arrives; when A ends L runs before B
#   4. a part slot taken is freed when the gate slot is then refused (the
#      only gate slot held, cap 1 s): SLOT-BUSY, and while the refused run
#      lives on, the next run takes the part slot at once
#   5. CONTROL: SPL_GATE_SLOTS=0 (the box's slots off): no part slot either
#   6. the fixtures run at nice 19 and, where ionice -c 3 works, in the idle
#      I/O class: a fixture of the real _pp_part_orc_features reads its own
#      /proc/<pid>/stat
#   RED CONTROL: against origin/master 1a125a1824 (PP_ROOT=<its csi-spl-iac>)
#   1, 3 and 6 FAIL (n=2); 2 and 5 are controls and pass on both. 4 has no
#   part slot to free there: its red is this change without the free on the
#   refusal (_pp_part_slot_free in _pp_slot_take), where 4 FAILs.
#------------------------------------------------------------------------------
# test-timeout: 180
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
unset SPL_GATE_SLOT_HELD SPL_GATE_PART_SLOT_HELD SPL_GATE_SLOTS GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_WAIT_MAX SPL_GATE_SLOT_ON_MAX \
  SPL_GATE_SLOT_PRIO SPL_PUSH_MASTER_TOKEN SPL_PUSH_MASTER_STATE SPL_GATE_SLOT_LAND_RESERVE
unset PRE_PUSH_RUN_BUDGET PRE_PUSH_SLOT_ON_MAX PRE_PUSH_PART_TIMEOUT PRE_PUSH_BUDGET_CNF PRE_PUSH_SLOT_SKIP_P50 \
  PRE_PUSH_SLOT_PARTS PRE_PUSH_PART_SLOT_PARTS PRE_PUSH_FEATURES_TIMEOUT
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
WAIT_LIB="$APP_ROOT/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
# shellcheck source=../../../../csi-spl-orc/src/bash/tests/wait-event.inc.sh
source "$WAIT_LIB"
PP_ROOT="${PP_ROOT:-$PROJ_ROOT}"
FUNC="$PP_ROOT/src/bash/run/check-pre-push.func.sh"
LIB="$PP_ROOT/lib/bash/funcs/gate-slot.func.sh"
fails=0
pids=()
tmp_dir
# every process this test starts is stopped by its recorded pid, never a pattern
trap 'kill "${pids[@]}" 2>/dev/null; rm -rf "$T"' EXIT
export SPL_GATE_SLOT_DIR="$T/slots" SPL_GATE_SLOT_POLL=0.1 SPL_GATE_SLOTS=3 SPL_GATE_SLOT_LAND_RESERVE=0
export FUNC LIB WAIT_LIB T
has() { [[ -e "$T/$1" ]]; }
tickets() { compgen -G "$T/slots/part-orc-features/q-*" | wc -l; }
nticket() { [[ "$(tickets)" -ge "$1" ]]; }

# One gate run: _pp_run of <part> with a stub body that marks in.<name>,
# waits for go.<name>, then marks out.<name>. Its log: run.<name>.log, its
# PART lines: pre-push.<name>.log.
cat >"$T/gate-run.sh" <<'EOF'
set -uo pipefail
NAME="$1" PART="$2"
do_log() { echo "LOG $*"; }
# shellcheck source=/dev/null
. "$FUNC"; . "$LIB"; . "$WAIT_LIB"
_pp_cache_has() { return 1; }; _pp_cache_add() { :; }
_pp_missing_tools() { :; }; _pp_key() { echo k; }; _pp_paths() { echo x; }
_pp_baseline_tree() { return 1; }
_PP_LOG="$T/pre-push.$NAME.log" _PP_TOP="$T/tree" _PP_HEAD=deadbeef _PP_TIER=fast
_PP_NAMES=() _PP_STAT=() _PP_SECS=() _PP_FAILED=0 _PP_BASE_WT="" _PP_WAIT_SUM=0 _PP_SLOT_REFUSED=""
_p_stub() { touch "$T/in.$NAME"; wait_event 120 test -e "$T/go.$NAME"; touch "$T/out.$NAME"; }
_pp_run "$NAME" _p_stub "$T/tree" nobase "$PART"
echo "RESULT $_PP_FAILED|${_PP_STAT[0]:-}"
# HOLD_AFTER=1: the run lives on after its part, as a gate does into its
# later parts, until end.<name>
[[ -z "${HOLD_AFTER:-}" ]] || wait_event 120 test -e "$T/end.$NAME"
EOF
mkdir -p "$T/tree" "$T/push"
echo tok-1 >"$T/push/push.token"
# <name> <part> [env...]: a gate run in the background, as agent x-<name>
gate() {
  local n="$1" p="$2"; shift 2
  env SPOOL_AGENT_ID="x-$n" "$@" bash "$T/gate-run.sh" "$n" "$p" >"$T/run.$n.log" 2>&1 &
  pids+=("$!")
}
done_run() { grep -q '^RESULT ' "$T/run.$1.log" 2>/dev/null; }
# rc 0 once the clock reads <epoch s> or later: the event a wait of at least
# one whole second ($SECONDS, the PART line's unit) needs
past() { (( $(date +%s) >= $1 )); }

# 1. two gate runs, one orc-features at a time
gate a orc-features
wait_event 20 has in.a || fail "1: setup: run a never started its part: $(cat "$T/run.a.log")"
gate b orc-features
if wait_event 20 nticket 1; then pass "1: run b's orc-features waits in the part-slot line"
else fail "1: run b took no part-slot ticket: $(cat "$T/run.b.log")"; fi
# the negative claim is final once b's ticket is in line: b polls only as head
# of the line, and a holds the one slot until go.a
has in.b && fail "1: run b's orc-features ran beside run a's" || pass "1: run b's body has not started while run a holds the part slot"
# 2. CONTROL: another slot part (orc) takes no part slot
gate c orc
wait_event 20 has in.c && pass "2: CONTROL an orc part runs beside it at once" || fail "2: the orc part waited: $(cat "$T/run.c.log")"
# hold a until b has waited at least one whole second, so its slot-wait= is above 0
wait_event 10 past $(( $(date +%s) + 2 ))
touch "$T/go.c" "$T/go.a"
wait_event 20 done_run c || fail "2: run c did not finish"
wait_event 20 has in.b && pass "1: run b's orc-features runs once run a's ends" || fail "1: run b never ran: $(cat "$T/run.b.log")"
touch "$T/go.b"
wait_event 20 done_run b || fail "1: run b did not finish"
lb="$(grep ' PART orc-features PASS ' "$T/pre-push.b.log" 2>/dev/null)"
[[ "$lb" =~ slot-wait=[1-9][0-9]*s ]] && pass "1: run b's PART line carries its slot-wait=" || fail "1: PART line: ${lb:-<none>}"
[[ "$lb" == *"part-slot-holder=x-a"* ]] && pass "1: and names the holder it waited for (x-a)" || fail "1: no holder in: ${lb:-<none>}"
la="$(grep ' PART orc-features PASS ' "$T/pre-push.a.log" 2>/dev/null)"
[[ -n "$la" && "$la" != *part-slot-holder=* ]] && pass "1: run a, never queued, names no holder" || fail "1: run a's PART line: ${la:-<none>}"
wait_event 20 done_run a || fail "1: run a did not finish"

# 3. the land turn first
rm -f "$T"/in.* "$T"/go.*
gate a3 orc-features
wait_event 20 has in.a3 || fail "3: setup: a3 never started"
gate b3 orc-features
wait_event 20 nticket 1 || fail "3: setup: b3 took no ticket"
gate l3 orc-features SPL_GATE_SLOT_PRIO=land SPL_PUSH_MASTER_TOKEN=tok-1 SPL_PUSH_MASTER_STATE="$T/push"
wait_event 20 nticket 2 || fail "3: setup: l3 took no ticket"
touch "$T/go.a3"
if wait_event 20 has in.l3; then
  has in.b3 && fail "3: the review run b3 ran beside the land turn" || pass "3: the land turn l3 takes the part slot before b3, which came first"
else
  fail "3: the land turn did not run next (b3 ran: $(has in.b3 && echo yes || echo no))"
fi
touch "$T/go.l3"
wait_event 20 done_run l3 || fail "3: l3 did not finish"
wait_event 20 has in.b3 && pass "3: b3 runs after the land turn" || fail "3: b3 never ran"
touch "$T/go.b3"
wait_event 20 done_run b3 || fail "3: b3 did not finish"

# 4. the part slot is freed when the gate slot is refused
LIB="$LIB" D="$T" SPL_GATE_SLOTS=1 bash -c '
  . "$LIB"; gate_slot_acquire holder; touch "$D/h.in"
  while [[ ! -e "$D/h.go" ]]; do sleep 0.1; done; gate_slot_release' >"$T/holder.log" 2>&1 &
pids+=("$!")
wait_event 20 has h.in || fail "4: setup: the holder never got the gate slot"
gate r4 orc-features SPL_GATE_SLOTS=1 SPL_GATE_SLOT_WAIT_MAX=1 HOLD_AFTER=1
wait_event 20 done_run r4 || fail "4: run r4 did not end"
grep -q 'PART orc-features SLOT-BUSY' "$T/pre-push.r4.log" 2>/dev/null \
  && pass "4: refused a gate slot, the part is SLOT-BUSY" || fail "4: $(cat "$T/run.r4.log")"
touch "$T/h.go"
gate s4 orc-features
wait_event 20 has in.s4 && pass "4: the part slot was freed: the next run takes it at once" || fail "4: the next run waited: $(cat "$T/run.s4.log")"
touch "$T/go.s4" "$T/end.r4"
wait_event 20 done_run s4 || fail "4: s4 did not finish"

# 5. CONTROL: the box's slots off, no part slot either
gate a5 orc-features SPL_GATE_SLOTS=0
wait_event 20 has in.a5 || fail "5: setup: a5 never started"
gate b5 orc-features SPL_GATE_SLOTS=0
wait_event 20 has in.b5 && pass "5: CONTROL SPL_GATE_SLOTS=0: two orc-features run at once" || fail "5: b5 waited: $(cat "$T/run.b5.log")"
touch "$T/go.a5" "$T/go.b5"

# 6. the fixtures run at nice 19, idle I/O where ionice -c 3 works
F="$T/ftree/csi-spl-orc/src/bash/features"
mkdir -p "$F/fx/tests"
# the runner stub starts a fixture that reads its own /proc/<pid>/stat
cat >"$F/run-ci-tests.sh" <<'EOF'
bash -c 's="$(cat /proc/$BASHPID/stat)"; s="${s##*) }"; set -- $s; echo "FIXTURE-NICE=${17}"; echo "FIXTURE-IO=$(ionice -p $BASHPID 2>/dev/null)"'
EOF
out="$(
  do_log() { echo "LOG $*"; }
  # shellcheck source=../run/check-pre-push.func.sh
  . "$FUNC"
  _pp_budget() { echo 60; }
  _PPF_FEATS=fx
  _pp_part_orc_features "$T/ftree" 2>&1
)"
[[ "$out" == *"FIXTURE-NICE=19"* ]] && pass "6: a fixture of the part runs at nice 19" || fail "6: $out"
if command -v ionice >/dev/null 2>&1 && ionice -c 3 true 2>/dev/null; then
  [[ "$out" == *"FIXTURE-IO=idle"* ]] && pass "6: and in the idle I/O class" || fail "6: I/O class: $out"
else
  [[ "$out" == *"no usable ionice on this box"* ]] && pass "6: no usable ionice here: the part says so" || fail "6: no ionice note: $out"
fi

[[ "$fails" -eq 0 ]] || { echo "check-pre-push-part-slot: $fails failure(s)"; exit 1; }
echo "check-pre-push-part-slot: all passed"
