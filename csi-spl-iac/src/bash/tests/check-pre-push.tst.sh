#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_check_pre_push selects the right suites for what a push carries.
#          The heavy suites are never run here -- PRE_PUSH_PLAN=1 prints the
#          selection and exits, so this test proves the CHANGED-INPUTS routing
#          that FAST mode does and the FULL-mode / unknown-base behaviour.
#   The gated suites are hygiene + api + iac + orc + wui (cnf replaces iac only
#   on a cnf-only push, so FULL does not list it).
#   1. FULL mode -> every gated part (hygiene api iac orc wui)
#   2. FAST, only csi-spl-wui touched -> hygiene + wui, NOT api/iac
#   3. FAST, only csi-spl-api touched -> hygiene + api
#   4. FAST, csi-spl-cnf touched -> iac (cnf feeds the iac gates), NOT api/wui
#   5. FAST, a .github/workflows file touched -> iac (workflow parity tests)
#   6. FAST, only a doc touched -> hygiene alone (it always runs)
#   7. FAST with an UNKNOWN base ref -> widens to FULL, never skips silently
#   8. an untracked new file under csi-spl-api still selects api
#   8c. (r5-07) an orc-only change selects the orc part (no iac, no api)
#   11. (r5-07) the real orc part on a temp repo: green on trunk, REFUSES a
#       lane break a test names, and never runs a test naming no touched file
#   11b. (SPL-7959) the fast tier runs only the tests of the changed function
#       of a shared lib, not a test that sources the lib for another function
#   12. (SPL-5607) a `full` orc plan (a touched orc file no test names): the
#       fast tier still runs the always-run list and says so, a planted red in
#       an always-run test fails the part, an empty list runs nothing
#   13. (SPL-10394) a plan the part's time cannot hold: the estimate against
#       the budget (under, just under, just over, far over, no weights); the
#       578-file stub runs only the always-run list and the touched orc test
#   8d. (SPL-6198, rc01) a step-030 terraform change selects the orc part
#       too (part), the iac part still runs; CONTROL: an orc-only change
#       selects orc (ctrl); a terraform step no orc test reads does not
#   do_log and do_check_dist_hygiene are stubbed; PLAN mode returns before
#   either would run, so the routing is all that is under test.
#------------------------------------------------------------------------------
set -uo pipefail
unset PRE_PUSH_NO_CACHE PRE_PUSH_MODE PRE_PUSH_SKIP_PASSED PRE_PUSH_ONLY PRE_PUSH_LINT PRE_PUSH_LINT_ONLY PRE_PUSH_CROSS PRE_PUSH_E2E PRE_PUSH_FEATURES 2>/dev/null || true  # SPL-5063: the caller's gate switches must not change these verdicts; a case sets its own
# Defensive git-env scrub: this test creates commits in throwaway repos; a leaked
# GIT_DIR/GIT_INDEX_FILE (e.g. when run through the pre-push hook) would override
# "git -C" and land commits on the real pushing branch. The hook scrubs them; do
# it here too so the test is safe however it is invoked.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
unset PRE_PUSH_REF PRE_PUSH_REVIEW_PARTS 2>/dev/null || true  # SPL-8097: a review run (PRE_PUSH_REF=review) must not cut the parts these cases plan
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC="$PROJ_ROOT/src/bash/run/check-pre-push.func.sh"

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }

# A throwaway git repo with a base commit on a 'base' ref and HEAD one ahead.
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git -C "$T" init -q
mkdir -p "$T/csi-spl-api" "$T/csi-spl-iac" "$T/csi-spl-orc" "$T/csi-spl-cnf" "$T/csi-spl-wui" "$T/doc" "$T/.github/workflows"
echo x >"$T/doc/seed.md"; git -C "$T" add -A; git -C "$T" commit -qm seed
git -C "$T" branch base
git -C "$T" commit -q --allow-empty -m head

# Source the action and stub the run.sh callables it uses.
do_log() { :; }
do_check_dist_hygiene() { return 0; }
# shellcheck disable=SC2034  # read by the sourced do_check_pre_push
APP_PATH="$T"
# shellcheck source=../run/check-pre-push.func.sh
. "$FUNC"

