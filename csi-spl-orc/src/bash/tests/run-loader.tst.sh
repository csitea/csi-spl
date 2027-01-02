#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: run-loader.inc.sh (SPL-10288), on a fixture tree of four run files
# that each fork dirname as they load:
#   1. a shell with the run files it needs: rl_check green, its control counts
#   2. a needed run file left out: the missing function and its file are named,
#      red; a refusal that "passes" only because the guard is missing is red too
#   3. a shell that sources every run file again (the old loop): red, counted
#   4. a stem with no file: the shell stops (97), red
#   5. a function that two run files define, the later one left out: red;
#      CONTROL both loaded in file order: green
#   6. a stub defined before the load that a run file left out also defines: red
#   7. a test with its own PATH is still counted; two tests side by side do not
#      share a log
#   8. a listed file that probes (declare -F) a function of another run file:
#      that file is loaded too; CONTROL every file sourced again is still red
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
# shellcheck source=run-loader.inc.sh
source "$TEST_DIR/run-loader.inc.sh"
fails=0
TOP="$T" FIX="$T/fix"
mkdir -p "$FIX/lib/bash/funcs" "$FIX/src/bash/run"
echo 'lib_fn() { echo lib; }' >"$FIX/lib/bash/funcs/lib.func.sh"
for s in dupa dupb one three two zed; do
  printf 'D_%s=$(dirname "${BASH_SOURCE[0]}")\n%s_fn() { echo %s; }\n' "$s" "$s" "$s" >"$FIX/src/bash/run/$s.func.sh"
done
printf 'probe_fn() { declare -F zed_fn >/dev/null && echo zed || echo none; }\n' >"$FIX/src/bash/run/probe.func.sh"
echo 'dup_fn() { echo a; }' >>"$FIX/src/bash/run/dupa.func.sh"
echo 'dup_fn() { echo b; }' >>"$FIX/src/bash/run/dupb.func.sh"

# case <n> <run list> <snippet> [env...] -> "<rl_check fails> <snippet rc>", rl_check's lines in $TOP/<n>.out
case_() {
  local n="$1" list="$2" snip="$3"; shift 3
  # shellcheck disable=SC2034 # rl_init reads PROJ_ROOT
  ( T="$TOP/c$n" PROJ_ROOT="$FIX"; mkdir -p "$T"; rl_init "$list"
    env "$@" bash -c "$snip" >"$TOP/$n.run" 2>&1; rc=$?
    fails=0; rl_check "c$n" >"$TOP/$n.out"; echo "$fails $rc" )
}
ok() { [[ "$2" == "$3" ]] && pass "$1" || fail "$1: got '$2', want '$3': $(grep FAIL "$TOP/${4:-x}.out" 2>/dev/null)"; }

ok "1. the needed run files only: green" "$(case_ 1 'one two' 'source "$RL_LOAD"; one_fn; two_fn; lib_fn')" "0 0" 1
grep -qE 'CONTROL one shell with every run file: [1-9]' "$TOP/1.out" && pass "1. the control counts a shell with every run file" || fail "1. control: $(cat "$TOP/1.out")"

ok "2. two left out: red" "$(case_ 2 one 'source "$RL_LOAD"; two_fn')" "1 127" 2
grep -q 'two_fn (in two.func.sh)' "$TOP/2.out" && pass "2. the missing function and its run file are named" || fail "2. named: $(cat "$TOP/2.out")"
ok "2. a refusal that passes because its guard is missing: red" \
  "$(case_ 2b one 'source "$RL_LOAD"; if ! two_fn >/dev/null 2>&1; then echo refused; fi')" "1 0" 2b

ok "3. every run file sourced again: red" \
  "$(case_ 3 one 'for f in "$RL_ROOT"/lib/bash/funcs/*.func.sh "$RL_ROOT"/src/bash/run/*.func.sh; do source "$f"; done; one_fn')" "1 0" 3
grep -qE '[1-9][0-9]* dirname starts from run files off the list' "$TOP/3.out" && pass "3. counted in dirname starts" || fail "3. count: $(cat "$TOP/3.out")"

ok "4. a stem with no file stops the shell and is red" "$(case_ 4 'one nosuch' 'source "$RL_LOAD"; one_fn')" "2 97" 4
grep -q 'nofile nosuch.func.sh' "$TOP/4.out" && pass "4. the stem is named" || fail "4. named: $(cat "$TOP/4.out")"

ok "5. dup_fn from dupa, but dupb's body wins with every file: red" "$(case_ 5 dupa 'source "$RL_LOAD"; dup_fn')" "1 0" 5
grep -q 'another body than with every run file: dup_fn' "$TOP/5.out" && pass "5. the function is named" || fail "5. named: $(cat "$TOP/5.out")"
ok "5. CONTROL both loaded, dupb last as with every file: green" "$(case_ 5b 'dupa dupb' 'source "$RL_LOAD"; dup_fn')" "0 0" 5b

ok "6. a stub of a run file left out, defined before the load: red" \
  "$(case_ 6 one 'zed_fn() { echo stub; }; source "$RL_LOAD"; zed_fn')" "1 0" 6
grep -q 'zed_fn (zed.func.sh)' "$TOP/6.out" && pass "6. the stub and its run file are named" || fail "6. named: $(cat "$TOP/6.out")"

ok "7. a test with its own PATH that sources every file: still counted, red" \
  "$(case_ 7 one 'PATH=/usr/bin:/bin; source "$RL_LOAD"; for f in "$RL_ROOT"/src/bash/run/*.func.sh; do source "$f"; done; one_fn')" "1 0" 7
ok "7. a side-by-side test's missing log is its own" "$(case_ 7b 'one two' 'source "$RL_LOAD"; one_fn')" "0 0" 7b

out=$(case_ 8 probe 'source "$RL_LOAD"; probe_fn')
[[ "$out" == "0 0" && "$(cat "$TOP/8.run")" == zed ]] && pass "8. a listed file probes zed_fn (declare -F): its run file is loaded too, as with every file" || fail "8. probe ($out): $(cat "$TOP/8.run" "$TOP/8.out")"
out=$(case_ 8b probe 'source "$RL_LOAD"; for f in "$RL_ROOT"/src/bash/run/*.func.sh; do source "$f"; done')
[[ "$out" == "1 0" ]] && pass "8. CONTROL the probed file loaded, the rest again: still red" || fail "8. control: $out"

[[ $fails -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
