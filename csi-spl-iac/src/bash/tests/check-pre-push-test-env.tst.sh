#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the pre-push parts that run tests (orc: run-all-tests.sh; orc-
#          features: features/run-ci-tests.sh) drop the caller's lane-only env
#          before the run, so no test the gate runs reads a lane's
#          REVIEW_READY_* / PRE_PUSH_* / PUSH_* / SPL_PUSH_MASTER_* /
#          SPL_GATE_SLOT_PRIO / SPL_GATE_SLOT_AGENT (SPL-8958) / SPOOL_* (SPL-8504, found in the SPL-8462 R7:
#          only SPOOL_* was dropped, so test-spawn-remote.sh had to strip
#          REVIEW_READY_* itself). CI has none of them.
#   Hermetic: a throwaway tree whose runners are stubs that record every
#   lane-only var name they see, plus two control vars that must survive.
#     1. the orc part (_pp_part_orc, FULL tier): the runner sees no lane-only
#        var; CONTROL: SPL_GATE_SLOT_HELD and an unrelated var still reach it
#     2. the orc-features part (_pp_part_orc_features): the same
#     3. _pp_test_env_drop keeps the vars that only share a word
#        (MY_PRE_PUSH_X, SPL_GATE_SLOTS, REVIEW_READYX, SPL_GATE_SLOT_AGENTX)
#     4. SPL_GATE_SLOT_AGENT (the push worker's lane id, SPL-8958) is dropped
#        by _pp_test_env_drop; RED on the regex before SPL-8958 round 2
#   Red control: PP_FUNC_FROM=<check-pre-push.func.sh of bdc72d8c7b> and
#   PPF_FUNC_FROM=<check-pre-push-features.func.sh of bdc72d8c7b>: 1 and 2
#   FAIL (the runner sees every planted var but SPOOL_*); 3 guards the
#   helper itself and passes there too (the current file defines it).
#   Caller env (SPL-9268): the stub runners record every var of the families
#   above, but the gate drops only the lane-only ones. A box knob the caller
#   sets (SPL_GATE_SLOT_WAIT_MAX=14400 in front of every gate run on one box)
#   is not lane-only, so it rightly reaches the runner and reddened 1 and 2.
#   The test clears those families from its own env first, as
#   check-pre-push-slot-skip.tst.sh does, so only the vars it plants count.
#------------------------------------------------------------------------------
set -uo pipefail
for _v in $(compgen -e); do
  [[ "$_v" =~ ^(SPOOL_|REVIEW_READY_|PRE_PUSH_|PUSH_|SPL_PUSH_MASTER_|SPL_GATE_SLOT_|PPT_KEEP) ]] && unset "$_v"
done
unset _v
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1" "want '$2' got '$3'"; }

do_log() { :; }
# shellcheck source=../run/check-pre-push.func.sh
. "$PROJ_ROOT/src/bash/run/check-pre-push.func.sh"
# red control hooks: the gate files of another commit
# shellcheck disable=SC1090
[[ -n "${PP_FUNC_FROM:-}" ]] && . "$PP_FUNC_FROM"
# shellcheck disable=SC1090
[[ -n "${PPF_FUNC_FROM:-}" ]] && . "$PPF_FUNC_FROM"

ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT
T="$ROOT/tree"; O="$T/csi-spl-orc/src/bash"
mkdir -p "$O/tests" "$O/features/alpha/tests" "$T/csi-spl-iac/src/bash/tests" "$T/csi-spl-api/src/bash"
: >"$O/features/alpha/tests/test-alpha.sh"
# both stub runners write the names of the lane-only and control vars they see
for r in "$O/tests/run-all-tests.sh" "$O/features/run-ci-tests.sh"; do
  printf '%s\n' '#!/usr/bin/env bash' \
    'env | cut -d= -f1 | grep -E "^(SPOOL_|REVIEW_READY_|PRE_PUSH_|PUSH_|SPL_PUSH_MASTER_|SPL_GATE_SLOT_|PPT_KEEP)" | sort | paste -sd" " - >"$SEEN"' \
    'exit 0' >"$r"
done
printf 'exit 0\n' >"$T/csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh"

# plant <part> <out>: run the part in a subshell whose env carries the planted vars
plant() {
  ( export REVIEW_READY_BRIEF=/x/brief.md REVIEW_READY_GATE=false \
      PRE_PUSH_CACHE=/x/parts.green PRE_PUSH_TIER=full PUSH_BRANCH=review/x \
      SPL_PUSH_MASTER_TOKEN=tok SPL_PUSH_MASTER_STATE=/x SPL_GATE_SLOT_PRIO=land SPL_GATE_SLOT_AGENT=c-999 \
      SPOOL_BOX_TAG=y SPL_GATE_SLOT_HELD=1 PPT_KEEP=1 SEEN="$2" PRE_PUSH_PART_TIMEOUT=60
    _PP_TIER=full _PPF_FEATS=alpha "$1" "$T" >/dev/null 2>&1 )
}

# 1
plant _pp_part_orc "$ROOT/seen.orc"; rc=$?
eq "1 the orc part passes" 0 "$rc"
eq "1 the orc runner sees no lane-only var, the controls survive" \
  "PPT_KEEP SPL_GATE_SLOT_HELD" "$(cat "$ROOT/seen.orc" 2>/dev/null)"

# 2
plant _pp_part_orc_features "$ROOT/seen.ppf"; rc=$?
eq "2 the orc-features part passes" 0 "$rc"
eq "2 the feature runner sees no lane-only var, the controls survive" \
  "PPT_KEEP SPL_GATE_SLOT_HELD" "$(cat "$ROOT/seen.ppf" 2>/dev/null)"

# 3
got="$( export MY_PRE_PUSH_X=1 SPL_GATE_SLOTS=2 REVIEW_READYX=1 PUSH_CMD=status
  envv=(env); _pp_test_env_drop 2>/dev/null; printf '%s\n' "${envv[@]}" | grep -xE 'MY_PRE_PUSH_X|SPL_GATE_SLOTS|REVIEW_READYX|PUSH_CMD' | sort | paste -sd' ' - )"
eq "3 only whole prefixes are dropped (PUSH_CMD), never a var that shares a word" "PUSH_CMD" "$got"

# 4
got="$( export SPL_GATE_SLOT_AGENT=c-999 SPL_GATE_SLOT_AGENTX=1
  envv=(env); _pp_test_env_drop 2>/dev/null; printf '%s\n' "${envv[@]}" | grep -xE 'SPL_GATE_SLOT_AGENTX?' | sort | paste -sd' ' - )"
eq "4 SPL_GATE_SLOT_AGENT is dropped, SPL_GATE_SLOT_AGENTX is not" "SPL_GATE_SLOT_AGENT" "$got"

echo "check-pre-push-test-env: $fails failure(s)"
exit $(( fails > 0 ))