# Run PLAN mode and echo just the parts= field.
plan() {  # extra changed files staged relative to base, via env before call
  PRE_PUSH_PLAN=1 PRE_PUSH_TREE="$T" PRE_PUSH_BASE="${PP_BASE:-base}" PRE_PUSH_MODE="${PP_MODE:-fast}" \
    do_check_pre_push 2>/dev/null | sed -n 's/^PRE_PUSH_PLAN mode=[a-z]* tier=[a-z]* parts=//p'
}
has()   { case " $1 " in *" $2 "*) return 0 ;; *) return 1 ;; esac; }
# plan with the working tree committed (only the commits select, SPL-8313); the
# files stay in the working tree after, as before
cplan() { git -C "$T" add -A; git -C "$T" commit -qm wt; plan; git -C "$T" reset -q --soft HEAD~1; git -C "$T" reset -q; }
reset_tree() { git -C "$T" checkout -q -- . 2>/dev/null; git -C "$T" clean -fdq >/dev/null 2>&1; }

# 1. FULL -> every gated part
p="$(PP_MODE=full plan)"
{ has "$p" hygiene && has "$p" api && has "$p" iac && has "$p" orc && has "$p" wui && has "$p" wui-vendor && ! has "$p" cnf; } \
  && pass "1. FULL selects hygiene api iac orc wui wui-vendor" || fail "1. FULL selects hygiene api iac orc wui wui-vendor" "$p"

# 2. only WUI -> the WUI parts INCLUDING the payment-vendor gate (which reads WUI)
echo a >"$T/csi-spl-wui/a.ts"; git -C "$T" add -A; git -C "$T" commit -qm wui
p="$(plan)"
{ has "$p" hygiene && has "$p" wui && has "$p" wui-vendor && ! has "$p" api && ! has "$p" iac; } \
  && pass "2. FAST wui-only -> hygiene+wui+wui-vendor" || fail "2. FAST wui-only -> hygiene+wui+wui-vendor" "$p"
git -C "$T" reset -q --hard base; git -C "$T" commit -q --allow-empty -m head

# 3. only API
echo a >"$T/csi-spl-api/a.go"; git -C "$T" add -A; git -C "$T" commit -qm api
p="$(plan)"
{ has "$p" api && ! has "$p" wui && ! has "$p" iac; } \
  && pass "3. FAST api-only -> hygiene+api" || fail "3. FAST api-only -> hygiene+api" "$p"
git -C "$T" reset -q --hard base; git -C "$T" commit -q --allow-empty -m head

# 4. CNF -> iac (cnf feeds the iac gates), not api/wui
echo a >"$T/csi-spl-cnf/a.yaml"; git -C "$T" add -A; git -C "$T" commit -qm cnf
p="$(plan)"
{ has "$p" iac && ! has "$p" api && ! has "$p" wui; } \
  && pass "4. FAST cnf -> iac" || fail "4. FAST cnf -> iac" "$p"
git -C "$T" reset -q --hard base; git -C "$T" commit -q --allow-empty -m head

# 5. a workflow file -> iac
echo a >"$T/.github/workflows/99.yml"; git -C "$T" add -A; git -C "$T" commit -qm wf
p="$(plan)"
{ has "$p" iac && ! has "$p" api; } \
  && pass "5. FAST workflow -> iac" || fail "5. FAST workflow -> iac" "$p"
git -C "$T" reset -q --hard base; git -C "$T" commit -q --allow-empty -m head

# 6. only a doc -> hygiene alone
echo a >"$T/doc/b.md"; git -C "$T" add -A; git -C "$T" commit -qm doc
p="$(plan)"
{ has "$p" hygiene && ! has "$p" api && ! has "$p" iac && ! has "$p" orc && ! has "$p" cnf && ! has "$p" wui; } \
  && pass "6. FAST doc-only -> hygiene alone" || fail "6. FAST doc-only -> hygiene alone" "$p"
git -C "$T" reset -q --hard base; git -C "$T" commit -q --allow-empty -m head

# 7. unknown base -> widen to FULL
p="$(PP_BASE=origin/does-not-exist plan)"
{ has "$p" api && has "$p" wui && has "$p" iac; } \
  && pass "7. FAST unknown-base widens to FULL" || fail "7. FAST unknown-base widens to FULL" "$p"

