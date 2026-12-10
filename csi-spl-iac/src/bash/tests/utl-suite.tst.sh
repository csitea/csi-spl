#!/usr/bin/env bash
#------------------------------------------------------------------------------
# The csi-spl-utl suite inside the iac suite (SPL-2221). csi-spl-utl has no CI
# job of its own; a push touching csi-spl-utl/** classifies as parts=all
# (ci-doc-only.sh), so the iac job of workflow 10 runs this file and, through
# it, every csi-spl-utl/src/bash/tests/*.tst.sh (the reliability round rows).
#   1. at least one utl test exists (a moved dir must not pass as green)
#   2. each utl test exits 0; a red one is named
# SPL-7637: the files run UTL_TEST_JOBS at a time (default 4; 1 = one at a
# time), each buffered and printed in suite order with its wall time; a file
# whose first 40 lines carry '# serial' runs alone, after the pool. One at a
# time the 29 files took 316 s at load1 21..35 on 16 cores (n=1), past this
# file's 300 s cap; home-review-scratch-sweep alone took 183 s of it.
#------------------------------------------------------------------------------
# test-timeout: 300 -- 123 s solo at load1 116..134 on 16 cores (c-746, n=1), rc 0; the 120 s default killed it in the pre-push hook (c-746 05:22:55Z, c-735 05:03:22Z, 2026-11-13); 300 = the peer headers, 2.4x that one sample
set -uo pipefail

dir=$(cd "$(dirname "$0")" && pwd)
utl_tests="${UTL_SUITE_DIR:-$(cd "$dir/../../../.." && pwd)/csi-spl-utl/src/bash/tests}"
njobs="${UTL_TEST_JOBS:-4}"
[[ "$njobs" =~ ^[1-9][0-9]*$ ]] || { echo "UTL_TEST_JOBS must be a positive integer (got '$njobs')" >&2; exit 2; }

work="$(mktemp -d)"
trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$work"' EXIT
trap 'exit 130' INT TERM
pool=() serial=()
shopt -s nullglob
for t in "$utl_tests"/*.tst.sh; do
  if head -40 "$t" | grep -E '^# serial( |$)' >/dev/null; then serial+=("$t"); else pool+=("$t"); fi
done
files=("${pool[@]}" "${serial[@]}")
n=${#files[@]}
if (( n == 0 )); then
  echo "FAIL: no csi-spl-utl test found under $utl_tests"
  exit 1
fi

# start <i>: run file i in the background; <i>.rc appears only once it is done
start() {
  ( rc=0 t0=$SECONDS; bash "${files[$1]}" </dev/null >"$work/$1.out" 2>&1 || rc=$?
    echo "$((SECONDS - t0))" >"$work/$1.secs"
    echo "$rc" >"$work/$1.rc.tmp"; mv "$work/$1.rc.tmp" "$work/$1.rc" ) &
}
fails=0 next=0
flush() {
  local name
  while (( next < n )) && [[ -f "$work/$next.rc" ]]; do
    name=$(basename "${files[$next]}")
    if [[ "$(cat "$work/$next.rc")" -eq 0 ]]; then
      echo "PASS: utl $name ($(cat "$work/$next.secs")s)"
    else
      # the whole tail, not only ^FAIL lines: a multi-line FAIL message would
      # otherwise show its first line alone in the CI log
      tail -n 60 "$work/$next.out" | sed 's/^/  | /'
      echo "FAIL: utl $name ($(cat "$work/$next.secs")s)"
      fails=$((fails + 1))
    fi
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
# a file whose runner died before its .rc (R7 a-365 N3) stops flush: fail closed
if (( next < n )); then
  echo "FAIL: utl $(basename "${files[$next]}") and $((n - next - 1)) after it left no exit code"
  fails=$((fails + n - next))
fi

echo "utl-suite: $n file(s), $fails failure(s), $njobs at a time"
[[ "$fails" -eq 0 ]]
