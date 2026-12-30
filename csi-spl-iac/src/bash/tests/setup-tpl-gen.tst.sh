#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_setup_tpl_gen (016 T003: the CI iac-suite's tpl-gen) clones the
#          PINNED cnf/tpl-gen.ref and builds the venv where the render test
#          looks for it -- offline, against a local git repo and a stubbed
#          python3 (the stub venv's pip records its argv).
#   1. no TPL_GEN_REPO_URL -> refused, nothing cloned (no default URL)
#   2. fresh: HEAD == the pin (not the remote's tip), venv python executable,
#      pip asked for the dependency list
#   3. re-run: kept, pip not called again (idempotent)
#   4. (SPL-10022) a venv whose python runs but imports nothing (a python
#      upgrade) or is gone: moved aside, never over an older copy, and rebuilt;
#      one of another python version that still imports is kept; a failing pip
#      or a new venv that imports nothing is FATAL; two runs at once build once
#   CONTROLS: a clone at another sha is refused and NOT moved; a non-sha pin
#   is refused; a pin the remote lacks fails.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

# a remote with two commits: the pin is the FIRST, the tip is the second
g() { git -C "$T/remote" -c user.name=t -c user.email=t@example.com "$@"; }
mkdir -p "$T/remote" && git -C "$T/remote" init -q
g commit -q --allow-empty -m pinned; PIN=$(g rev-parse HEAD)
g commit -q --allow-empty -m tip;    TIP=$(g rev-parse HEAD)

# python3 stub: `python3 -m venv <dir>` makes <dir>/bin/{python,pip}; pip logs
# its argv, and python imports the packages only once pip installed them.
# STUB_PIP: fail = offline, noop = installs nothing, slow = takes a second
mkdir -p "$T/stub"
cat >"$T/stub/python3" <<'EOF'
#!/bin/sh
[ "$1" = -m ] && [ "$2" = venv ] || exit 9
mkdir -p "$3/bin" && cat >"$3/bin/python" <<'SH1' && cat >"$3/bin/pip" <<'SH2' && chmod +x "$3/bin/python" "$3/bin/pip"
#!/bin/sh
[ -e "${0%/bin/python}/installed" ] || { echo "ModuleNotFoundError: No module named 'jq'" >&2; exit 1; }
SH1
#!/bin/sh
echo "pip $*" >>"$PIP_LOG"
case "$STUB_PIP" in fail) exit 1 ;; noop) exit 0 ;; slow) sleep 1 ;; esac
: >"${0%/bin/pip}/installed"
SH2
EOF
chmod +x "$T/stub/python3"

pin_ref() { mkdir -p "$T/proj/cnf"; echo "$1" >"$T/proj/cnf/tpl-gen.ref"; }
# run_setup <ref> [VAR=value ...] -> rc; output in $T/out. Ref "-" keeps the pin
# file as it is: runs at once must not write it, one would read it while empty
run_setup() {
  local ref="$1"; shift
  [[ "$ref" == - ]] || pin_ref "$ref"
  env PATH="$T/stub:$PATH" PIP_LOG="$T/pip.log" PROJ_PATH="$T/proj" APP_PATH="$T/app" "$@" bash -c '
    do_log() { echo "$*"; }
    source "'"$PROJ_ROOT"'/src/bash/run/setup-tpl-gen.func.sh"
    do_setup_tpl_gen' >"${OUT:-$T/out}" 2>&1
}
URL="TPL_GEN_REPO_URL=file://$T/remote"

run_setup "$PIN"; rc=$?
[[ $rc -ne 0 && ! -e "$T/app/tpl-gen" ]] && grep -q 'TPL_GEN_REPO_URL must be set' "$T/out" \
  && pass "no TPL_GEN_REPO_URL: refused, nothing cloned" || fail "no TPL_GEN_REPO_URL: rc=$rc $(cat "$T/out")"

run_setup "$PIN" "$URL"; rc=$?
[[ $rc -eq 0 ]] && pass "fresh setup exits 0" || fail "fresh setup rc=$rc $(cat "$T/out")"
[[ "$(git -C "$T/app/tpl-gen" rev-parse HEAD 2>/dev/null)" == "$PIN" ]] \
  && pass "HEAD is the pin, not the remote tip" || fail "HEAD is not the pin $PIN (tip $TIP)"
[[ -x "$T/app/tpl-gen/src/python/tpl-gen/.venv/bin/python" ]] \
  && pass "venv python where the render test looks" || fail "no venv python"
grep -qx 'pip install -q jinja2 pyyaml jq colorama rich pprintjson requests' "$T/pip.log" 2>/dev/null \
  && pass "pip installs the do_tpl_gen dependency list" || fail "pip argv: $(cat "$T/pip.log" 2>/dev/null)"

run_setup "$PIN" "$URL"; rc=$?
[[ $rc -eq 0 && $(wc -l <"$T/pip.log") -eq 1 ]] && pass "re-run keeps the clone and the venv" \
  || fail "re-run rc=$rc, pip calls $(wc -l <"$T/pip.log")"

