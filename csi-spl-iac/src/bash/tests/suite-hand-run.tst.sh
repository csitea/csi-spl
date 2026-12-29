#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a whole test suite started by hand runs under nice 19 + ionice -c3,
#          one test file at a time (SPL-8968, suite-hand-run.func.sh); the
#          gate's own runs and CI runs are unchanged.
#   Each runner (csi-spl-iac, csi-spl-orc, csi-spl-api run-all-tests.sh) runs
#   from a throwaway tree: the real runner and libs, two probe tests that
#   record their niceness and whether they ran together (a barrier: each
#   waits up to 2 s for the other to be running, the first to see both marks
#   it met), stub nice and ionice that log their call.
#   1. by hand: the runner says so, re-runs itself under nice -n 19 and
#      ionice -c3, and the probes run at nice 19, one at a time
#   2. the gate (SPL_SUITE_CALLER=gate, what do_check_pre_push exports) and
#      CI (GITHUB_ACTIONS=true): no re-run, the probes run together
#   3. by hand with the jobs variable set: niced, the value taken as given
#   4. RED CONTROL: the runner with its guard line removed (origin/master
#      before SPL-8968) runs a hand run at the caller's priority, in parallel
#   api: the hand run sets go -p=1 and HUB_PG_GROUP_JOBS=1 (its stub
#   toolchain records the niceness), the gate's run is at nice 19 with go -p
#   from the cores (SPL-10028), CI's is unchanged; orc: --background is guarded too.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$TEST_DIR/../../../.." && pwd)
unset SPL_GATE_SLOT_HELD SPL_SUITE_CALLER GITHUB_ACTIONS IAC_TEST_JOBS ORC_TEST_JOBS SPL_API_TEST_JOBS HUB_PG_GROUP_JOBS

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
REAL_NICE=$(command -v nice)
mkdir -p "$T/bin"
printf '#!/usr/bin/env bash\necho "nice $*" >>"$STUB_CALLS"\nexec %q "$@"\n' "$REAL_NICE" >"$T/bin/nice"
printf '#!/usr/bin/env bash\necho "ionice $*" >>"$STUB_CALLS"\nshift\nexec "$@"\n' >"$T/bin/ionice"
chmod +x "$T/bin/nice" "$T/bin/ionice"