# 8. only the commits select (SPL-8313, owner HUM-10 2026-12-17: "commits -
#    meaning the commits which are targeted to mergge into the master"): an
#    UNTRACKED new file selects nothing; committed, it selects its tree
mkdir -p "$T/csi-spl-api"; echo a >"$T/csi-spl-api/new.go"
p="$(plan)"
! has "$p" api && pass "8. an untracked api file selects no api" || fail "8. an untracked api file selects no api" "$p"
p="$(cplan)"
has "$p" api && pass "8. ... committed, it selects api" || fail "8. committed api file selects api" "$p"
rm -f "$T/csi-spl-api/new.go"

# 8b. spec 111 T004: a blog post (or the check itself) selects the blog part;
#     a doc outside csi-spl-doc/blog does not, and FULL carries it
mkdir -p "$T/csi-spl-doc/blog/posts/en"; echo a >"$T/csi-spl-doc/blog/posts/en/2026-10-09-x.md"
p="$(cplan)"
{ has "$p" blog && ! has "$p" iac && ! has "$p" api; } \
  && pass "8b. a post under csi-spl-doc/blog selects the blog part" || fail "8b. a post selects blog" "$p"
rm -rf "$T/csi-spl-doc"
mkdir -p "$T/csi-spl-orc/src/bash/run"; echo a >"$T/csi-spl-orc/src/bash/run/spl-blog-check.func.sh"
p="$(cplan)"
has "$p" blog && pass "8b. a change to spl-blog-check.func.sh selects the blog part" || fail "8b. the check selects blog" "$p"
rm -f "$T/csi-spl-orc/src/bash/run/spl-blog-check.func.sh"
p="$(cplan)"
! has "$p" blog && pass "8b. no blog path: no blog part" || fail "8b. no blog path" "$p"
p="$(PP_MODE=full plan)"
has "$p" blog && pass "8b. FULL carries the blog part" || fail "8b. FULL carries blog" "$p"

# 8c. r5-07: an orc-only change selects the orc part, and only it
mkdir -p "$T/csi-spl-orc/src/bash/run"; echo a >"$T/csi-spl-orc/src/bash/run/x.func.sh"
p="$(cplan)"
{ has "$p" orc && ! has "$p" iac && ! has "$p" api && ! has "$p" wui; } \
  && pass "8c. FAST orc-only -> hygiene+orc" || fail "8c. FAST orc-only -> hygiene+orc" "$p"
rm -f "$T/csi-spl-orc/src/bash/run/x.func.sh"

# 8d. SPL-6198 (rc01 part/ctrl): the orc part is selected by the outside
#     paths of the orc map (changed-tests.sh --ext-paths) of the pushed tree.
#     Red before: a push changing only 030-cloud-run-hub/03-runtime-sa.tf
#     (ad950c0e8) selected iac alone, and wf 10 went red on the orc test.
mkdir -p "$T/csi-spl-orc/src/bash/tests"
cp "$PROJ_ROOT/../csi-spl-orc/src/bash/tests/changed-tests.sh" "$T/csi-spl-orc/src/bash/tests/"
git -C "$T" add -A; git -C "$T" commit -qm orc-map; git -C "$T" branch -f base
git -C "$T" commit -q --allow-empty -m head
mkdir -p "$T/csi-spl-iac/src/terraform/030-cloud-run-hub" "$T/csi-spl-iac/src/terraform/099-other"
echo a >"$T/csi-spl-iac/src/terraform/030-cloud-run-hub/03-runtime-sa.tf"
p="$(cplan)"
{ has "$p" orc && has "$p" iac && ! has "$p" api && ! has "$p" wui && ! has "$p" orc-features; } \
  && pass "8d. part: a step-030 tf change -> orc + iac" || fail "8d. part: a step-030 tf change -> orc + iac" "$p"
rm -rf "$T/csi-spl-iac/src/terraform/030-cloud-run-hub"
echo a >"$T/csi-spl-iac/src/terraform/099-other/main.tf"
p="$(cplan)"
{ has "$p" iac && ! has "$p" orc; } \
  && pass "8d. CONTROL: a tf step no orc test reads -> iac, not orc" || fail "8d. a tf step no orc test reads -> iac, not orc" "$p"
rm -rf "$T/csi-spl-iac/src/terraform"
mkdir -p "$T/csi-spl-orc/src/bash/scripts"; echo a >"$T/csi-spl-orc/src/bash/scripts/tf-030-import-existing-cloud-run.sh"
p="$(cplan)"
{ has "$p" orc && ! has "$p" iac; } \
  && pass "8d. ctrl: an orc-only change -> orc" || fail "8d. ctrl: an orc-only change -> orc" "$p"
