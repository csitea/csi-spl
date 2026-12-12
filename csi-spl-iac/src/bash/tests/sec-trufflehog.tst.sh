#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_sec_trufflehog fails closed, its negative control can fail, and a
#          VERIFIED secret reddens the gate. TruffleHog here is a stub emitting
#          JSON. The real tool runs from .github/workflows/64_trufflehog.yml.
#          SPL-7827: a file list over the 128 KB cap of one env string (the
#          pre-push full mode's whole tree) reaches the scan through a file
#          (SEC_TRUFFLEHOG_FILES_FROM) and in argv batches, never E2BIG.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
FUNC="$PROJ_ROOT/src/bash/run/sec-trufflehog.func.sh"
WF="$APP_ROOT/.github/workflows/64_trufflehog.yml"

fails=0

require_action "$FUNC"
command -v python3 >/dev/null 2>&1 || { echo "FAIL: python3 required"; exit 1; }

do_log() { printf '%s\n' "$*"; }
# shellcheck source=../run/sec-trufflehog.func.sh
source "$FUNC"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
ROOT="$T/root"; mkdir -p "$ROOT"
# The control's kept verdicts go to this run's own cache, never the user's.
export XDG_CACHE_HOME="$T/cache"


# --- missing binary fails closed --------------------------------------------
set +e
out=$(SEC_TRUFFLEHOG_ROOT="$ROOT" SEC_TRUFFLEHOG_BIN=not-a-th do_sec_trufflehog 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'not on PATH' <<<"$out" \
  && pass "a missing trufflehog fails closed" || fail "missing trufflehog not closed (rc=$rc)"

# --- CONTROL: a stub that detects nothing in control phase fails -------------
stub trufflehog 'exit 0'
set +e
out=$(PATH="$T/bin:$PATH" SEC_TRUFFLEHOG_ROOT="$ROOT" do_sec_trufflehog 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'control:' <<<"$out" \
  && pass "CONTROL: a silent trufflehog fails the action" || fail "CONTROL: silent trufflehog accepted (rc=$rc)"

# --- control detects, scan finds no verified -> passes ----------------------
stub trufflehog 'if [[ "${SEC_TRUFFLEHOG_PHASE:-}" == control ]]; then echo "{\"DetectorName\":\"AWS\"}"; fi'
set +e
out=$(PATH="$T/bin:$PATH" SEC_TRUFFLEHOG_ROOT="$ROOT" do_sec_trufflehog 2>&1); rc=$?
set -e
[[ "$rc" -eq 0 ]] && grep -q 'no verified' <<<"$out" \
  && pass "control then a clean tree passes" || { fail "clean scan did not pass (rc=$rc)"; sed 's/^/    | /' <<<"$out"; }

# --- a verified secret fails ------------------------------------------------
stub trufflehog 'if [[ "${SEC_TRUFFLEHOG_PHASE:-}" == control ]]; then echo "{\"DetectorName\":\"AWS\"}"; else echo "{\"DetectorName\":\"AWS\",\"SourceMetadata\":{\"Data\":{\"Filesystem\":{\"file\":\"x/leak.env\"}}}}"; fi'
set +e
out=$(PATH="$T/bin:$PATH" SEC_TRUFFLEHOG_ROOT="$ROOT" do_sec_trufflehog 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'VERIFIED' <<<"$out" \
  && pass "a verified secret fails the gate" || fail "verified secret did not fail (rc=$rc)"

# --- the control's verdict is kept per (binary, func file, version) ----------
# The stub logs each call's phase; count the control calls of a run sequence.
CALLS="$T/calls"
log_stub() {
  mkdir -p "$T/bin"
  {
    printf '#!/bin/bash\n# %s\n' "$1"
    printf 'echo "${SEC_TRUFFLEHOG_PHASE:-}" >>"%s"\n' "$CALLS"
    printf '%s\n' '[[ "${SEC_TRUFFLEHOG_PHASE:-}" == control ]] && echo "{\"DetectorName\":\"AWS\"}"' 'exit 0'
  } >"$T/bin/trufflehog"
  chmod +x "$T/bin/trufflehog"
}
ctl_calls() { grep -cx control "$CALLS" 2>/dev/null || true; }
th() { PATH="$T/bin:$PATH" SEC_TRUFFLEHOG_ROOT="$ROOT" do_sec_trufflehog >"$T/th.out" 2>&1; }
export XDG_CACHE_HOME="$T/cache-keep"; : >"$CALLS"
log_stub v1
th && th
c=$(ctl_calls)
[[ "$c" -eq 1 ]] && grep -q 'control: kept for' "$T/th.out" \
  && pass "two runs, one binary: 1 control call" || fail "two runs, one binary: $c control calls (want 1)"
log_stub v2
th; c=$(ctl_calls)
[[ "$c" -eq 2 ]] && pass "a changed binary (new sha256) runs the control again" || fail "changed binary: $c control calls (want 2)"
SEC_TRUFFLEHOG_BIN="$T/bin/trufflehog" th; c=$(ctl_calls)
[[ "$c" -eq 2 ]] && pass "bare name on PATH and full path are one key" || fail "full path: $c control calls (want 2)"
cp "$FUNC" "$T/func-copy.sh"; printf '# one byte\n' >>"$T/func-copy.sh"
c=$( (source "$T/func-copy.sh"; th; th) ; ctl_calls)
[[ "$c" -eq 3 ]] && pass "a changed func file runs the control again (once)" || fail "changed func file: $c control calls (want 3)"
stub trufflehog 'exit 0'
set +e
th; rc1=$?; th; rc2=$?
set -e
[[ "$rc1" -ne 0 && "$rc2" -ne 0 ]] && grep -q 'control:' "$T/th.out" \
  && pass "CONTROL: a silent trufflehog still fails on its second run" || fail "CONTROL: silent second run rc=$rc1/$rc2"
: >"$T/not-a-dir"; export XDG_CACHE_HOME="$T/not-a-dir"; : >"$CALLS"
log_stub v3
set +e
th && th; rc=$?
set -e
c=$(ctl_calls)
[[ "$rc" -eq 0 && "$c" -eq 2 ]] && pass "an unwritable cache only costs the control run" || fail "unwritable cache: rc=$rc, $c control calls (want 0, 2)"
export XDG_CACHE_HOME="$T/cache"

# --- SPL-7827: a whole-tree list goes through a file, never one env var ------
# The pre-push full mode lists every tracked file (~700 KB on the tree). In one
# env var that is over MAX_ARG_STRLEN (32 pages = 128 KB): every exec, mktemp
# first, failed with E2BIG and the scanner never started.
BIG="$T/big"; mkdir -p "$BIG"
pad=$(printf 'p%.0s' {1..150})
for i in $(seq 1 1200); do : >"$BIG/f-$i-$pad.txt"; done
biglist=$(cd "$BIG" && ls -1)
[[ "${#biglist}" -gt 131072 ]] && pass "SPL-7827 setup: the list is ${#biglist} B, over the 128 KB env-string cap" \
  || fail "SPL-7827 setup: list only ${#biglist} B, the RED leg below proves nothing"
# The scan stub records each scan call's target count (args before the flags).
SCANS="$T/scans"
stub trufflehog "if [[ \"\${SEC_TRUFFLEHOG_PHASE:-}\" == control ]]; then echo '{\"DetectorName\":\"AWS\"}'; exit 0; fi
n=0; for a in \"\$@\"; do [[ \"\$a\" == --* ]] && break; [[ -f \"\$a\" ]] && n=\$((n+1)); done; echo \"\$n\" >>\"$SCANS\""
export XDG_CACHE_HOME="$T/cache-big"
# RED: the old form (the list itself in the env) cannot even start a process.
set +e
out=$( (export SEC_TRUFFLEHOG_FILES="$biglist"; /bin/true) 2>&1 ); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -qi 'argument list too long' <<<"$out" \
  && pass "RED: the list in one env var fails every exec with E2BIG" \
  || fail "RED: the list in one env var did not E2BIG (rc=$rc) -- the GREEN leg proves nothing"
# GREEN: the pre-push lint part's runner (full-mode selection) scans them all.
# shellcheck source=../run/check-pre-push-lint.func.sh
source "$PROJ_ROOT/src/bash/run/check-pre-push-lint.func.sh"
declare -A _PPL_FILES=([lint-trufflehog]="$biglist")
: >"$SCANS"
set +e
out=$(PATH="$T/bin:$PATH" _ppl_run_one lint-trufflehog "$BIG" 2>&1); rc=$?
set -e
got=$(awk '{s+=$1} END {print s+0}' "$SCANS")
[[ "$rc" -eq 0 && "$got" -eq 1200 ]] && grep -q 'no verified' <<<"$out" \
  && pass "GREEN: the lint part starts and scans all 1200 files of the long list" \
  || { fail "GREEN: long list rc=$rc scanned=$got (want 0, 1200)"; sed 's/^/    | /' <<<"$out" | tail -5; }
# argv batches: 1200 targets at 500 per call is 3 calls, 1200 targets in all.
: >"$SCANS"
printf '%s\n' "$biglist" >"$T/big.list"
out=$(PATH="$T/bin:$PATH" SEC_TRUFFLEHOG_ROOT="$BIG" SEC_TRUFFLEHOG_FILES_FROM="$T/big.list" SEC_TRUFFLEHOG_BATCH=500 do_sec_trufflehog 2>&1) || true
[[ "$(wc -l <"$SCANS")" -eq 3 && "$(paste -sd' ' "$SCANS")" == "500 500 200" ]] \
  && pass "the targets go to trufflehog in argv batches (500 500 200)" \
  || fail "batches: $(paste -sd' ' "$SCANS") (want 500 500 200)"
# touched-files mode unchanged: SEC_TRUFFLEHOG_FILES still names the files.
set +e; : >"$SCANS"; f1=$(head -1 <<<"$biglist"); f2=$(sed -n 2p <<<"$biglist")
out=$(PATH="$T/bin:$PATH" SEC_TRUFFLEHOG_ROOT="$BIG" SEC_TRUFFLEHOG_FILES="$f1"$'\n'"$f2"$'\n'"gone.txt" do_sec_trufflehog 2>&1); rc=$?
set -e
[[ "$rc" -eq 0 && "$(paste -sd' ' "$SCANS")" == "2" ]] \
  && pass "SEC_TRUFFLEHOG_FILES (touched files) scans the 2 present files in one call" \
  || fail "touched mode: rc=$rc scans=$(paste -sd' ' "$SCANS") (want 0, 2)"
# N2: a listed file that is not on disk (deleted in the range) stays skipped,
# but the count is logged, so scanned != listed is visible.
grep -q 'listed 3, scanned 2, absent 1' <<<"$out" \
  && pass "N2: the log says listed 3, scanned 2, absent 1" \
  || fail "N2: no 'listed 3, scanned 2, absent 1' line: $(grep -m1 'trufflehog' <<<"$out")"
# a list file that is not there fails closed, never a skip.
set +e
out=$(PATH="$T/bin:$PATH" SEC_TRUFFLEHOG_ROOT="$BIG" SEC_TRUFFLEHOG_FILES_FROM="$T/no-such.list" do_sec_trufflehog 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'not a readable file' <<<"$out" \
  && pass "a missing SEC_TRUFFLEHOG_FILES_FROM fails closed" || fail "missing list file accepted (rc=$rc)"
# W1: an empty but readable list file is a broken caller: it fails closed.
: >"$T/empty.list"
set +e
out=$(PATH="$T/bin:$PATH" SEC_TRUFFLEHOG_ROOT="$BIG" SEC_TRUFFLEHOG_FILES_FROM="$T/empty.list" do_sec_trufflehog 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'lists no file' <<<"$out" \
  && pass "W1: an empty SEC_TRUFFLEHOG_FILES_FROM fails closed" || fail "W1: empty list file accepted (rc=$rc)"
# W2: a batch whose trufflehog call dies (exit 1 = scanner error; a finding
# exits 0 without --fail) fails the part, never a PASS by scanning less.
stub trufflehog "if [[ \"\${SEC_TRUFFLEHOG_PHASE:-}\" == control ]]; then echo '{\"DetectorName\":\"AWS\"}'; exit 0; fi
echo x >>\"$SCANS\"; [[ \$(wc -l <\"$SCANS\") -eq 2 ]] && { echo 'boom: batch died' >&2; exit 1; }; exit 0"
: >"$SCANS"
set +e
out=$(PATH="$T/bin:$PATH" SEC_TRUFFLEHOG_ROOT="$BIG" SEC_TRUFFLEHOG_FILES_FROM="$T/big.list" SEC_TRUFFLEHOG_BATCH=500 do_sec_trufflehog 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 && "$(wc -l <"$SCANS")" -eq 3 ]] && grep -q 'batch 2 (targets 501..1000) exited 1' <<<"$out" && grep -q 'boom: batch died' <<<"$out" \
  && pass "W2: trufflehog exits 1 in batch 2 of 3 -> the part FAILs and names the batch" \
  || { fail "W2: a dead batch 2 gave rc=$rc after $(wc -l <"$SCANS") call(s) (want non-zero, 3)"; sed 's/^/    | /' <<<"$out" | tail -4; }
# W3: the lint part hands the list over as /dev/fd/N, never a TMPDIR file a
# killed run would leave behind; the TMPDIR is empty after the run.
stub trufflehog "if [[ \"\${SEC_TRUFFLEHOG_PHASE:-}\" == control ]]; then echo '{\"DetectorName\":\"AWS\"}'; exit 0; fi
printf '%s\\n' \"\${SEC_TRUFFLEHOG_FILES_FROM:-unset}\" >>\"$SCANS\""
: >"$SCANS"; mkdir -p "$T/tmpd"
_PPL_FILES[lint-trufflehog]="$f1"
set +e
out=$(TMPDIR="$T/tmpd" PATH="$T/bin:$PATH" _ppl_run_one lint-trufflehog "$BIG" 2>&1); rc=$?
set -e
[[ "$rc" -eq 0 && "$(head -1 "$SCANS")" == /dev/fd/* && -z "$(ls -A "$T/tmpd")" ]] \
  && pass "W3: the lint part passes the list as $(head -1 "$SCANS"), TMPDIR empty after" \
  || fail "W3: list via '$(head -1 "$SCANS")' rc=$rc, TMPDIR left: $(ls -A "$T/tmpd" | paste -sd' ' -)"
# N1: the FAIL's reproduce line carries the list via /dev/fd too: run with the
# full 1200-file list (over the 128 KB cap) it reaches the action, no E2BIG.
_PPL_FILES[lint-trufflehog]="$biglist"
repro=$(_ppl_repro lint-trufflehog)
probe="${repro#cd csi-spl-iac && }"; probe="${probe% ./run -a do_sec_trufflehog} /bin/sh -c 'cat \"\$SEC_TRUFFLEHOG_FILES_FROM\"'"
set +e
got=$(cd "$BIG" && bash <<<"$probe" 2>&1); rc=$?  # stdin: as pasted, the line is never one argv
set -e
[[ "$repro" != *"SEC_TRUFFLEHOG_FILES="* && "$rc" -eq 0 && "$got" == "$biglist" ]] \
  && pass "N1: the reproduce line passes the 1200-file list via SEC_TRUFFLEHOG_FILES_FROM, no E2BIG" \
  || fail "N1: reproduce line rc=$rc, list match=$([[ "$got" == "$biglist" ]] && echo y || echo n): ${repro:0:120}"
export XDG_CACHE_HOME="$T/cache"

# --- the workflow actually invokes the action -------------------------------
if [[ -f "$WF" ]]; then
  miss=0
  for needle in 'do_sec_trufflehog' 'trufflesecurity/trufflehog' "$_SEC_TRUFFLEHOG_VER"; do
    grep -qF "$needle" "$WF" || { fail "workflow missing $needle"; miss=1; }
  done
  (( miss )) || pass "64_trufflehog.yml installs the pinned trufflehog and runs the action"
else
  fail "no workflow at $WF"
fi

[[ "$fails" -eq 0 ]] && echo "PASS: all sec-trufflehog.tst.sh assertions"
exit "$fails"
