#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a test never takes a REAL gate slot (SPL-7635). Measured before it
#          (c-001, 2026-12-09, n=1): one run of check-pre-push-scope.tst.sh
#          took 79 min, its stub part queued in the box's real slot queue
#          (ticket q-000000001265 "pre-push iac-cross r5") behind a land gate.
#          gate-slot.func.sh now runs a caller whose process or any ancestor is
#          a test script (*.tst.sh, test-*.sh) without a slot, when the slot
#          dir is the box's real one; a test that points SPL_GATE_SLOT_DIR at
#          its own dir (gate-slot.tst.sh) still queues there.
#   1. guard: under this test, every path a gate test reaches -- the pre-push
#      part slot (_pp_slot_take iac, as _pp_run takes it for every slot part) and
#      a suite's own gate_slot_acquire -- writes nothing into the real slot dir
#      (SPL_GATE_SLOT_REAL_DIR, here a temp copy of /var/tmp/csi-spl-gate-slots)
#   2. a real run, whose ancestry holds no test script, still takes slot-1 of
#      the real dir and releases it; with that slot held a second real run
#      queues (ticket q-*) and gets it once the first releases
#   3. an explicit SPL_GATE_SLOT_DIR (gate-slot.tst.sh's own dir) still queues
#      under a test
#   4. _gs_in_test: true here, false for a process reparented away from it
#   5. (R7 a-334, W1) a REAL run never reads as a test because a test name
#      is only an argument: "bash -c '<gate> && true x.tst.sh'", the same
#      ending in test-x.sh or in a "# see x.tst.sh" comment, and
#      "bash wrapper.sh x.tst.sh" each still take slot-1 of the real dir;
#      N1: "bash -euo pipefail x.tst.sh" (the script after options) IS a
#      test and takes none
#   6. (N2) the ancestry walk holds under the caller's IFS=$'\n'
#   RED CONTROL: GATE_SLOT_LIB=<a copy whose _gs_in_test returns 1> (the lib
#   before SPL-7635 behaves so) -> case 1 FAILS: slot-1 lands in the real dir.
#------------------------------------------------------------------------------
# test-timeout: 180
unset SPL_GATE_SLOT_HELD SPL_GATE_SLOTS GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_WAIT_MAX SPL_GATE_SLOT_DIR
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
source "$APP_ROOT/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
LIB="${GATE_SLOT_LIB:-$PROJ_ROOT/lib/bash/funcs/gate-slot.func.sh}"
FUNC="$PROJ_ROOT/src/bash/run/check-pre-push.func.sh"
fails=0
pids=()
tmp_dir
trap 'kill "${pids[@]}" 2>/dev/null; rm -rf "$T"' EXIT
# The real dir is never touched: every case points the lib's notion of the
# box's real dir at a temp one, and leaves SPL_GATE_SLOT_DIR unset, so the lib
# takes it as the default exactly as a gate test does.
export SPL_GATE_SLOT_REAL_DIR="$T/real" SPL_GATE_SLOT_POLL=0.1 SPL_GATE_SLOTS=1
has() { [[ -e "$T/$1" ]]; }
real_files() { find "$T/real" -maxdepth 1 \( -name 'slot-*' -o -name 'q-*' \) 2>/dev/null | sort | tr '\n' ' '; }

# orphan <name> <cmd>: run <cmd> in bash in a process this test is not an
# ancestor of (double fork: its parent exits, the kernel reparents it), as a
# real gate started from an agent's shell is. Its pid lands in $T/<name>.pid.
orphan() {
  local name="$1" cmd="$2"
  ( LIB="$LIB" FUNC="$FUNC" D="$T" N="$name" setsid bash -c "echo \$\$ >\"\$D/\$N.pid.tmp\" && mv \"\$D/\$N.pid.tmp\" \"\$D/\$N.pid\"; $cmd" \
      </dev/null >"$T/$name.log" 2>&1 & )
  wait_event 20 has "$name.pid" || fail "$name: the orphan never started"
  pids+=("$(cat "$T/$name.pid" 2>/dev/null)")
}

# 1. guard: a gate test's paths write nothing into the real dir
bash -c '. "$0"; . "$1"; _pp_slot_take iac /x/tree; echo "held=${SPL_GATE_SLOT_HELD:-none}"; _pp_slot_drop; echo part-done' \
  "$LIB" "$FUNC" >"$T/c1-part.log" 2>&1
grep -q part-done "$T/c1-part.log" || fail "1: control: the part slot call never returned: $(cat "$T/c1-part.log")"
LIB="$LIB" bash -c '. "$LIB"; gate_slot_acquire "iac suite x"; echo "held=${SPL_GATE_SLOT_HELD:-none}"; gate_slot_release' >"$T/c1-suite.log" 2>&1
[[ -z "$(real_files)" ]] && pass "1: a test's part slot and suite slot write nothing into the real slot dir" \
  || fail "1: a test wrote into the real slot dir: $(real_files) ($(cat "$T/c1-part.log" "$T/c1-suite.log" | tr '\n' ' '))"

# 2. a real run still takes a real slot, and a second one queues behind it
orphan r1 '. "$LIB"; [[ -n "$(declare -F _gs_in_test)" ]] && _gs_in_test && echo in-test
  gate_slot_acquire "pre-push iac real1"; echo "held=${SPL_GATE_SLOT_HELD:-none}"; touch "$D/r1.in"
  while [[ ! -e "$D/r1.go" ]]; do sleep 0.1; done; gate_slot_release; touch "$D/r1.out"'