rm -rf "$T/csi-spl-orc/src/bash/scripts"

# 9. functional control: the payment-vendor gate (run on a WUI change) REFUSES a
#    planted vendor word in a WUI file -- the "stripe" that FAST used to miss.
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
VT="$APP_ROOT/csi-spl-api/src/bash/tests/no-payment-vendor-wui.tst.sh"
if [ -r "$VT" ]; then
  T2=$(mktemp -d)
  mkdir -p "$T2/csi-spl-api/src/bash/tests" "$T2/csi-spl-wui/src/utils" "$T2/csi-spl-wui/tests/unit" "$T2/csi-spl-wui/components"
  cp "$VT" "$T2/csi-spl-api/src/bash/tests/no-payment-vendor-wui.tst.sh"
  : >"$T2/csi-spl-wui/src/utils/card-element.mjs"
  : >"$T2/csi-spl-wui/tests/unit/card-element.test.mjs"
  echo "<!-- card ui -->" >"$T2/csi-spl-wui/components/Ok.vue"
  _pp_part_wui_vendor "$T2" >/dev/null 2>&1 && pass "9. vendor gate passes a clean WUI" || fail "9. vendor gate passes a clean WUI"
  printf '<!-- stripe payment -->\n' >"$T2/csi-spl-wui/components/Bad.vue"
  _pp_part_wui_vendor "$T2" >/dev/null 2>&1 && fail "9. vendor gate REFUSES a planted vendor word in WUI" || pass "9. vendor gate refuses a planted 'stripe' in a WUI file"
  rm -rf "$T2"
else
  fail "9. cannot find the real no-payment-vendor-wui.tst.sh at $VT"
fi

# 10. the WUI part owns its install: a node_modules SYMLINK into another
#     checkout is replaced by a real install (the link's target untouched), an
#     install matching pnpm-lock.yaml is re-used, a changed lockfile re-installs.
#     pnpm is a stub that logs its verb and lays down node_modules.
W="$(mktemp -d)"; mkdir -p "$W/csi-spl-wui" "$W/bin" "$W/shared/node_modules"
echo keep >"$W/shared/node_modules/marker"
echo "lock: 1" >"$W/csi-spl-wui/pnpm-lock.yaml"
cat >"$W/bin/pnpm" <<'STUB'
#!/usr/bin/env bash
echo "$1" >>"$PNPM_LOG"
if [ "$1" = install ]; then mkdir -p node_modules/.pnpm && cp pnpm-lock.yaml node_modules/.pnpm/lock.yaml; fi
exit 0
STUB
chmod +x "$W/bin/pnpm"
ln -s "$W/shared/node_modules" "$W/csi-spl-wui/node_modules"
installs() { grep -cx install "$W/pnpm.log" 2>/dev/null || true; }
PATH="$W/bin:$PATH" PNPM_LOG="$W/pnpm.log" _pp_part_wui "$W" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 0 ] && pass "10. symlinked node_modules -> the part passes" || fail "10. symlinked node_modules -> the part passes" "rc=$rc"
[ ! -L "$W/csi-spl-wui/node_modules" ] && [ -d "$W/csi-spl-wui/node_modules" ] \
  && pass "10. ... the link is replaced by a real install" || fail "10. ... the link is replaced by a real install"
[ -f "$W/shared/node_modules/marker" ] && pass "10. ... the link's target is untouched" || fail "10. ... the link's target is untouched"
[ "$(installs)" = 1 ] && pass "10. ... installed once" || fail "10. ... installed once" "$(installs)"
PATH="$W/bin:$PATH" PNPM_LOG="$W/pnpm.log" _pp_part_wui "$W" >/dev/null 2>&1
[ "$(installs)" = 1 ] && pass "10. an install matching the lockfile is re-used" || fail "10. an install matching the lockfile is re-used" "$(installs)"
echo "lock: 2" >"$W/csi-spl-wui/pnpm-lock.yaml"
PATH="$W/bin:$PATH" PNPM_LOG="$W/pnpm.log" _pp_part_wui "$W" >/dev/null 2>&1
[ "$(installs)" = 2 ] && pass "10. a changed lockfile re-installs" || fail "10. a changed lockfile re-installs" "$(installs)"
rm -rf "$W"

