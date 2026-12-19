#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_sec_shellcheck bounds every shellcheck batch (SPL-8519). A run
#          that follows sources grew to 8.2 GB over 3 h on one box and held a
#          gate slot. A hung or memory-eating run must fail within its cap and
#          name the file; a clean file in the same batch must still pass.
#------------------------------------------------------------------------------
# shellcheck disable=SC1091,SC2016,SC2015,SC2001,SC2317 # stub bodies are literal code; pass/fail chains as the sibling tests
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
FUNC="$PROJ_ROOT/src/bash/run/sec-shellcheck.func.sh"

fails=0

require_action "$FUNC"

do_log() { printf '%s\n' "$*"; }
# shellcheck source=../run/sec-shellcheck.func.sh
source "$FUNC"

tmp_dir

ROOT="$T/root"; R="$ROOT/csi-spl-iac/src/bash/run"
mkdir -p "$R"
for n in a b hang; do printf '#!/usr/bin/env bash\ntrue\n' >"$R/$n.func.sh"; done
printf '# empty\n' >"$ROOT/.shellcheck-warning-baseline.txt"
FILES=$'csi-spl-iac/src/bash/run/a.func.sh\ncsi-spl-iac/src/bash/run/hang.func.sh\ncsi-spl-iac/src/bash/run/b.func.sh'
CTL='if [[ "${SEC_SHELLCHECK_PHASE:-}" == control ]]; then echo "c.sh:1:1: error: g [SC2144]"; exit 1; fi'

# run_capped: the action under an outer 120 s guard, so the RED (no cap) ends.
run_capped() {
  set +e
  out=$(PATH="$T/bin:$PATH" SEC_SHELLCHECK_ROOT="$ROOT" SEC_SHELLCHECK_FILES="$FILES" \
    timeout -k 5 120 bash -c 'do_log() { printf "%s\n" "$*"; }; source "$1"; do_sec_shellcheck' _ "$FUNC" 2>&1)
  rc=$?
  set -e
}

# --- a hung shellcheck fails on the time cap, naming the file -----------------
stub shellcheck "$CTL"'
for f in "$@"; do [[ "$f" == */hang.func.sh ]] && exec sleep 600; done; exit 0'
SEC_SHELLCHECK_TIMEOUT=2 run_capped
[[ "$rc" -ne 0 && "$rc" -ne 124 && "$rc" -ne 137 ]] && grep -q 'cap: .*/hang.func.sh: .*time' <<<"$out" \
  && ! grep -q 'cap: .*/a.func.sh' <<<"$out" && ! grep -q 'cap: .*/b.func.sh' <<<"$out" \
  && pass "a hung shellcheck fails on SEC_SHELLCHECK_TIMEOUT and names only hang.func.sh" \
  || { fail "hung shellcheck not bounded (rc=$rc)"; sed 's/^/    | /' <<<"$out"; }

# --- an out-of-memory shellcheck (exit 251, as the real binary) names the file
stub shellcheck "$CTL"'
for f in "$@"; do [[ "$f" == */hang.func.sh ]] && { echo "shellcheck: out of memory" >&2; exit 251; }; done; exit 0'
run_capped
[[ "$rc" -ne 0 && "$rc" -ne 124 ]] && grep -q 'cap: .*/hang.func.sh: .*memory' <<<"$out" \
  && ! grep -q 'cap: .*/a.func.sh' <<<"$out" \
  && pass "an out-of-memory shellcheck fails and names only hang.func.sh" \
  || { fail "out-of-memory shellcheck not named (rc=$rc)"; sed 's/^/    | /' <<<"$out"; }

