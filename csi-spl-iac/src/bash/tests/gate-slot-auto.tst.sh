#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8236 -- the box's gate slot count computed from its CPUs and RAM
#          (lib/bash/funcs/gate-slot.func.sh, cnf env.prepush.gate_slots_auto):
#          slots = max(1, min(cpus / cpus_per_check, avail RAM GB / ram_gb_per_check)),
#          never above gate_slots_max. cpus from nproc (SPL_GATE_SLOT_NPROC
#          wins), RAM from MemAvailable of /proc/meminfo (SPL_GATE_SLOT_MEMINFO).
#   1. CPU bound: 21 CPUs, 62 GB free, 5 CPUs / 8 GB per check -> 4
#   2. RAM bound: 25 CPUs, 7 GB free -> 0 by RAM, read as the floor 1
#   3. the cap: 64 CPUs, 500 GB free, gate_slots_max 6 -> 6
#   4. gate_slots_auto false or missing -> gate_slots (3), the computed value unused
#   5. the explicit overrides still win: SPL_GATE_SLOTS, box.env
#      SPOOL_BOX_GATE_SLOTS, cnf gate_slots_by_box.<box>
#   6. a meminfo with no MemAvailable, or a bad per-check value: a WARN and
#      gate_slots (3)
#   7. the repo cnf turns it on with 5 CPUs and 8 GB per check, cap 4
#   RED CONTROL: GATE_SLOT_LIB=<the lib before SPL-8236> -> 1, 2, 3, 6 and 7 FAIL
#   (the cnf gate_slots 3, or the repo's 2, is read as is).
#------------------------------------------------------------------------------
# test-timeout: 60
set -uo pipefail
unset SPL_GATE_SLOT_HELD SPL_GATE_SLOTS GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_WAIT_MAX \
  SPL_GATE_SLOT_NPROC SPL_GATE_SLOT_MEMINFO SPOOL_DESK_BOX SPOOL_BOX_TAG SPOOL_TEST
export SPOOL_BOX_ENV=/dev/null
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
LIB="${GATE_SLOT_LIB:-$PROJ_ROOT/lib/bash/funcs/gate-slot.func.sh}"
fails=0
tmp_dir
trap 'rm -rf "$T"' EXIT

PER='    cpus_per_check: 5\n    ram_gb_per_check: 8\n    gate_slots_max: 6\n'
# cnf <file> <auto or empty> [rows]: a prepush block with gate_slots 3, boxa's row 2
cnf() {
  {
    printf 'env:\n  prepush:\n    gate_slots: 3\n    gate_slots_by_box: {boxa: 2}\n'
    [[ -n "$2" ]] && printf '    gate_slots_auto: %s\n' "$2"
    printf '%b' "${3:-$PER}"
    printf '    part_budget_s:\n      default: 300\n'
  } >"$1"
}
mem() { printf 'MemTotal:       65000000 kB\nMemFree:         1000000 kB\nMemAvailable:   %s kB\n' "$(($2 * 1048576))" >"$1"; }
cnt() { env "$@" bash -c '. "$0"; gate_slot_count' "$LIB" 2>"$T/cnt.err"; }
eq() { [[ "$2" == "$1" ]] && pass "$3 -> $1" || fail "$3: want $1, got '$2' ($(cat "$T/cnt.err"))"; }

cnf "$T/on.yaml" true
mem "$T/m62" 62; mem "$T/m7" 7; mem "$T/m500" 500
eq 4 "$(cnt SPL_GATE_SLOT_CNF="$T/on.yaml" SPL_GATE_SLOT_NPROC=21 SPL_GATE_SLOT_MEMINFO="$T/m62")" "1. CPU bound: 21 CPUs / 5, 62 GB / 8"
eq 1 "$(cnt SPL_GATE_SLOT_CNF="$T/on.yaml" SPL_GATE_SLOT_NPROC=25 SPL_GATE_SLOT_MEMINFO="$T/m7")" "2. RAM bound: 7 GB / 8 is 0, the floor"
eq 6 "$(cnt SPL_GATE_SLOT_CNF="$T/on.yaml" SPL_GATE_SLOT_NPROC=64 SPL_GATE_SLOT_MEMINFO="$T/m500")" "3. the cap gate_slots_max"

cnf "$T/off.yaml" false; cnf "$T/none.yaml" ""
eq 3 "$(cnt SPL_GATE_SLOT_CNF="$T/off.yaml" SPL_GATE_SLOT_NPROC=64 SPL_GATE_SLOT_MEMINFO="$T/m500")" "4. gate_slots_auto false: gate_slots"
eq 3 "$(cnt SPL_GATE_SLOT_CNF="$T/none.yaml" SPL_GATE_SLOT_NPROC=64 SPL_GATE_SLOT_MEMINFO="$T/m500")" "4. no gate_slots_auto: gate_slots"

printf 'SPOOL_BOX_GATE_SLOTS=7\n' >"$T/box.env"
A=(SPL_GATE_SLOT_CNF="$T/on.yaml" SPL_GATE_SLOT_NPROC=64 SPL_GATE_SLOT_MEMINFO="$T/m500")
eq 9 "$(cnt "${A[@]}" SPL_GATE_SLOTS=9)" "5. SPL_GATE_SLOTS over the computed count"
eq 7 "$(cnt "${A[@]}" SPOOL_BOX_ENV="$T/box.env")" "5. box.env over the computed count"
eq 2 "$(cnt "${A[@]}" SPOOL_BOX_TAG=boxa)" "5. cnf gate_slots_by_box over the computed count"

printf 'MemTotal: 1 kB\n' >"$T/m-none"
eq 3 "$(cnt SPL_GATE_SLOT_CNF="$T/on.yaml" SPL_GATE_SLOT_NPROC=16 SPL_GATE_SLOT_MEMINFO="$T/m-none")" "6. no MemAvailable: gate_slots"
grep -q 'WARN' "$T/cnt.err" && pass "6. no MemAvailable WARNs" || fail "6. no WARN: $(cat "$T/cnt.err")"
cnf "$T/bad.yaml" true '    cpus_per_check: 0\n    ram_gb_per_check: 8\n'
eq 3 "$(cnt SPL_GATE_SLOT_CNF="$T/bad.yaml" SPL_GATE_SLOT_NPROC=16 SPL_GATE_SLOT_MEMINFO="$T/m62")" "6. cpus_per_check 0: gate_slots"
grep -q 'WARN' "$T/cnt.err" && pass "6. a bad cpus_per_check WARNs" || fail "6. no WARN: $(cat "$T/cnt.err")"

eq 3 "$(cnt SPL_GATE_SLOT_NPROC=16 SPL_GATE_SLOT_MEMINFO="$T/m62")" "7. the repo cnf: on, 5 CPUs and 8 GB per check"
eq 4 "$(cnt SPL_GATE_SLOT_NPROC=64 SPL_GATE_SLOT_MEMINFO="$T/m500")" "7. the repo cnf: cap 4"

[[ "$fails" -eq 0 ]] || { echo "gate-slot-auto: $fails failure(s)"; exit 1; }
echo "gate-slot-auto: all passed"