# 11. r5-07 functional control: the real orc part, on a temp repo laid out like
#     the real one (the real run-all-tests.sh + changed-tests.sh, a stub
#     bash-cleancode): foo.tst.sh names do_foo_x; unrelated.tst.sh always fails
#     and names nothing, so it must never run.
O="$(mktemp -d)"; OR="$O/r"; OD="$OR/csi-spl-orc/src/bash/tests"
mkdir -p "$OD" "$OR/csi-spl-orc/lib/bash/funcs" "$OR/csi-spl-iac/src/bash/tests"
cp "$APP_ROOT/csi-spl-orc/src/bash/tests/run-all-tests.sh" "$APP_ROOT/csi-spl-orc/src/bash/tests/changed-tests.sh" "$OD/"
echo 'echo "PASS: cleancode stub"' >"$OR/csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh"
echo 'do_foo_x() { echo good; }' >"$OR/csi-spl-orc/lib/bash/funcs/foo.func.sh"
printf '%s\n' '# tests do_foo_x' '. "$(dirname "$0")/../../../lib/bash/funcs/foo.func.sh"' '[ "$(do_foo_x)" = good ]' >"$OD/foo.tst.sh"
echo 'echo ran-unrelated; exit 1' >"$OD/unrelated.tst.sh"
git -C "$OR" init -q; git -C "$OR" add -A; git -C "$OR" commit -qm seed; git -C "$OR" branch trunk
orc() { ( base=trunk _PP_TOP="$OR" _pp_part_orc "$OR" ) >"$O/out" 2>&1; }
echo 'do_foo_x() { echo good; } # comment' >"$OR/csi-spl-orc/lib/bash/funcs/foo.func.sh"
orc && pass "11. orc part passes a harmless orc change" || fail "11. orc part passes a harmless orc change" "$(cat "$O/out")"
grep -q 'changed-only: run foo.tst.sh' "$O/out" && pass "11. ... it ran the test naming the touched file" || fail "11. ... ran foo.tst.sh" "$(cat "$O/out")"
grep -q ran-unrelated "$O/out" && fail "11. CONTROL: a test naming no touched file must not run" "$(cat "$O/out")" \
  || pass "11. CONTROL: a test naming no touched file did not run"
echo 'do_foo_x() { echo BROKEN; }' >"$OR/csi-spl-orc/lib/bash/funcs/foo.func.sh"
orc && fail "11. orc part REFUSES a lane break foo.tst.sh catches" "$(cat "$O/out")" || pass "11. orc part refuses a lane break foo.tst.sh catches"
# 11b. SPL-7959: the fast tier scopes a shared lib to the changed function.
#      bar.tst.sh sources foo.func.sh and calls only do_foo_y; a change in
#      do_foo_x must not run it (red before: it named the lib's basename).
git -C "$OR" checkout -q -- .
printf '%s\n' 'do_foo_x() {' '  echo good' '}' 'do_foo_y() {' '  echo why' '}' >"$OR/csi-spl-orc/lib/bash/funcs/foo.func.sh"
printf '%s\n' '# sources foo.func.sh, calls do_foo_y only' 'echo ran-bar-y' >"$OD/bar.tst.sh"
git -C "$OR" add -A; git -C "$OR" commit -qm two-fns; git -C "$OR" branch -f trunk
sed -i 's/echo good/echo good # touched/' "$OR/csi-spl-orc/lib/bash/funcs/foo.func.sh"
orc && grep -q 'changed-only: run foo.tst.sh (calls do_foo_x, changed in' "$O/out" \
  && pass "11b. fast tier: a changed lib function runs the test that calls it" || fail "11b. scoped run foo.tst.sh" "$(cat "$O/out")"
grep -q ran-bar-y "$O/out" && fail "11b. a test of another function of the lib must not run" "$(cat "$O/out")" \
  || pass "11b. a test of another function of the same lib did not run"