wait_event 20 has r1.in || fail "2: the real run never got past its acquire: $(cat "$T/r1.log")"
grep -q "^held=$T/real/slot-1$" "$T/r1.log" && pass "2: a real (non-test) run holds slot-1 of the real dir" \
  || fail "2: the real run held: $(cat "$T/r1.log")"
grep -q in-test "$T/r1.log" && fail "2: control: the orphan still reads as a test"
orphan r2 '. "$LIB"; gate_slot_acquire "pre-push iac real2"; echo "held=${SPL_GATE_SLOT_HELD:-none}"; touch "$D/r2.in"; gate_slot_release; touch "$D/r2.out"'
qd() { compgen -G "$T/real/q-*" >/dev/null; }
wait_event 20 qd && pass "2: a second real run queues behind it (ticket $(basename "$(compgen -G "$T/real/q-*" | head -1)"))" \
  || fail "2: no ticket for the second real run: $(real_files) $(cat "$T/r2.log")"
has r2.in && fail "2: the second real run passed a held slot"
touch "$T/r1.go"
wait_event 20 has r2.in && grep -q "^held=$T/real/slot-1$" "$T/r2.log" \
  && pass "2: it gets slot-1 once the first releases" || fail "2: the second real run: $(cat "$T/r2.log")"
# both runs have ended their release (rX.out is written after it): none still
# writes into the real dir when case 5 clears it
wait_event 20 has r1.out || fail "2: the first real run never ended its release: $(cat "$T/r1.log")"
wait_event 20 has r2.out || fail "2: the second real run never ended its release: $(cat "$T/r2.log")"

# 3. an explicit SPL_GATE_SLOT_DIR still queues under a test
SPL_GATE_SLOT_DIR="$T/own" bash -c '. "$0"; gate_slot_acquire "own dir"; echo "held=${SPL_GATE_SLOT_HELD:-none}"; gate_slot_release' "$LIB" >"$T/c3.log" 2>&1
grep -q "^held=$T/own/slot-1$" "$T/c3.log" && pass "3: a test's own SPL_GATE_SLOT_DIR still takes a slot there" \
  || fail "3: own dir: $(cat "$T/c3.log")"

# 4. the detector
bash -c '. "$0"; _gs_in_test' "$LIB" && pass "4: _gs_in_test is true under this test" \
  || fail "4: _gs_in_test is false under this test"

# 5. a test name as a mere argument is not a test; a script after options is
# real <name> <cmd...>: an orphan running <cmd...> (its argv as given), whose
# command takes and releases a slot in the real dir; its log holds held=<slot>,
# then "released" once gate_slot_release has returned. real() waits for that
# line, not for held= alone: the next real() clears the real dir, and a run
# still releasing there would leave its slot-1.who behind (CI 51769826126:
# "rm: ... Directory not empty", then N1, which held none, blamed for it).
ACQ='. "$LIB"; gate_slot_acquire "pre-push iac $N"; echo "held=${SPL_GATE_SLOT_HELD:-none}"; gate_slot_release; echo released'
real() {
  local name="$1"; shift
  rm -rf "$T/real"
  ( LIB="$LIB" D="$T" N="$name" setsid "$@" </dev/null >"$T/$name.log" 2>&1 & )
  wait_event 20 grep -q '^held=' "$T/$name.log" || fail "5: $name never got past its acquire: $(cat "$T/$name.log")"
  wait_event 20 grep -q '^released$' "$T/$name.log" || fail "5: $name never ended its release: $(cat "$T/$name.log")"
}
real w1a bash -c "$ACQ && true csi-spl-iac/src/bash/tests/gate-slot.tst.sh"
real w1b bash -c "$ACQ && true csi-spl-orc/src/bash/tests/test-foo.sh"
real w1c bash -c "$ACQ # see foo.tst.sh"
printf '%s\n' "$ACQ" >"$T/wrapper.sh"
real w1d bash "$T/wrapper.sh" foo.tst.sh
for n in w1a w1b w1c w1d; do
  grep -q "^held=$T/real/slot-1$" "$T/$n.log" && pass "5: real run $n (a test name only as an argument) still takes slot-1" \
    || fail "5: real run $n skipped the real slot: $(cat "$T/$n.log")"
done
printf '%s\n' "$ACQ" >"$T/sample.tst.sh"
real n1 bash -euo pipefail "$T/sample.tst.sh"
grep -q '^held=none$' "$T/n1.log" && [[ -z "$(real_files)" ]] && pass "5: N1 bash -euo pipefail x.tst.sh is a test: no slot" \
  || fail "5: N1 took a real slot: $(cat "$T/n1.log") $(real_files)"

# 6. N2: the caller's IFS does not break the PPid read
IFS=$'\n' bash -c 'IFS=$'"'"'\n'"'"'; . "$0"; _gs_in_test' "$LIB" && pass "6: _gs_in_test holds under IFS=newline" \
  || fail "6: _gs_in_test is false under IFS=newline"

[[ "$fails" -eq 0 ]] || { echo "gate-slot-test-sandbox: $fails failure(s)"; exit 1; }
echo "gate-slot-test-sandbox: all passed"