# tree <kind>: a throwaway tree under $T/<kind> with the real lib and runner
tree() {
  local r="$T/$1"
  mkdir -p "$r/csi-spl-iac/lib/bash/funcs" "$r/csi-spl-$1/src/bash/tests"
  cp "$ROOT/csi-spl-iac/lib/bash/funcs/suite-hand-run.func.sh" "$ROOT/csi-spl-iac/lib/bash/funcs/gate-slot.func.sh" "$r/csi-spl-iac/lib/bash/funcs/"
  cp "$ROOT/csi-spl-$1/src/bash/tests/run-all-tests.sh" "$r/csi-spl-$1/src/bash/tests/"
  [[ "$1" == api ]] && return 0
  local p
  for p in p1 p2; do
    cat >"$r/csi-spl-$1/src/bash/tests/$p.tst.sh" <<'EOF'
#!/usr/bin/env bash
me=${0##*/}; me=${me%.tst.sh}; d=$PROBE_DIR
: >"$d/running-$me"
w=alone
for _ in $(seq 20); do
  [ -e "$d/met" ] && { w=together; break; }
  [ -e "$d/running-p1" ] && [ -e "$d/running-p2" ] && { : >"$d/met"; w=together; break; }
  sleep 0.1
done
echo "$me ni=$(ps -o ni= -p $$ | tr -d ' ') $w" >>"$d/res"
rm -f "$d/running-$me"
EOF
  done
}

# run <case> <runner> [VAR=value]... [-- arg...]: one suite run; $T/<case>.{out,calls,res}
run() {
  local c="$1" r="$2" envv=() args=(); shift 2
  while (( $# )) && [[ "$1" != -- ]]; do envv+=("$1"); shift; done
  [[ "${1:-}" == -- ]] && { shift; args=("$@"); }
  mkdir -p "$T/$c.d"; : >"$T/$c.calls"; : >"$T/$c.d/res"
  env PATH="$T/bin:$PATH" SPL_SUITE_IONICE="$T/bin/ionice" STUB_CALLS="$T/$c.calls" PROBE_DIR="$T/$c.d" \
    SPL_GATE_SLOTS=0 ORC_TEST_NPROC=4 SPL_PRIVATE_CNF_FOR_TESTS=/nonexistent "${envv[@]}" \
    bash "$r" "${args[@]}" >"$T/$c.out" 2>&1
  echo $? >"$T/$c.rc"
}
# hand_ok <case>: re-run under nice 19 + ionice -c3, probes at nice 19 one at a time
hand_ok() {
  grep -q '^suite: started by hand, not by the gate' "$T/$1.out" \
    && grep -qx 'nice -n 19 .*' "$T/$1.calls" && grep -qx 'ionice -c3 bash .*' "$T/$1.calls" \
    && [[ "$(grep -c ' ni=19 alone$' "$T/$1.d/res")" == 2 ]]
}
# untouched <case>: no re-run, the probes ran together
untouched() {
  ! grep -q '^suite: ' "$T/$1.out" && [[ ! -s "$T/$1.calls" ]] \
    && [[ "$(grep -c ' together$' "$T/$1.d/res")" == 2 ]]
}
show() { echo "rc=$(cat "$T/$1.rc") out=[$(tail -5 "$T/$1.out")] calls=[$(cat "$T/$1.calls")] res=[$(cat "$T/$1.d/res")]"; }

# --- iac and orc -------------------------------------------------------------
for k in iac orc; do
  tree "$k"
  R="$T/$k/csi-spl-$k/src/bash/tests/run-all-tests.sh" V="${k^^}_TEST_JOBS"
  run "$k-hand" "$R"
  hand_ok "$k-hand" && pass "1. $k by hand: nice 19 + ionice -c3, one file at a time" || fail "1. $k by hand" "$(show "$k-hand")"
  run "$k-gate" "$R" SPL_SUITE_CALLER=gate
  untouched "$k-gate" && pass "2. $k from the gate: unchanged, files in parallel" || fail "2. $k from the gate" "$(show "$k-gate")"
  run "$k-ci" "$R" GITHUB_ACTIONS=true
  untouched "$k-ci" && pass "2. $k on CI: unchanged" || fail "2. $k on CI" "$(show "$k-ci")"
  run "$k-jobs" "$R" "$V=2"
  grep -qx 'nice -n 19 .*' "$T/$k-jobs.calls" && [[ "$(grep -c ' ni=19 together$' "$T/$k-jobs.d/res")" == 2 ]] \
    && pass "3. $k by hand with $V=2: niced, 2 at once" || fail "3. $k by hand with $V=2" "$(show "$k-jobs")"
  sed '/suite_hand_run_guard "/d' "$R" >"$R.noguard"
  grep -q 'suite_hand_run_guard "' "$R.noguard" && fail "4. control: the guard line was removed" "sed missed it"
  mv "$R.noguard" "$R"
  run "$k-red" "$R"
  ! hand_ok "$k-red" && untouched "$k-red" && pass "4. RED CONTROL: $k without the guard runs a hand run unniced, in parallel" \
    || fail "4. RED CONTROL: $k without the guard" "$(show "$k-red")"
  cp "$ROOT/csi-spl-$k/src/bash/tests/run-all-tests.sh" "$R"
done

# no ionice on the box: nice alone, said in the line
run iac-noio "$T/iac/csi-spl-iac/src/bash/tests/run-all-tests.sh" SPL_SUITE_IONICE=/nonexistent/ionice
grep -q 'no /nonexistent/ionice on this box: nice alone' "$T/iac-noio.out" && grep -qx 'nice -n 19 bash .*' "$T/iac-noio.calls" \
  && [[ "$(grep -c ' ni=19 alone$' "$T/iac-noio.d/res")" == 2 ]] \
  && pass "5. no ionice: nice 19 alone, said in one line" || fail "5. no ionice" "$(show iac-noio)"

# orc --background: the detached run is guarded too
R="$T/orc/csi-spl-orc/src/bash/tests/run-all-tests.sh"
run orc-bg "$R" -- --background "$T/orc-bg.result"
for _ in $(seq 300); do [[ -f "$T/orc-bg.result" ]] && break; sleep 0.1; done
cp "$T/orc-bg.result.log" "$T/orc-bg.out" 2>/dev/null
[[ "$(cat "$T/orc-bg.result" 2>/dev/null)" == "rc=0 2/2 test files passed" ]] && hand_ok orc-bg \
  && pass "6. orc --background by hand: the detached run is niced, one file at a time" \
  || fail "6. orc --background" "result=[$(cat "$T/orc-bg.result" 2>/dev/null)] $(show orc-bg)"

# --- api -----------------------------------------------------------------------
tree api
cp "$ROOT/csi-spl-api/src/bash/tests/hub-pg-pool.inc.sh" "$T/api/csi-spl-api/src/bash/tests/"
mkdir -p "$T/api/csi-spl-api/src/go/spool-hub-api"
cat >"$T/api/csi-spl-api/src/bash/use-go-toolchain.sh" <<'EOF'
spl_export_go_path() { echo "toolchain ni=$(ps -o ni= -p $$ | tr -d ' ')"; }
EOF
echo 'spl_warm_go_mod_cache() { :; }' >"$T/api/csi-spl-api/src/bash/warm-go-mod-cache.sh"
R="$T/api/csi-spl-api/src/bash/tests/run-all-tests.sh"
A=(HUB_SUITE_PART=pg SPL_API_TEST_TIER=fast)
run api-hand "$R" "${A[@]}"
grep -q '^suite: started by hand' "$T/api-hand.out" && grep -qx 'nice -n 19 .*' "$T/api-hand.calls" \
  && grep -qx 'toolchain ni=19' "$T/api-hand.out" && grep -qx 'SPL_API_TEST_JOBS=1: go -p=1, HUB_PG_GROUP_JOBS=1' "$T/api-hand.out" \
  && grep -q '^ALL csi-spl-api TESTS PASSED' "$T/api-hand.out" \
  && pass "1. api by hand: nice 19, go -p=1, one Postgres group at a time" || fail "1. api by hand" "$(show api-hand)"
run api-ci "$R" "${A[@]}" GITHUB_ACTIONS=true
! grep -q '^suite: \|^SPL_API_TEST_JOBS=' "$T/api-ci.out" && grep -qx "toolchain ni=$(ps -o ni= -p $$ | tr -d ' ')" "$T/api-ci.out" \
  && grep -q '^ALL csi-spl-api TESTS PASSED' "$T/api-ci.out" \
  && pass "2. api from the ci: unchanged (no nice, no -p)" || fail "2. api from the ci" "$(show api-ci)"
run api-gate "$R" "${A[@]}" SPL_SUITE_CALLER=gate
! grep -q '^suite: ' "$T/api-gate.out" && grep -qx 'toolchain ni=19' "$T/api-gate.out" \
  && grep -qx 'SPL_API_TEST_JOBS=\([1-4]\): go -p=\1, HUB_PG_GROUP_JOBS=\1' "$T/api-gate.out" \
  && grep -q '^ALL csi-spl-api TESTS PASSED' "$T/api-gate.out" \
  && pass "2. api from the gate: no re-run, nice 19, go -p from the cores" || fail "2. api from the gate" "$(show api-gate)"
run api-jobs "$R" "${A[@]}" SPL_API_TEST_JOBS=3
grep -qx 'SPL_API_TEST_JOBS=3: go -p=3, HUB_PG_GROUP_JOBS=3' "$T/api-jobs.out" && grep -qx 'toolchain ni=19' "$T/api-jobs.out" \
  && pass "3. api by hand with SPL_API_TEST_JOBS=3: niced, taken as given" || fail "3. api SPL_API_TEST_JOBS=3" "$(show api-jobs)"
run api-bad "$R" "${A[@]}" SPL_API_TEST_JOBS=x
[[ "$(cat "$T/api-bad.rc")" == 2 ]] && grep -q 'SPL_API_TEST_JOBS must be 1..99' "$T/api-bad.out" \
  && pass "3. api: a bad SPL_API_TEST_JOBS is refused" || fail "3. api bad SPL_API_TEST_JOBS" "$(show api-bad)"
sed -i '/suite_hand_run_guard "/d; /^if .*GITHUB_ACTIONS/,/^fi/d' "$R"
run api-red "$R" "${A[@]}"
! grep -q '^suite: \|^SPL_API_TEST_JOBS=' "$T/api-red.out" && [[ ! -s "$T/api-red.calls" ]] \
  && pass "4. RED CONTROL: api without the guard runs a hand run unniced, go -p unset" || fail "4. RED CONTROL: api" "$(show api-red)"

# the gate marks its own runs
awk '/^do_check_pre_push\(\) \{/ { f = 1 } f && /^}/ { exit } f && /local -x SPL_SUITE_CALLER=gate/ { ok = 1 } END { exit !ok }' \
  "$ROOT/csi-spl-iac/src/bash/run/check-pre-push.func.sh" \
  && pass "7. do_check_pre_push exports SPL_SUITE_CALLER=gate to its parts" || fail "7. do_check_pre_push marks its runs"

echo "=== suite-hand-run: $fails failure(s)"
[[ "$fails" -eq 0 ]]