# 12. SPL-5607 (SPL-5587 T2): a touched orc file that no test names makes the
#     map answer `full`. Before, the fast tier then ran NO orc test, so a
#     whole-tree guard (run-eager-files.tst.sh) never ran before a push.
#     eager.tst.sh stands in for it: it names no file and fails when a run/
#     file carries the word EAGER.
git -C "$OR" checkout -q -- .
mkdir -p "$OR/csi-spl-orc/src/bash/run"
printf '%s\n' 'd="$(dirname "$0")/../run"' '! grep -rqw EAGER "$d" 2>/dev/null' >"$OD/eager.tst.sh"
git -C "$OR" add -A; git -C "$OR" commit -qm eager; git -C "$OR" branch -f trunk
echo 'zzz_new_fn() { :; }' >"$OR/csi-spl-orc/src/bash/run/zzz-new.func.sh"
git -C "$OR" add -A; git -C "$OR" commit -qm zzz  # only commits select (SPL-8313)
ORC_TEST_ALWAYS=eager.tst.sh orc && pass "12. full plan: the always-run list passes" || fail "12. full plan: the always-run list passes" "$(cat "$O/out")"
grep -q 'falls back to every file' "$O/out" && pass "12. ... the map answered full" || fail "12. ... the map answered full" "$(cat "$O/out")"
grep -q 'still runs the always-run list: eager.tst.sh' "$O/out" && pass "12. ... it says it runs the always-run list" || fail "12. ... says always-run" "$(cat "$O/out")"
grep -q 'changed-only: run eager.tst.sh' "$O/out" && pass "12. ... it ran eager.tst.sh" || fail "12. ... ran eager.tst.sh" "$(cat "$O/out")"
grep -qE 'ran-unrelated|=== foo.tst.sh' "$O/out" && fail "12. CONTROL: only the always-run list runs" "$(cat "$O/out")" \
  || pass "12. CONTROL: only the always-run list ran"
echo 'zzz_new_fn() { :; } # EAGER' >"$OR/csi-spl-orc/src/bash/run/zzz-new.func.sh"
git -C "$OR" commit -qam zzz-eager
ORC_TEST_ALWAYS=eager.tst.sh orc && fail "12. full plan: a planted eager red FAILS the part" "$(cat "$O/out")" || pass "12. full plan: a planted eager red fails the part"
ORC_TEST_ALWAYS='' orc && pass "12. full plan, empty always-run list: passes" || fail "12. full plan, empty always-run list: passes" "$(cat "$O/out")"
grep -q 'always-run list (ORC_TEST_ALWAYS) is empty' "$O/out" && ! grep -q '^=== ' "$O/out" \
  && pass "12. ... it says so and runs no orc test" || fail "12. ... empty list says so, runs none" "$(cat "$O/out")"
# 13. SPL-10394: a plan that cannot end in the part's time. Unit: 4 files of
#     100 s, 4 jobs, factor 3 -> estimate 300 s against the part's budget.
printf '* 10\na.tst.sh 100\nb.tst.sh 100\nc.tst.sh 100\nd.tst.sh 100\n' >"$OD/orc-shard-weights.txt"
P13=$'run\ta.tst.sh\tx\nrun\tb.tst.sh\tx\nrun\tc.tst.sh\tx\nrun\td.tst.sh\tx'
# shellcheck disable=SC2034  # envv is read by the sourced _pp_orc_over
over() { ( envv=(env ORC_TEST_JOBS=4); _pp_orc_over "$OR" "$OD" "${1:-$P13}" ) >"$O/out" 2>&1; }
for c in "1000 under far" "300 under just" "299 over just" "10 over far"; do
  read -r b want what <<<"$c"
  PRE_PUSH_PART_TIMEOUT=$b over; r=$?
  { [[ "$want" == over ]] && (( r == 0 )); } || { [[ "$want" == under ]] && (( r == 1 )); } \
    && pass "13. budget ${b}s, estimate 300s: $what $want" || fail "13. budget ${b}s: $what $want" "rc=$r $(cat "$O/out")"
done
PRE_PUSH_PART_TIMEOUT=299 over; grep -q 'cannot end in the .* 4 files, estimate 300s (weights x 3 / 4 jobs), budget 299s' "$O/out" \
  && pass "13. ... over says files, estimate and budget in one line" || fail "13. ... the over line" "$(cat "$O/out")"
PRE_PUSH_PART_TIMEOUT=9999 _PP_RUN_LEFT=200 over && pass "13. the run budget's seconds left count" || fail "13. run budget left" "$(cat "$O/out")"
PRE_PUSH_PART_TIMEOUT=299 PRE_PUSH_ORC_BOX_FACTOR=1 over && fail "13. factor 1: 100 s fits 299 s" "$(cat "$O/out")" || pass "13. factor 1: 100 s fits 299 s"
PRE_PUSH_PART_TIMEOUT=1 over $'run\ta.tst.sh\tx\nrun\tb.tst.sh\tx\nrun\tn1.tst.sh\tx\nrun\tn2.tst.sh\tx' \
  && fail "13. half the plan without a row: no estimate" "$(cat "$O/out")" || pass "13. half the plan without a row: no estimate"
