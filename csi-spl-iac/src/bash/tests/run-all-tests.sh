#!/usr/bin/env bash
# Run every *.tst.sh next to this file; exit non-zero if any fails.
#
# Each test runs under a PER-TEST TIMEOUT (IAC_TEST_TIMEOUT, default 120 s): a
# test that hangs (tf-steps render is network-bound and once hung an agent for
# five hours) is KILLED and counted as a FAILURE with its name, never a hang.
# This is what makes the pre-push hook (which runs this suite) safe to gate on.
#
# IAC_TEST_TIER=fast (CLE-77824) is the pre-push hook's tier. It leaves out every
# test whose header carries the line '# pre-push-tier: slow' (terraform validate,
# the tpl-gen renders: minutes, and a toolchain a worktree does not have) and
# names each one. CI (workflow 10) never sets it and runs them all. In the fast
# tier a test that prints 'SKIP:' FAILS: a check the hook keeps must really run,
# so a missing tool is a loud failure, never a green that tested nothing.
#
# Perf round 4, C2: the files run IAC_TEST_JOBS at a time (default 6 on CI,
# 4 elsewhere, so the pre-push hook gains too; 1 = one at a time). Each file's
# output is buffered to its own file and printed in suite order with its own
# verdict, exactly as a serial run prints it. A test whose first 40 lines carry
# the line '# serial' (it shares a fixed /tmp path, $HOME or tmux state with
# another test) runs alone, after the pool.
#
# A test whose first 40 lines carry '# test-timeout: <s>' gets max(<s>,
# IAC_TEST_TIMEOUT) instead (c-411): a named heavy test that is merely slow on a
# loaded runner is not a hang, and every other file keeps the tight bound. Each
# file's verdict block ends with its wall time, so the next such red is measured.
#
# IAC_TEST_ONLY="<a.tst.sh> <b.tst.sh>" runs only the files named (basenames):
# the pre-push part iac-cross (check-pre-push-cross.func.sh) runs the tests
# that read the files an orc/api/doc push touched. A name with no file FAILS.
set -uo pipefail
# Spec 207 rule 4 (SPL-7988): no test inherits the box's zone; one that needs
# another zone names it.
export TZ=UTC
# SPL-1874: no test reads or writes the box's private overlay (test-lib.inc.sh too)
export SPL_PRIVATE_CNF="${SPL_PRIVATE_CNF_FOR_TESTS:-/nonexistent/spl-private-cnf-for-tests.yaml}"
# A git hook (pre-push) exports GIT_DIR (+ GIT_PREFIX): inherited, it turns a
# test fixture's `git -C "$T/app" init/remote` into a write on the CALLER's
# repo (2026-10-06: a shared .git/config got core.bare=true and a fixture origin).
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PREFIX
dir=$(cd "$(dirname "$0")" && pwd)
# SPL-8968: a run started by hand, not by the gate or CI, re-runs itself
# under nice 19 + ionice -c3, one file at a time unless IAC_TEST_JOBS is set.
# A copy of this file with no lib beside it (a test's fixture) runs as before.
SUITE_HAND_RUN=0
if [[ -f "$dir/../../../lib/bash/funcs/suite-hand-run.func.sh" ]]; then
  # shellcheck source=../../../lib/bash/funcs/suite-hand-run.func.sh
  . "$dir/../../../lib/bash/funcs/suite-hand-run.func.sh"
  suite_hand_run_guard "$dir/run-all-tests.sh"
fi
to="${IAC_TEST_TIMEOUT:-120}"
tier="${IAC_TEST_TIER:-full}"
case "$tier" in full|fast) ;; *) echo "IAC_TEST_TIER must be full or fast (got '$tier')" >&2; exit 2 ;; esac
njobs="${IAC_TEST_JOBS:-}"
if [[ -z "$njobs" ]]; then
  if [[ "${GITHUB_ACTIONS:-}" == true ]]; then njobs=6; else njobs=4; fi
  (( SUITE_HAND_RUN )) && njobs=1
