#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the box-wide test-gate slots (SPL-7125, lib/bash/funcs/gate-slot.func.sh).
#   1 two fake gates with N=1 serialize: the second waits, names the first as
#     the holder, and starts only after the first ends;
#   2 a slot whose recorded holder is dead, but whose lock an orphan still
#     holds, is reclaimed;
#   3 the opt-outs take no slot: GATE_SLOT_SKIP=1, CI, a nested gate;
#   4 N comes from GATE_SLOTS, else cnf env.prepush.gate_slots, else 2;
#   5 the gates call it: do_check_pre_push and the three run-all-tests.sh.
#   Red control: case 1 on a copy of the lib with the flock taken out must
#   see the two gates overlap.
# Waits are events (wait_event), never a fixed sleep.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
LIB="$PROJ_ROOT/lib/bash/funcs/gate-slot.func.sh"
# shellcheck source=../../../../csi-spl-orc/src/bash/tests/wait-event.inc.sh
. "$APP_ROOT/csi-spl-orc/src/bash/tests/wait-event.inc.sh"

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }

T=$(mktemp -d)
cleanup() { : >"$T/go-a" 2>/dev/null; : >"$T/go-orphan" 2>/dev/null; wait 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT
# this test runs inside a gate that holds a real slot: start from none
unset GATE_SLOT_HELD GATE_SLOT_FD GATE_SLOT_FILE GATE_SLOT_SKIP GITHUB_ACTIONS GATE_SLOTS GATE_SLOT_WAIT_MAX
export GATE_SLOT_POLL=0.1

# gate <lib> <dir> <name>: a fake gate; marks in-<name> once it holds a slot,
# then runs until go-<name> exists, marks out-<name> and ends
gate() {
  GATE_SLOT_DIR="$2" GATE_SLOTS=1 bash -c '
    . "$1"; gate_slot_take "fake $3"
    : >"$4/in-$3"
    while [ ! -e "$4/go-$3" ]; do sleep 0.05; done
    : >"$4/out-$3"' _ "$1" "$2" "$3" "$T" 2>"$T/err-$3"
}

# serialize <lib> <case>: rc 0 when B waits for A (and names it), 1 when they
# overlap. B either says it waits or holds a slot: whichever comes first.
b_moved() { grep -q 'fake b waits' "$T/err-b" 2>/dev/null || [[ -e "$T/in-b" ]]; }
serialize() {
  local lib="$1" d="$T/$2" ok=0 pa pb
  mkdir -p "$d"; rm -f "$T"/in-? "$T"/out-? "$T"/go-? "$T"/err-?
  gate "$lib" "$d" a & pa=$!
  wait_event 20 test -e "$T/in-a" || { echo "A never took a slot"; return 2; }
  gate "$lib" "$d" b & pb=$!
  wait_event 20 b_moved || ok=1
  if [[ -e "$T/in-b" ]]; then ok=1
  elif ! grep -q 'slot 1: pid .* fake a since' "$T/err-b"; then echo "B named no holder: $(cat "$T/err-b")"; ok=1; fi
  : >"$T/go-a"; wait "$pa"
  wait_event 20 test -e "$T/in-b" || { echo "B never started after A ended"; ok=1; }
  : >"$T/go-b"; wait "$pb"
  return "$ok"
}

# 1 serialize, and its red control
if serialize "$LIB" s1; then pass "N=1: the second gate waited, named the holder, ran after the first"
else fail "N=1 did not serialize" "$(cat "$T/err-b" 2>/dev/null)"; fi
sed 's/flock -n "\$fd" && //' "$LIB" >"$T/nolock.func.sh"
grep -q 'flock -n "$fd"' "$T/nolock.func.sh" && fail "red control" "the sed did not take the lock out"
if serialize "$T/nolock.func.sh" s1red; then fail "red control: without the lock the gates still serialized"
else pass "red control: without the lock the two gates overlap"; fi

# 2 a dead holder is reclaimed while an orphan still holds the lock
d="$T/s2"; mkdir -p "$d"
bash -c 'true' & dead=$!; wait "$dead"
( exec 9<>"$d/slot.1"; flock 9
  printf '%s\t1\tsomeone\tc-000\tgone gate\t/x\t1\n' "$dead" >"$d/slot.1"
  : >"$T/orphan-in"
  while [ ! -e "$T/go-orphan" ]; do sleep 0.05; done ) &
orphan=$!
wait_event 20 test -e "$T/orphan-in" || fail "orphan fixture" "never locked"
out=$(GATE_SLOT_DIR="$d" GATE_SLOTS=1 GATE_SLOT_WAIT_MAX=20 timeout 30 bash -c '. "$1"; gate_slot_take "fake c"; echo "took $GATE_SLOT_HELD"' _ "$LIB" 2>&1)
if grep -q 'reclaimed slot 1' <<<"$out" && grep -q 'fake c took slot.1' <<<"$out" && ! grep -q uncapped <<<"$out"; then
  pass "a dead holder's slot is reclaimed though an orphan holds its lock"
else fail "dead holder not reclaimed" "$out"; fi
: >"$T/go-orphan"; wait "$orphan"
# a live holder is never reclaimed: case 1 waited on one

# 3 the opt-outs take no slot while a live gate holds the only one
d="$T/s3"; mkdir -p "$d"; rm -f "$T"/in-a "$T"/go-a
gate "$LIB" "$d" a & pa=$!
wait_event 20 test -e "$T/in-a" || fail "opt-out fixture" "A never took a slot"
optout() {  # <why> <env...>
  local why="$1"; shift
  if out=$(env GATE_SLOT_DIR="$d" GATE_SLOTS=1 "$@" timeout 20 bash -c '. "$1"; gate_slot_take "fake o"; echo "fd=${GATE_SLOT_FD:-none}"' _ "$LIB" 2>&1) \
     && [[ "$out" == "fd=none" ]]; then pass "opt-out: $why runs at once, no slot"
  else fail "opt-out: $why" "$out"; fi
}
optout "GATE_SLOT_SKIP=1" GATE_SLOT_SKIP=1
optout "CI (GITHUB_ACTIONS=true)" GITHUB_ACTIONS=true
optout "nested in a live holder" GATE_SLOT_HELD="$pa"
optout "GATE_SLOTS=0" GATE_SLOTS=0
: >"$T/go-a"; wait "$pa"

# 4 N: GATE_SLOTS, else the cnf, else 2
printf 'env:\n  prepush:\n    gate_slots: 3 # x\n    part_budget_s:\n      default: 300\n' >"$T/cnf.yaml"
printf 'env:\n  prepush:\n    part_budget_s:\n      default: 300\n' >"$T/none.yaml"
n_of() { env "$@" bash -c '. "$1"; _gs_n' _ "$LIB"; }
[[ "$(n_of GATE_SLOT_CNF="$T/cnf.yaml")" == 3 ]] && pass "N from cnf env.prepush.gate_slots" || fail "N from cnf" "$(n_of GATE_SLOT_CNF="$T/cnf.yaml")"
[[ "$(n_of GATE_SLOT_CNF="$T/cnf.yaml" GATE_SLOTS=5)" == 5 ]] && pass "GATE_SLOTS wins over the cnf" || fail "GATE_SLOTS"
[[ "$(n_of GATE_SLOT_CNF="$T/none.yaml")" == 2 ]] && pass "no cnf key: N=2" || fail "default N"
[[ "$(n_of)" =~ ^[0-9]+$ ]] && [[ "$(n_of)" == "$(awk '/^    gate_slots:/ { print $2; exit }' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")" ]] \
  && pass "the tree's cnf value is read" || fail "tree cnf" "$(n_of)"

# 5 the gates call it
grep -q '_pp_slot "$part" && start=' "$PROJ_ROOT/src/bash/run/check-pre-push.func.sh" \
  && grep -q 'gate_slot_drop' "$PROJ_ROOT/src/bash/run/check-pre-push.func.sh" \
  && pass "do_check_pre_push takes the slot before a suite part, drops it at the end" || fail "pre-push wiring"
for m in csi-spl-iac csi-spl-orc csi-spl-api; do
  grep -q 'gate_slot_take' "$APP_ROOT/$m/src/bash/tests/run-all-tests.sh" && pass "$m run-all-tests.sh takes a slot" || fail "$m run-all-tests.sh wiring"
done

echo "=== gate-slot: $fails failure(s)"
[[ "$fails" -eq 0 ]]