rm "$OD/orc-shard-weights.txt"
PRE_PUSH_PART_TIMEOUT=1 over && fail "13. no weights file: no estimate" "$(cat "$O/out")" || pass "13. no weights file: no estimate"
# 13b. The stub of the measured fault: 578 files that name an outside file,
#      12,000 s of weights, plus foo.tst.sh naming a touched orc file. Before
#      the part started all of them; now the always-run list and foo.tst.sh only.
git -C "$OR" checkout -q -- .
mkdir -p "$OR/csi-spl-iac/src/bash/tests"; echo 'x=1' >"$OR/csi-spl-iac/src/bash/tests/shared-stub.inc.sh"
for i in $(seq -w 1 578); do printf '%s\n' '# reads shared-stub.inc.sh' "echo ran-s$i" >"$OD/s$i.tst.sh"; done
{ echo '* 10'; for i in $(seq -w 1 578); do echo "s$i.tst.sh $(( 10#$i <= 440 ? 21 : 20 ))"; done; } >"$OD/orc-shard-weights.txt"
echo 'zzz_new_fn() { :; }' >"$OR/csi-spl-orc/src/bash/run/zzz-new.func.sh"
git -C "$OR" add -A; git -C "$OR" commit -qm stub578; git -C "$OR" branch -f trunk
echo 'x=2' >"$OR/csi-spl-iac/src/bash/tests/shared-stub.inc.sh"
echo 'do_foo_x() { echo good; } # touched' >"$OR/csi-spl-orc/lib/bash/funcs/foo.func.sh"
git -C "$OR" commit -qam touch
ORC_TEST_JOBS=4 PRE_PUSH_PART_TIMEOUT=5400 PRE_PUSH_REF=review _PP_REF=review ORC_TEST_ALWAYS=eager.tst.sh orc \
  && pass "13b. 578 stub files over 5400 s: the part passes on the short list" || fail "13b. short list passes" "$(cat "$O/out")"
grep -q 'cannot end in the part.s time: 58[0-9] files, estimate 90[0-9][0-9]s' "$O/out" && pass "13b. ... one line says it is over" || fail "13b. ... over line" "$(cat "$O/out")"
grep -q 'left to CI workflow 10: 578 files: s001.tst.sh' "$O/out" && pass "13b. ... it names what is left to CI" || fail "13b. ... left to CI" "$(cat "$O/out")"
grep -q 'changed-only: run foo.tst.sh' "$O/out" && grep -q 'changed-only: run eager.tst.sh' "$O/out" \
  && pass "13b. ... the always-run list and the touched orc file's test ran" || fail "13b. ... short list ran" "$(cat "$O/out")"
grep -q 'ran-s' "$O/out" && fail "13b. CONTROL: none of the 578 files started" "$(grep -c ran-s "$O/out") started" || pass "13b. CONTROL: none of the 578 files started"
grep -q 'WARN a cut plan lands only with a green CI' "$O/out" && pass "13b. ... a review push is told the land needs green CI" || fail "13b. ... review WARN" "$(cat "$O/out")"
_ppd_ci() { echo "no CI run on this change"; return 1; }
ORC_TEST_JOBS=4 PRE_PUSH_PART_TIMEOUT=5400 _PP_REF=master ORC_TEST_ALWAYS=eager.tst.sh orc \
  && fail "13b. a land of a cut plan without green CI FAILS" "$(cat "$O/out")" || pass "13b. a land of a cut plan without green CI fails"
_ppd_ci() { echo "CI run 1 is green on abc"; }
ORC_TEST_JOBS=4 PRE_PUSH_PART_TIMEOUT=5400 _PP_REF=master ORC_TEST_ALWAYS=eager.tst.sh orc \
  && pass "13b. a land of a cut plan with green CI passes" || fail "13b. land with green CI" "$(cat "$O/out")"
rm -rf "$O"

echo "-- check-pre-push.tst.sh: $fails failed"
[[ "$fails" -eq 0 ]]