# 4. SPL-10022: a venv that is there but cannot render
V="$T/app/tpl-gen/src/python/tpl-gen/.venv"
pips() { wc -l <"$T/pip.log"; }
kill_venv() { rm -f "$V/installed"; echo "$1" >"$V/mark"; }  # its python runs, imports nothing
printf 'version = 3.11.2\n' >"$V/pyvenv.cfg"
run_setup "$PIN" "$URL"; rc=$?
[[ $rc -eq 0 && -e "$V/pyvenv.cfg" && $(pips) -eq 1 ]] && pass "a venv of another python that still imports is kept" \
  || fail "other python version: rc=$rc $(cat "$T/out")"

kill_venv one; run_setup "$PIN" "$URL"; rc=$?
[[ $rc -eq 0 && $(pips) -eq 2 && -e "$V/installed" ]] && ! grep -q 'venv already' "$T/out" \
  && pass "a venv that imports nothing is rebuilt" || fail "dead venv: rc=$rc, pip calls $(pips), $(cat "$T/out")"
[[ "$(cat "$V.broken/mark" 2>/dev/null)" == one ]] && pass "... the old one is moved aside, not deleted" || fail "dead venv: no copy at $V.broken"
[[ "$(grep -c "No module named 'jq'.*moved aside" "$T/out")" -eq 1 ]] && pass "... and one line says why" || fail "dead venv: $(cat "$T/out")"

kill_venv two; run_setup "$PIN" "$URL"; rc=$?
[[ $rc -eq 0 && "$(cat "$V.broken/mark" "$V.broken.1/mark" 2>/dev/null | xargs)" == "one two" ]] \
  && pass "an older moved-aside copy is kept beside the new one" || fail "second aside: rc=$rc $(ls -d "$V"* 2>&1)"

rm -f "$V/bin/python"; ln -s "$T/no-such-python3.11" "$V/bin/python"
run_setup "$PIN" "$URL"; rc=$?
[[ $rc -eq 0 && -e "$V/installed" && -L "$V.broken.2/bin/python" ]] && pass "a venv whose python is gone is rebuilt" || fail "python gone: rc=$rc $(cat "$T/out")"

for how in fail noop; do
  kill_venv "$how"; run_setup "$PIN" "$URL" STUB_PIP="$how"; rc=$?
  [[ $rc -ne 0 && ! -e "$V" ]] && grep -q FATAL "$T/out" && ! grep -q 'venv already' "$T/out" \
    && pass "pip $how: FATAL, no half-built venv left" || fail "pip $how: rc=$rc $(cat "$T/out")"
  run_setup "$PIN" "$URL"; rc=$?
  [[ $rc -eq 0 && -e "$V/installed" ]] && pass "... and the next run builds it" || fail "after pip $how: rc=$rc $(cat "$T/out")"
done

kill_venv race; before=$(pips); rm -rf "$V".broken*; pin_ref "$PIN"
OUT="$T/out1" run_setup - "$URL" STUB_PIP=slow & p1=$!
OUT="$T/out2" run_setup - "$URL" STUB_PIP=slow & p2=$!
wait "$p1"; r1=$?; wait "$p2"; r2=$?
[[ $r1 -eq 0 && $r2 -eq 0 && $(($(pips) - before)) -eq 1 && "$(cat "$V".broken*/mark 2>/dev/null)" == race && -e "$V/installed" ]] \
  && pass "two runs at once: one builds, the other finds it" || fail "two at once: rc=$r1,$r2 pip +$(($(pips) - before)) $(cat "$T/out1" "$T/out2")"

# CONTROL: a clone at another sha is refused and left where it is
git -C "$T/app/tpl-gen" -c advice.detachedHead=false checkout -q "$TIP"
run_setup "$PIN" "$URL"; rc=$?
[[ $rc -ne 0 && "$(git -C "$T/app/tpl-gen" rev-parse HEAD)" == "$TIP" ]] && grep -q 'not the pinned' "$T/out" \
  && pass "control: a clone off the pin is refused and not moved" || fail "control: off-pin clone rc=$rc"

rm -rf "$T/app"
run_setup "main" "$URL"; rc=$?
[[ $rc -ne 0 && ! -e "$T/app/tpl-gen" ]] && pass "control: a non-sha pin is refused" || fail "control: non-sha pin rc=$rc"
run_setup "0123456789abcdef0123456789abcdef01234567" "$URL"; rc=$?
[[ $rc -ne 0 ]] && pass "control: a pin the remote lacks fails" || fail "control: unknown pin accepted"

# CONTROL: no cnf/tpl-gen.ref -> the read itself fails (its `|| return 1`),
# before the sha check, and nothing is cloned
rm -rf "$T/app" "$T/proj/cnf/tpl-gen.ref"
env PATH="$T/stub:$PATH" PIP_LOG="$T/pip.log" PROJ_PATH="$T/proj" APP_PATH="$T/app" "$URL" bash -c '
  do_log() { echo "$*"; }
  source "'"$PROJ_ROOT"'/src/bash/run/setup-tpl-gen.func.sh"
  do_setup_tpl_gen' >"$T/out" 2>&1; rc=$?
[[ $rc -ne 0 && ! -e "$T/app/tpl-gen" ]] && ! grep -q 'not a full sha' "$T/out" \
  && pass "control: a missing cnf/tpl-gen.ref fails at the read" || fail "control: missing ref rc=$rc $(cat "$T/out")"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
