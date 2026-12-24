#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9261 (spec 208 section 1.3) - the golden-path templates of a
#          ./run action and its test (csi-spl-doc/doc/templates/run-action.*)
#          pass our own gates, so a template cannot go stale.
#   1. the fill-in commands of the template's own header, run in a temp copy of
#      the repo's shell files, make both files, no placeholder left
#   2. the filled-in test passes on the filled-in action
#   3. bash-cleancode, action-header-tags and param-required, the real files,
#      run on that tree and name the filled-in action in no FAIL line
#   4. RED CONTROL: in the same runs each gate FAILS a second action beside
#      it with that gate's defect planted: a function over the line cap, no
#      @description, a "- required:" @param
#   5. RED CONTROL: the filled-in test fails on an action that ignores DRY_RUN
# The web UI pair: csi-spl-wui/tests/unit/golden-templates.test.mjs.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
tmp_dir
R="$T/repo" TPL=csi-spl-doc/doc/templates GATES=csi-spl-iac/src/bash/tests
RUN=csi-spl-orc/src/bash/run TST=csi-spl-orc/src/bash/tests

# the tree the gates walk: every shell file outside the feature dirs, the
# gates' baselines and the templates
mkdir -p "$R"
(cd "$APP_ROOT" && { find csi-spl-{iac,orc,utl,cnf}/{src,lib} csi-spl-api/src csi-spl-wui/src \
    \( -name node_modules -o -name features \) -prune -o -type f -name '*.sh' -print 2>/dev/null
  printf '%s\n' "$GATES"/{action-header-tags,param-required}-baseline.txt "$TPL"/run-action.{func,tst}.sh.tmpl
} | tar -cf - -T -) | tar -xf - -C "$R"

# --- 1. fill in, by the header's own commands ----------------------------------
sed -n 's/^# TEMPLATE:   //p' "$R/$TPL/run-action.func.sh.tmpl" >"$T/fill.sh"
F="$(sed -nE 's/.* F=([a-z-]+)$/\1/p' "$T/fill.sh")"
(cd "$R" && bash -eu "$T/fill.sh") >"$T/o" 2>&1; rc=$?
if (( rc == 0 )) && [[ -n "$F" && -s "$R/$RUN/$F.func.sh" && -s "$R/$TST/$F.tst.sh" ]]; then
  pass "1. the header's commands make $F.func.sh and $F.tst.sh"
else fail "1. the header's commands (rc $rc): $(cat "$T/o")"; exit 1; fi
left="$(grep -nE 'TEMPLATE|__[a-z]+__' "$R/$RUN/$F.func.sh" "$R/$TST/$F.tst.sh")"
if [[ -z "$left" ]]; then pass "1. no placeholder is left"; else fail "1. a placeholder is left: $left"; fi

# --- 2. the filled-in test -------------------------------------------------------
if out="$(bash "$R/$TST/$F.tst.sh" 2>&1)"; then pass "2. the filled-in test passes: $(tail -1 <<<"$out")"
else fail "2. the filled-in test: $out"; fi

# --- 3 + 4. the gates, on the good action and a planted one per gate ---------------
good="$R/$RUN/$F.func.sh"
{ cat "$good"; echo 'planted_long() {'; for ((i = 0; i < 90; i++)); do echo '  :'; done; echo '}'; } >"$R/$RUN/planted-long.func.sh"
sed '/@description/d' "$good" >"$R/$RUN/planted-nodesc.func.sh"
sed 's/^# @param TARGET_FILE (required) - /# @param TARGET_FILE - required: /' "$good" >"$R/$RUN/planted-param.func.sh"
gate() { # <gate> <planted file> [VAR=value]...
  local g="$1" bad="$2" out rc; shift 2
  out="$(env "$@" bash "$R/$GATES/$g.tst.sh" 2>&1)"; rc=$?
  if grep '^FAIL' <<<"$out" | grep -F "$RUN/$F.func.sh"; then fail "3. $g refuses the template"
  else pass "3. $g names the template in no FAIL line"; fi
  if (( rc != 0 )) && grep '^FAIL' <<<"$out" | grep -F "$RUN/$bad.func.sh" >/dev/null; then pass "4. RED CONTROL: $g FAILS $bad"
  else fail "4. RED CONTROL: $g did not fail $bad (rc $rc): $(tail -5 <<<"$out")"; fi
}
gate bash-cleancode planted-long
gate action-header-tags planted-nodesc
gate param-required planted-param PARAM_REQUIRED_MODULES=orc

# --- 5. the filled-in test sees a broken action --------------------------------------
sed -i 's/dry="${DRY_RUN:-1}"/dry=0/' "$good"
if out="$(bash "$R/$TST/$F.tst.sh" 2>&1)"; then fail "5. RED CONTROL: the filled-in test passes an action that ignores DRY_RUN"
else pass "5. RED CONTROL: the filled-in test fails an action that ignores DRY_RUN: $(grep -m1 '^FAIL' <<<"$out" | cut -c1-60)"; fi

echo "golden-templates: $fails failure(s)"
((fails == 0))