# --- a runtime that refuses to start under the cap (exit 1 + "too low", as the
# CI runner's shellcheck under a 128 MB cap) is the memory cap, never findings
stub shellcheck "$CTL"'
for f in "$@"; do [[ "$f" == */hang.func.sh ]] && { echo "shellcheck: the current resource limit for virtual memory (ulimit -v or RLIMIT_AS) is too low." >&2; exit 1; }; done; exit 0'
run_capped
[[ "$rc" -ne 0 ]] && grep -q 'cap: .*/hang.func.sh: .*memory' <<<"$out" \
  && ! grep -q 'cap: .*/a.func.sh' <<<"$out" \
  && pass "a runtime too big for the cap (exit 1, too low) fails and names only hang.func.sh" \
  || { fail "runtime refusing the cap passed as findings (rc=$rc)"; sed 's/^/    | /' <<<"$out"; }

# --- CONTROL: a batch slow only as a whole re-runs per file and passes ---------
# Each file takes 1 s; the batch of 3 is over a 2 s cap, each file alone is not.
stub shellcheck "$CTL"'
[[ "${SEC_SHELLCHECK_PHASE:-}" == warn ]] && sleep "$(( $# - 4 ))"; exit 0'
SEC_SHELLCHECK_TIMEOUT=2 run_capped
[[ "$rc" -eq 0 ]] && ! grep -q 'cap: ' <<<"$out" \
  && pass "CONTROL: a batch over the cap only as a whole passes on the per-file re-run" \
  || { fail "slow batch failed (rc=$rc)"; sed 's/^/    | /' <<<"$out"; }

# --- the stub sees the memory cap ----------------------------------------------
stub shellcheck "$CTL"'
[[ "${SEC_SHELLCHECK_PHASE:-}" == warn ]] && ulimit -v >>"'"$T"'/ulimit"; exit 0'
SEC_SHELLCHECK_MEM_KB=777216 run_capped
[[ "$rc" -eq 0 ]] && [[ "$(sort -u "$T/ulimit" 2>/dev/null)" == 777216 ]] \
  && pass "every batch runs under ulimit -v SEC_SHELLCHECK_MEM_KB" \
  || { fail "memory cap not applied (rc=$rc, ulimit: $(sort -u "$T/ulimit" 2>/dev/null | tr '\n' ' '))"; sed 's/^/    | /' <<<"$out"; }

# --- real shellcheck: a file over a small memory cap is named, a tiny one passes
REAL_SC="$(command -v shellcheck 2>/dev/null || true)"
if [[ -n "$REAL_SC" ]]; then
  P="$T/plant"; mkdir -p "$P"
  printf '#!/bin/bash\ntrue\n' >"$P/tiny.sh"
  { echo '#!/usr/bin/env bash'
    for i in $(seq 1 1500); do echo "f$i() { local a=\"\$1\"; [[ -n \"\$a\" ]] && echo \"\$a\" | grep -q x && f$((i + 1)) \"\$a\"; }"; done
  } >"$P/big.sh"
  set +e
  SEC_SHELLCHECK_MEM_KB=131072 _sec_shellcheck_par "$REAL_SC" warning warn "$T/r.log" "$P/tiny.sh" "$P/big.sh"; prc=$?
  set -e
  # tiny.sh passes, unless this binary's runtime cannot start under 128 MB at
  # all (the CI runner's asks 144 MiB): then it is named for the memory cap too.
  tiny_ok=1
  grep -q "cap: $P/tiny.sh" "$T/r.log" && ! grep -q "cap: $P/tiny.sh: .*memory" "$T/r.log" && tiny_ok=0
  [[ "$prc" -eq 2 && "$tiny_ok" -eq 1 ]] && grep -q "cap: $P/big.sh: .*memory" "$T/r.log" \
    && pass "real shellcheck: big.sh over a 128 MB cap is named, tiny.sh passes or is named for the same cap" \
    || { fail "real shellcheck cap (rc=$prc)"; sed 's/^/    | /' "$T/r.log"; }
else
  pass "(no shellcheck on this host; real-tool cap leg not applicable)"
fi

[[ "$fails" -eq 0 ]] && echo "PASS: all sec-shellcheck-cap.tst.sh assertions"
exit "$fails"
