#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: no iac test, pre-push part or CI job inherits the zone of the box it
#          runs on (spec 207 rule 4, row T11, SPL-7988).
#     1. run-all-tests.sh, started under TZ=America/New_York and with TZ unset,
#        hands each test TZ=UTC; a test that names its own zone still gets it
#     2. do_check_pre_push, started under TZ=America/New_York, hands its parts
#        TZ=UTC and gives the caller its own zone back
#     3. 10_ci-quality.yml sets TZ: UTC for every job, and no job, step or
#        service of it sets another
#   Red control: TZ_PIN_ROOT=<a checkout from before the three pins>, whole
#   (the gate sources its sibling files): 4 FAIL, two in 1, one each in 2 and 3.
#------------------------------------------------------------------------------
set -uo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PREFIX
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
APP_ROOT=$(cd "$TEST_DIR/../../../.." && pwd)
ROOT="${TZ_PIN_ROOT:-$APP_ROOT}"
RUNNER="$ROOT/csi-spl-iac/src/bash/tests/run-all-tests.sh"
GATE="$ROOT/csi-spl-iac/src/bash/run/check-pre-push.func.sh"
WF="$ROOT/.github/workflows/10_ci-quality.yml"

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
eq() { [[ "$2" == "$3" ]] && pass "$1" || fail "$1" "want '$2' got '$3'"; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

# --- 1. the suite runner ------------------------------------------------------
mkdir -p "$T/suite"
cp "$RUNNER" "$T/suite/run-all-tests.sh"
# shellcheck disable=SC2016 # the probes expand these, not this file
printf '%s\n' 'echo "${TZ:-unset} $(date -d @0 +%H%z)" >"$SEEN.probe"' >"$T/suite/probe.tst.sh"
# shellcheck disable=SC2016
printf '%s\n' 'export TZ=Asia/Tokyo' 'date -d @0 +%H%z >"$SEEN.own"' >"$T/suite/own.tst.sh"
suite() { SEEN="$T/$1" IAC_TEST_JOBS=1 bash "$T/suite/run-all-tests.sh" >"$T/$1.out" 2>&1; }
( export TZ=America/New_York; suite ny )
eq "1. the runner under New York hands a test TZ=UTC" "UTC 00+0000" "$(cat "$T/ny.probe" 2>/dev/null)"
eq "1. CONTROL: a test that names its own zone gets it" "09+0900" "$(cat "$T/ny.own" 2>/dev/null)"
( unset TZ; suite none )
eq "1. the runner with no TZ hands a test TZ=UTC" "UTC 00+0000" "$(cat "$T/none.probe" 2>/dev/null)"

# --- 2. the pre-push gate -----------------------------------------------------
# The real entry function on a throwaway checkout; only the step that starts the
# parts is a stub, which records the zone a child process of it sees.
git init -q "$T/tree"
git -C "$T/tree" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
(
  for v in $(compgen -e); do [[ "$v" == PRE_PUSH_* ]] && unset "$v"; done
  export TZ=America/New_York XDG_CACHE_HOME="$T/cache" PRE_PUSH_TREE="$T/tree" PRE_PUSH_BASE=HEAD
  do_log() { echo "$*"; }
  # shellcheck source=../run/check-pre-push.func.sh
  . "$GATE"
  # shellcheck disable=SC2016,SC2329 # called by do_check_pre_push
  _pp_run_parts() { bash -c 'echo "${TZ:-unset} $(date -d @0 +%H%z)"' >"$T/gate.part"; }
  do_check_pre_push
  bash -c 'echo "$TZ"' >"$T/gate.after"
) >"$T/gate.out" 2>&1
[[ -s "$T/gate.part" ]] || sed 's/^/    | /' "$T/gate.out"
eq "2. the gate under New York hands its parts TZ=UTC" "UTC 00+0000" "$(cat "$T/gate.part" 2>/dev/null)"
eq "2. the caller has its own zone back after the gate" "America/New_York" "$(cat "$T/gate.after" 2>/dev/null)"

# --- 3. the CI workflow -------------------------------------------------------
eq "3. 10_ci-quality.yml sets TZ: UTC for every job" UTC "$(yq '.env.TZ' "$WF")"
other() { yq '[.. | select(tag == "!!map" and has("TZ")) | .TZ | select(. != "UTC")] | length' "$1"; }
eq "3. no job or step sets another zone" 0 "$(other "$WF")"
yq '.jobs.classify.env.TZ = "Europe/Helsinki"' "$WF" >"$T/planted.yml"
eq "3. CONTROL: a job with its own zone is seen" 1 "$(other "$T/planted.yml")"

echo "-- $(basename "$0"): $fails failed"
[[ "$fails" -eq 0 ]]