fi
[[ "$njobs" =~ ^[1-9][0-9]*$ ]] || { echo "IAC_TEST_JOBS must be a positive integer (got '$njobs')" >&2; exit 2; }
# SPL-7125: the suite holds one of the box's gate slots (at most N heavy test
# runs at once on a box, the rest wait; gate-slot.func.sh); none under a gate
# that already holds one, none in CI, none with SPL_GATE_SLOTS=0.
# shellcheck source=../../../lib/bash/funcs/gate-slot.func.sh
. "$dir/../../../lib/bash/funcs/gate-slot.func.sh"
gate_slot_acquire "iac suite $(basename "$(cd "$dir/../../../.." && pwd)")"
fails=0 n=0 slow=0 bad=()
work="$(mktemp -d)"
trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$work"' EXIT
trap 'exit 130' INT TERM
pool=() serial=()
# file_to <file>: that file's timeout in seconds.
file_to() {
  local own
  own=$(sed -nE '1,40{/^# test-timeout: [1-9][0-9]*( |$)/{s/^# test-timeout: ([0-9]+).*/\1/p;q}}' "$1")
  if [[ -n "$own" ]] && (( own > to )); then echo "$own"; else echo "$to"; fi
}
only=" ${IAC_TEST_ONLY:-} "
for o in ${IAC_TEST_ONLY:-}; do
  [[ -f "$dir/$o" ]] || { echo "IAC_TEST_ONLY names no test file: $o" >&2; exit 2; }
done
for t in "$dir"/*.tst.sh; do
  [[ -f "$t" ]] || continue
  [[ -n "${IAC_TEST_ONLY:-}" && "$only" != *" $(basename "$t") "* ]] && continue
  if [[ "$tier" == fast ]] && head -40 "$t" | grep -E '^# pre-push-tier: slow( |$)' >/dev/null; then
    echo "SKIP-TIER (fast tier; CI workflow 10 runs it): $(basename "$t")"; slow=$((slow + 1))
    continue
  fi
  if head -40 "$t" | grep -E '^# serial( |$)' >/dev/null; then serial+=("$t"); else pool+=("$t"); fi
done
files=("${pool[@]}" "${serial[@]}")
n=${#files[@]}
# start <i>: run file i in the background under the timeout; <i>.rc appears
# only once the file is done, so an existing <i>.rc means <i>.out is complete.
start() {
  ( rc=0 t0=$SECONDS; timeout -k 5 "$(file_to "${files[$1]}")" bash "${files[$1]}" </dev/null >"$work/$1.out" 2>&1 || rc=$?
    echo "$((SECONDS - t0))" >"$work/$1.secs"
    echo "$rc" >"$work/$1.rc.tmp"; mv "$work/$1.rc.tmp" "$work/$1.rc" ) &
}
next=0
flush() {
  local name rc out
  while (( next < n )) && [[ -f "$work/$next.rc" ]]; do
    name=$(basename "${files[$next]}") rc=$(cat "$work/$next.rc") out="$work/$next.out"
    echo "=== $name"
    cat "$out"
    if [[ "$rc" -eq 124 || "$rc" -eq 137 ]]; then
      echo "TIMED OUT (>$(file_to "${files[$next]}")s), killed: $name"; fails=$((fails + 1))
      bad+=("$name (timed out >$(file_to "${files[$next]}")s)")
    elif [[ "$rc" -ne 0 ]]; then
      echo "FAILED: $name"; fails=$((fails + 1)); bad+=("$name")
    elif [[ "$tier" == fast ]] && grep -q '^SKIP:' "$out"; then
      echo "FAILED: $name SKIPPED a check in the fast tier ($(grep -m1 '^SKIP:' "$out")) -- install what it names, or mark the test '# pre-push-tier: slow' so CI owns it"
      fails=$((fails + 1)); bad+=("$name (skipped a check)")
    fi
    echo "--- $name took $(cat "$work/$next.secs")s"
    next=$((next + 1))
  done
}
running=0
for ((i = 0; i < ${#pool[@]}; i++)); do
  if (( running >= njobs )); then wait -n; running=$((running - 1)); flush; fi
  start "$i"; running=$((running + 1))
done
wait; flush
for ((i = ${#pool[@]}; i < n; i++)); do start "$i"; wait; flush; done
# The summary names what did not pass (c-729): in a 2,700-line CI log the
# per-file verdicts sit hundreds of lines up.
summary="=== $((n - fails))/$n test files passed (tier=$tier, $slow left to CI)"
if (( ${#bad[@]} )); then summary+="; not passing: $(printf '%s, ' "${bad[@]}")"; summary="${summary%, }"; fi
echo "$summary"
[[ "$fails" -eq 0 ]]
