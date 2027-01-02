#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: run-all-tests.sh --changed runs only the test files that name a
#          changed file or one of its functions, plus the always-run list
#          (doc fleet-hot-commands-2026-10-07.md 3.9), and --background
#          leaves a result file. In a temp git repo laid out like the real
#          one (csi-spl-orc/src/bash/tests + lib/bash/funcs), base = master:
#   1. a change in foo.func.sh runs foo.tst.sh + the always-run file and
#      NOT bar.tst.sh (CONTROL: bar.tst.sh prints a marker that must be
#      absent, and it is listed as skipped); 2/2
#   2. CONTROL: the default mode on the same tree still runs every file, 4/4
#   3. a renamed function still selects the test of its old name
#   4. an orc file no test names falls back to every file, 4/4
#   5. a doc change runs only the always-run file; a file outside the orc
#      tree no test names is ignored, not a fallback
#   6. a changed test runs itself; a failing selected test fails the run
#   7. no merge-base -> every file; 9. a ./run dispatcher change -> every file
#   8. --background returns at once; the result file appears when done and
#      carries rc + count; the log holds the run
#  10. a function a TEST file defines is a stub: a test outside the orc
#      tree that stubs do_foo selects nothing (it is ignored, not foo.tst.sh);
#      CONTROL: a real source file outside the tree defining do_foo still
#      selects foo.tst.sh
#  11. a function the ./run dispatcher (src/bash/run/run.sh) defines is the
#      dispatcher's: a script that defines its own do_log stand-in does not
#      select every test that names do_log (SPL-5321: 389 orc files for one
#      relay change); CONTROL: a function only the script defines still
#      selects its test
#  12. a feature test file no test names (features/<f>/tests/...) is left
#      to the pre-push part orc-features, not a fallback to every file, and
#      run-eager-files.tst.sh joins the always-run list (SPL-5606, the D7 red
#      of 035dc1501 forced `full`, so no orc test ran before its push);
#      CONTROL: a feature file outside tests/ that no test names still falls
#      back to every file
#  13. a doc name tracked .md files share (spec.md) keys by its path, never
#      its basename: a change to b/spec.md selects neither specfix.tst.sh (it
#      writes a fixture spec.md) nor areader.tst.sh (it reads a/spec.md);
#      CONTROL: a change to a/spec.md selects areader.tst.sh; CONTROL: a
#      change to c/d/spec.md selects dreader.tst.sh, which names only its
#      trailing d/spec.md; CONTROL: a unique doc name (only-one.md) still
#      selects onefix.tst.sh by its name
#  14. (SPL-6198, rc01 test/ctrl) the outside map: a step-030 terraform file
#      selects tf-030-import-existing-cloud-run.tst.sh, which names the step,
#      never the file (red before: ignored, wf 10 red twice); CONTROL: a
#      terraform step no row covers is still ignored; ctrl: the importer
#      script (an orc file) selects the test by its name; --ext-paths lists
#      the 030 step dir (the pre-push gate selects the orc part by it)
#  15. (SPL-7369) a change set holding only a NEW orc src/bash/run/*.func.sh
#      gets, with the default always-run list, a plan that includes the
#      whole-tree guard box-name-from-cnf.tst.sh (it scans every orc shell
#      file and names none); so does the always-only plan the pre-push part
#      asks for on a `full` answer. RED CONTROL: the list before SPL-7369
#      (require-cloud-env + run-eager-files) leaves it out
#  16. (SPL-7959) ORC_TEST_FN_SCOPE=1 (the pre-push fast tier): a change
#      inside one function of a shared lib selects only the tests that name
#      that function or a caller of it in the same file, not every test that
#      sources the lib; CONTROLS: without the switch (CI) every test naming
#      the lib runs; a change outside any function, a comment-only change and
#      a changed function no test names keep the whole lib selection
#  17. (SPL-10288) a source, parity, Cargo, toolchain or .cargo file of a Rust
#      crate, a new or deleted one too, selects the tests that open that
#      crate's files, not `full`; a bash file beside it still selects its own;
#      --ext-paths lists no orc path; CONTROLS: a new crate (also its main.rs,
#      which a test names), a file of a crate no row covers and any other
#      unnamed orc file stay `full`, each with its reason
#  18. (SPL-10398) a run/ or lib/ file that reads a box.env key the base reads
#      nowhere selects spl-box-config-apply.tst.sh, also a new file and a
#      comment (its case 7 counts both); CONTROLS: a known key, a moved or a
#      removed read and a file under scripts/ do not. The pattern comes from the
#      real case 7; `full` when it is not found there
#  19. (SPL-10402) a deleted or renamed test that orc-shard-weights.txt names
#      selects orc-jobs-derivation.tst.sh, which fails on a stale name; so
#      does a rename that also edits the list; CONTROLS: a deleted test the
#      list does not name, and a deleted feature test, select no such check
#------------------------------------------------------------------------------
set -uo pipefail
# the map reads these: a caller's (the pre-push orc part, rc01) must not steer the cases
unset ORC_TEST_FILES ORC_TEST_BASE ORC_TEST_ALWAYS ORC_TEST_JOBS 2>/dev/null || true
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
R="$T/repo"; O="$R/csi-spl-orc"; D="$O/src/bash/tests"
mkdir -p "$D" "$O/lib/bash/funcs" "$R/other"
cp "$PROJ_ROOT/src/bash/tests/run-all-tests.sh" "$PROJ_ROOT/src/bash/tests/changed-tests.sh" "$D/"
printf 'do_foo() { echo foo; }\n' >"$O/lib/bash/funcs/foo.func.sh"
printf 'do_bar() { echo bar; }\n' >"$O/lib/bash/funcs/bar.func.sh"
printf '#!/usr/bin/env bash\n# calls do_foo\necho ran-foo\n' >"$D/foo.tst.sh"
printf '#!/usr/bin/env bash\n# calls do_bar\necho ran-bar\n' >"$D/bar.tst.sh"
printf '#!/usr/bin/env bash\necho ran-always\n' >"$D/require-cloud-env.tst.sh"
printf '#!/usr/bin/env bash\necho ran-other\n' >"$D/other.tst.sh"
printf 'x\n' >"$O/run"; printf 'x\n' >"$O/README.md"; printf 'x\n' >"$R/other/data.txt"
g() { git -C "$R" -c user.name=t -c user.email=t@example.com "$@" >/dev/null 2>&1; }
g init -q -b master; g add -A; g commit -qm base; g checkout -qb lane
run() { (cd "$R" && ORC_TEST_BASE=master ORC_TEST_JOBS=2 bash "$D/run-all-tests.sh" "$@") >"$T/out" 2>&1; echo $?; }
has() { grep -qx -- "$1" "$T/out"; }
count() { grep -oE '[0-9]+/[0-9]+ test files passed' "$T/out"; }
reset_tree() { g checkout -q -- .; g clean -qfd; }

# 1
printf 'do_foo() { echo foo2; }\n' >"$O/lib/bash/funcs/foo.func.sh"
rc=$(run --changed)
[ "$rc" = 0 ] && has ran-foo && has ran-always && pass "1 foo.func.sh change runs foo.tst.sh + always-run" || fail "1 selection" "rc=$rc $(cat "$T/out")"
has ran-bar && fail "1 CONTROL bar.tst.sh must not run" "$(cat "$T/out")" || pass "1 CONTROL bar.tst.sh did not run"
grep -q 'skipped 2 of 4 files.*bar.tst.sh' "$T/out" && pass "1 the skipped files are printed with the reason" || fail "1 skip line" "$(cat "$T/out")"
[ "$(count)" = "2/2 test files passed" ] && pass "1 count 2/2" || fail "1 count" "$(count)"
# 2
rc=$(run)
[ "$rc" = 0 ] && has ran-bar && [ "$(count)" = "4/4 test files passed" ] && ! grep -q changed-only "$T/out" \
  && pass "2 CONTROL default mode runs every file (4/4)" || fail "2 default mode" "$(cat "$T/out")"
reset_tree
# 3
printf 'do_foo_renamed() { echo foo; }\n' >"$O/lib/bash/funcs/foo.func.sh"
rc=$(run --changed)
has ran-foo && ! has ran-bar && pass "3 a renamed function still selects its old test" || fail "3 rename" "$(cat "$T/out")"
reset_tree
# 4
printf 'do_zed() { :; }\n' >"$O/lib/bash/funcs/zed.func.sh"
rc=$(run --changed)
[ "$rc" = 0 ] && has ran-bar && [ "$(count)" = "4/4 test files passed" ] && grep -q 'running every file (no test names csi-spl-orc/lib/bash/funcs/zed.func.sh)' "$T/out" \
  && pass "4 an unmappable orc change falls back to every file" || fail "4 fallback" "$(cat "$T/out")"
reset_tree
# 5
printf 'y\n' >>"$O/README.md"; printf 'y\n' >>"$R/other/data.txt"
rc=$(run --changed)
[ "$rc" = 0 ] && has ran-always && ! has ran-foo && ! has ran-bar && [ "$(count)" = "1/1 test files passed" ] \
  && grep -q 'ignored csi-spl-orc/README.md (doc)' "$T/out" && grep -q 'ignored other/data.txt (outside csi-spl-orc' "$T/out" \
  && pass "5 doc + outside-orc changes run only the always-run file" || fail "5 doc/outside" "$(cat "$T/out")"
reset_tree
# 6
printf '#!/usr/bin/env bash\necho ran-other\nexit 1\n' >"$D/other.tst.sh"
rc=$(run --changed)
[ "$rc" != 0 ] && has ran-other && has 'FAILED: other.tst.sh' && ! has ran-bar \
  && pass "6 a changed test runs itself and its failure fails the run" || fail "6 changed test" "rc=$rc $(cat "$T/out")"
reset_tree
# 7
printf 'do_foo() { echo foo3; }\n' >"$O/lib/bash/funcs/foo.func.sh"
rc=$( (cd "$R" && ORC_TEST_BASE=no-such-ref bash "$D/run-all-tests.sh" --changed) >"$T/out" 2>&1; echo $?)
[ "$rc" = 0 ] && [ "$(count)" = "4/4 test files passed" ] && grep -q 'running every file (no merge-base' "$T/out" \
  && pass "7 no merge-base falls back to every file" || fail "7 no base" "$(cat "$T/out")"
reset_tree
# 9
printf 'y\n' >>"$O/run"
rc=$(run --changed)
[ "$(count)" = "4/4 test files passed" ] && grep -q 'running every file (csi-spl-orc/run is shared by every action)' "$T/out" \
  && pass "9 a ./run dispatcher change runs every file" || fail "9 dispatcher" "$(cat "$T/out")"
reset_tree
# 10
plan() { (cd "$R" && ORC_TEST_BASE=master ORC_TEST_ALWAYS='' bash "$D/changed-tests.sh"); }
printf 'do_foo() { :; }\n' >"$R/other/stub.tst.sh"
[ "$(plan)" = "$(printf 'ignore\tother/stub.tst.sh\toutside csi-spl-orc, no orc test names it')" ] \
  && pass "10 a stub in a test file selects no test" || fail "10 stub" "$(plan)"
rm -f "$R/other/stub.tst.sh"; printf 'do_foo() { :; }\n' >"$R/other/real.func.sh"
[ "$(plan)" = "$(printf 'run\tfoo.tst.sh\tnames other/real.func.sh')" ] \
  && pass "10 CONTROL the same function in a real file selects foo.tst.sh" || fail "10 control" "$(plan)"
reset_tree
# 11
mkdir -p "$O/src/bash/run" "$O/src/bash/scripts"
printf 'do_log() { echo log; }\n' >"$O/src/bash/run/run.sh"
printf '#!/usr/bin/env bash\n# calls do_log\necho ran-log\n' >"$D/log.tst.sh"
printf '#!/usr/bin/env bash\n# calls do_relay_hop\n' >"$D/hop.tst.sh"
g add -A; g commit -qm 'dispatcher, a do_log test, a hop test'
printf 'do_log() { echo relay; }\ndo_relay_hop() { :; }\n' >"$O/src/bash/scripts/relay.sh"
g add -A; g commit -qm 'relay'
plan11=$( (cd "$R" && ORC_TEST_BASE=HEAD~1 ORC_TEST_ALWAYS='' bash "$D/changed-tests.sh") )
grep -q 'log.tst.sh' <<<"$plan11" && fail "11 a do_log stand-in must not select the do_log tests" "$plan11" \
  || pass "11 a stand-in for a dispatcher function selects no test that names it"
[ "$plan11" = "$(printf 'run\thop.tst.sh\tnames csi-spl-orc/src/bash/scripts/relay.sh')" ] \
  && pass "11 CONTROL a function only the script defines selects its test" || fail "11 control" "$plan11"
g reset -q --hard master; g clean -qfd
# 12
F="$O/src/bash/features/demo"; mkdir -p "$F/tests" "$F/lib"
printf '#!/usr/bin/env bash\necho eager\n' >"$D/run-eager-files.tst.sh"
printf '#!/usr/bin/env bash\necho t\n' >"$F/tests/test-demo-thing.sh"
printf 'demo_thing_fn() { :; }\n' >"$F/lib/demo-thing.inc.sh"
g add -A; g commit -qm 'a feature with a test, the eager test'
printf 'echo t2\n' >>"$F/tests/test-demo-thing.sh"; g add -A; g commit -qm 'feature test'
plan12=$( (cd "$R" && ORC_TEST_BASE=HEAD~1 bash "$D/changed-tests.sh") )
[ "$plan12" = "$(printf 'ignore\tcsi-spl-orc/src/bash/features/demo/tests/test-demo-thing.sh\tfeature test, run by the pre-push part orc-features\nrun\trequire-cloud-env.tst.sh\talways-run\nrun\trun-eager-files.tst.sh\talways-run')" ] \
  && pass "12 a feature test file is left to orc-features; run-eager-files.tst.sh is always-run" || fail "12 feature test" "$plan12"
printf 'demo_thing_fn2() { :; }\n' >>"$F/lib/demo-thing.inc.sh"; g add -A; g commit -qm 'feature lib'
plan12c=$( (cd "$R" && ORC_TEST_BASE=HEAD~1 bash "$D/changed-tests.sh") )
[ "$plan12c" = "$(printf 'full\tno test names csi-spl-orc/src/bash/features/demo/lib/demo-thing.inc.sh')" ] \
  && pass "12 CONTROL a feature file outside tests/ no test names still falls back to every file" || fail "12 control" "$plan12c"
g reset -q --hard master; g clean -qfd
# 13
mkdir -p "$R/a" "$R/b" "$R/c/d"; printf 'a\n' >"$R/a/spec.md"; printf 'b\n' >"$R/b/spec.md"; printf 'd\n' >"$R/c/d/spec.md"
printf 'o\n' >"$R/only-one.md"
printf '#!/usr/bin/env bash\nprintf x >"$T/spec.md"\n' >"$D/specfix.tst.sh"
printf '#!/usr/bin/env bash\ncat "$ROOT/a/spec.md"\n' >"$D/areader.tst.sh"
printf '#!/usr/bin/env bash\ncat "$FIX/d/spec.md"\n' >"$D/dreader.tst.sh"
printf '#!/usr/bin/env bash\nprintf x >"$T/only-one.md"\n' >"$D/onefix.tst.sh"
g add -A; g commit -qm 'two spec.md, a unique doc, their tests'
plan13() { printf 'z\n' >>"$R/$1"; g add -A; g commit -qm "$1"; (cd "$R" && ORC_TEST_BASE=HEAD~1 ORC_TEST_ALWAYS='' bash "$D/changed-tests.sh"); }
p13=$(plan13 b/spec.md)
[ "$p13" = "$(printf 'ignore\tb/spec.md\tdoc')" ] \
  && pass "13 a shared doc name keys by its path: b/spec.md selects no test" || fail "13 shared doc name" "$p13"
p13=$(plan13 a/spec.md)
[ "$p13" = "$(printf 'run\tareader.tst.sh\tnames a/spec.md')" ] \
  && pass "13 CONTROL a/spec.md selects areader.tst.sh, its path reader" || fail "13 control path" "$p13"
p13=$(plan13 c/d/spec.md)
[ "$p13" = "$(printf 'run\tdreader.tst.sh\tnames c/d/spec.md')" ] \
  && pass "13 CONTROL c/d/spec.md selects dreader.tst.sh by its trailing d/spec.md" || fail "13 control trailing path" "$p13"
p13=$(plan13 only-one.md)
[ "$p13" = "$(printf 'run\tonefix.tst.sh\tnames only-one.md')" ] \
  && pass "13 CONTROL a unique doc name selects onefix.tst.sh" || fail "13 control unique" "$p13"
g reset -q --hard master; g clean -qfd
# 14
mkdir -p "$O/src/bash/scripts"
printf '#!/usr/bin/env bash\n# STEP=030-cloud-run-hub; reads the step dir, drives scripts/tf-030-import-existing-cloud-run.sh\n' >"$D/tf-030-import-existing-cloud-run.tst.sh"
printf 'importer_030_fn() { :; }\n' >"$O/src/bash/scripts/tf-030-import-existing-cloud-run.sh"
g add -A; g commit -qm 'the step-030 test and its importer'
plan14() { (cd "$R" && ORC_TEST_BASE=master ORC_TEST_ALWAYS='' ORC_TEST_FILES="$1" bash "$D/changed-tests.sh"); }
tf030=csi-spl-iac/src/terraform/030-cloud-run-hub/zz-rc01-fixture.tf
p14=$(plan14 "$tf030")
[ "$p14" = "$(printf 'run\ttf-030-import-existing-cloud-run.tst.sh\tnames %s' "$tf030")" ] \
  && pass "14 test: a step-030 tf file selects tf-030-import-existing-cloud-run.tst.sh" || fail "14 test" "$p14"
p14=$(plan14 csi-spl-iac/src/terraform/099-other/zz-rc01-other.tf)
[ "$p14" = "$(printf 'ignore\tcsi-spl-iac/src/terraform/099-other/zz-rc01-other.tf\toutside csi-spl-orc, no orc test names it')" ] \
  && pass "14 CONTROL a tf step no row covers is ignored" || fail "14 control other step" "$p14"
p14=$(plan14 csi-spl-orc/src/bash/scripts/tf-030-import-existing-cloud-run.sh)
[ "$p14" = "$(printf 'run\ttf-030-import-existing-cloud-run.tst.sh\tnames csi-spl-orc/src/bash/scripts/tf-030-import-existing-cloud-run.sh')" ] \
  && pass "14 ctrl: the importer (orc) selects the test" || fail "14 ctrl" "$p14"
grep -qx csi-spl-iac/src/terraform/030-cloud-run-hub <<<"$(bash "$D/changed-tests.sh" --ext-paths)" \
  && pass "14 --ext-paths lists the step-030 dir" || fail "14 --ext-paths" "$(bash "$D/changed-tests.sh" --ext-paths)"
g reset -q --hard master; g clean -qfd
# 15
mkdir -p "$O/src/bash/run"
printf '#!/usr/bin/env bash\n# every orc shell file: no hostname read\necho ran-box\n' >"$D/box-name-from-cnf.tst.sh"
printf '#!/usr/bin/env bash\n# sources spl-new-lanes.func.sh\necho ran-lanes\n' >"$D/spl-new-lanes.tst.sh"
g add -A; g commit -qm 'the hostname guard, a test of the new file'
new15=csi-spl-orc/src/bash/run/spl-new-lanes.func.sh
printf 'spl_new_lanes() { :; }\n' >"$R/$new15"
p15=$( (cd "$R" && ORC_TEST_BASE=master ORC_TEST_FILES="$new15" bash "$D/changed-tests.sh") )
grep -qx "$(printf 'run\tbox-name-from-cnf.tst.sh\talways-run')" <<<"$p15" \
  && grep -qx "$(printf 'run\tspl-new-lanes.tst.sh\tnames %s' "$new15")" <<<"$p15" \
  && pass "15 test: a new orc run file's plan includes box-name-from-cnf.tst.sh" || fail "15 test" "$p15"
p15=$( (cd "$R" && ORC_TEST_BASE=master ORC_TEST_FILES=pre-push-always-run-only bash "$D/changed-tests.sh") )
grep -qx "$(printf 'run\tbox-name-from-cnf.tst.sh\talways-run')" <<<"$p15" \
  && pass "15 the always-only plan (a \`full\` answer in the pre-push part) includes it" || fail "15 always-only" "$p15"
p15=$( (cd "$R" && ORC_TEST_BASE=master ORC_TEST_FILES="$new15" \
  ORC_TEST_ALWAYS='require-cloud-env.tst.sh run-eager-files.tst.sh' bash "$D/changed-tests.sh") )
! grep -q 'box-name-from-cnf' <<<"$p15" && grep -q 'spl-new-lanes.tst.sh' <<<"$p15" \
  && pass "15 RED CONTROL: the list before SPL-7369 leaves box-name-from-cnf.tst.sh out" || fail "15 red control" "$p15"
g reset -q --hard master; g clean -qfd
# 16
mkdir -p "$O/src/bash/run"
lib16=csi-spl-orc/src/bash/run/spl-shared-lib.func.sh
cat >"$R/$lib16" <<'LIB'
# a shared lib: every test below sources it
SHARED_LIB_X=1
spl_shared_alpha() {
  echo alpha
}
spl_shared_beta() {
  echo beta
}
spl_shared_gamma() {
  spl_shared_alpha | tr a A
}
spl_shared_delta() { echo delta; }
LIB
for t in alpha beta gamma; do
  printf '#!/usr/bin/env bash\n. spl-shared-lib.func.sh\nspl_shared_%s\n' "$t" >"$D/shared-$t.tst.sh"
done
printf '#!/usr/bin/env bash\n. spl-shared-lib.func.sh\necho sources-only\n' >"$D/shared-src.tst.sh"
g add -A; g commit -qm 'a shared lib and four tests that source it'
plan16() { (cd "$R" && ORC_TEST_BASE=HEAD ORC_TEST_ALWAYS='' ORC_TEST_FILES="$lib16" "$@" bash "$D/changed-tests.sh"); }
runs16() { awk -F'\t' '$1 == "run" { printf "%s ", $2 }' <<<"$1"; }
all16='shared-alpha.tst.sh shared-beta.tst.sh shared-gamma.tst.sh shared-src.tst.sh '
sed -i 's/echo beta/echo BETA/' "$R/$lib16"
p16=$(plan16 env ORC_TEST_FN_SCOPE=1)
[ "$(runs16 "$p16")" = 'shared-beta.tst.sh ' ] && grep -q "calls spl_shared_beta, changed in $lib16" <<<"$p16" \
  && pass "16 test: a changed function of a shared lib selects only the test that calls it" || fail "16 test beta" "$p16"
p16=$(plan16 env -u ORC_TEST_FN_SCOPE)
[ "$(runs16 "$p16")" = "$all16" ] \
  && pass "16 CONTROL without ORC_TEST_FN_SCOPE (CI, the full plan) every test naming the lib still runs" || fail "16 control unscoped" "$p16"
g checkout -q -- .
sed -i 's/echo alpha/echo ALPHA/' "$R/$lib16"
p16=$(plan16 env ORC_TEST_FN_SCOPE=1)
[ "$(runs16 "$p16")" = 'shared-alpha.tst.sh shared-gamma.tst.sh ' ] \
  && pass "16 a changed function also selects the tests of its callers in the same file" || fail "16 callers" "$p16"
g checkout -q -- .
sed -i 's/SHARED_LIB_X=1/SHARED_LIB_X=2/' "$R/$lib16"
p16=$(plan16 env ORC_TEST_FN_SCOPE=1)
[ "$(runs16 "$p16")" = "$all16" ] \
  && pass "16 CONTROL a change outside any function keeps every test naming the lib" || fail "16 control top-level" "$p16"
g checkout -q -- .
sed -i 's/^# a shared lib.*/# a shared lib, reworded/' "$R/$lib16"
p16=$(plan16 env ORC_TEST_FN_SCOPE=1)
[ "$(runs16 "$p16")" = "$all16" ] \
  && pass "16 CONTROL a comment-only change keeps every test naming the lib" || fail "16 control comment" "$p16"
g checkout -q -- .
sed -i 's/echo delta/echo DELTA/' "$R/$lib16"
p16=$(plan16 env ORC_TEST_FN_SCOPE=1)
[ "$(runs16 "$p16")" = "$all16" ] \
  && pass "16 CONTROL a changed function no test calls keeps every test naming the lib" || fail "16 control no caller" "$p16"
g reset -q --hard master; g clean -qfd
# 17
any17="agy-login-forms alert-priorities install-box-crons"
cg17="force-push-guard force-push-guard-hook-impl spl-cmd-guard-mode"
for t in $any17 $cg17 spl-orch-watch run-path-bin; do printf '#!/usr/bin/env bash\necho stub\n' >"$D/$t.tst.sh"; done
printf '#!/usr/bin/env bash\n# writes a main.rs\n' >"$D/names17.tst.sh"
rs17=csi-spl-orc/src/rust
plan17() { (cd "$R" && ORC_TEST_BASE=master ORC_TEST_ALWAYS='' ORC_TEST_FILES="$1" bash "$D/changed-tests.sh") | cut -f1,2 | sed 's/^run\t//; s/\.tst\.sh$//; s/\t/:/' | sort | paste -sd' '; }
is17() { local p w; p=$(plan17 "$2"); w=$(tr ' ' '\n' <<<"$3" | sort | paste -sd' '); [ "$p" = "$w" ] && pass "17 $1" || fail "17 $1" "$p"; }
for f in src/zz.rs parity/zz.py .cargo/config.toml Cargo.toml Cargo.lock rust-toolchain.toml rustfmt.toml; do
  is17 "spl-agent-hook/$f" "$rs17/spl-agent-hook/$f" "$any17"
  is17 "spl-cmd-guard/$f" "$rs17/spl-cmd-guard/$f" "$any17 $cg17"
done
is17 "spl-orch-watch/src/zz.rs" "$rs17/spl-orch-watch/src/zz.rs" "$any17 spl-orch-watch"
is17 "spl-run-path/Cargo.toml" "$rs17/spl-run-path/Cargo.toml" "$any17 run-path-bin"
is17 "a crate file and a bash file: both selections" "$rs17/spl-agent-hook/src/zz.rs csi-spl-orc/lib/bash/funcs/foo.func.sh" "$any17 foo"
full17() { local p; p=$(cd "$R" && ORC_TEST_BASE=master ORC_TEST_FILES="$2" bash "$D/changed-tests.sh"); [ "$p" = "full"$'\t'"$3" ] && pass "17 CONTROL $1 is full" || fail "17 control $1" "$p"; }
for f in spl-new/src/zz.rs spl-new/src/main.rs spl-agent-hook/build.rs; do full17 "$f" "$rs17/$f" "no crate row for $rs17/$f"; done
full17 "an unnamed orc file beside a crate file" "$rs17/spl-agent-hook/src/zz.rs csi-spl-orc/src/zz-made-up.py" "no test names csi-spl-orc/src/zz-made-up.py"
! bash "$D/changed-tests.sh" --ext-paths | grep '^csi-spl-orc/' >/dev/null && pass "17 --ext-paths lists no orc path" || fail "17 --ext-paths"
g reset -q --hard master; g clean -qfd
# 18
k18=spl-box-config-apply.tst.sh; r18=csi-spl-orc/src/bash/run
mkdir -p "$R/$r18"; cp "$PROJ_ROOT/src/bash/tests/$k18" "$D/"
for f in a b; do printf 'x="$(spl_box_key OLD_%s)"\n' "${f^}" >"$R/$r18/spl-key-$f.func.sh"; done
printf '# names spl-key-a spl-key-b spl-key-new spl-key-scr foo.func.sh\n' >"$D/named18.tst.sh"
g add -A; g commit -qm 'two key readers, the schema test'
is18() { # <yes|no> <what> <repo path> <text>: append the text, ask the map
  local p w=no; mkdir -p "$(dirname "$R/$3")"; printf '%s\n' "$4" >>"$R/$3"; p=$(cd "$R" && ORC_TEST_BASE=HEAD ORC_TEST_ALWAYS='' bash "$D/changed-tests.sh")
  grep -qx "run"$'\t'"$k18"$'\t'"$3 names a new box.env key: NEW_K" <<<"$p" && w=yes
  [ "$w" = no ] && grep -q "$k18" <<<"$p" && w=other
  [ "$w" = "$1" ] && grep -q named18 <<<"$p" && pass "18 $2: $1" || fail "18 $2" "$p"; reset_tree; }
is18 yes "an added key read" "$r18/spl-key-a.func.sh" 'y="$(spl_box_key NEW_K)"'
is18 yes "the other reader, in lib/" csi-spl-orc/lib/bash/funcs/foo.func.sh 'spl_file_stream_boxenv NEW_K'
is18 yes "a new file" "$r18/spl-key-new.func.sh" 'spl_box_key NEW_K'
is18 yes "a comment case 7 counts" "$r18/spl-key-a.func.sh" '# spl_box_key NEW_K'
is18 no "CONTROL a key the base reads" "$r18/spl-key-a.func.sh" 'spl_file_stream_boxenv OLD_B'
is18 no "CONTROL a file case 7 does not read" csi-spl-orc/src/bash/scripts/spl-key-scr.sh 'spl_box_key NEW_K'
g mv "$r18/spl-key-b.func.sh" "$r18/spl-key-new.func.sh"; is18 no "CONTROL a moved read" "$r18/spl-key-new.func.sh" ''; g reset -q --hard; g clean -qfd
: >"$R/$r18/spl-key-a.func.sh"; is18 no "CONTROL a removed read" "$r18/spl-key-a.func.sh" ''
sed -i 's/grep -rhoE/grep -rohE/' "$D/$k18"; p18=$(plan)
[ "$p18" = "full"$'\t'"no box.env key pattern in $k18" ] && pass "18 a case 7 the map cannot read is full" || fail "18 unreadable" "$p18"
g reset -q --hard master; g clean -qfd
# 19
wj=orc-jobs-derivation.tst.sh; dt=csi-spl-orc/src/bash/tests
printf '# reads orc-shard-weights.txt\n' >"$D/$wj"; printf '* 30\nweighted.tst.sh 12\n' >"$D/orc-shard-weights.txt"
printf 'echo w\n' >"$D/weighted.tst.sh"; printf 'echo u\n' >"$D/unweighted.tst.sh"; mkdir -p "$O/src/bash/features/f19/tests"
printf 'echo f\n' >"$O/src/bash/features/f19/tests/weighted.tst.sh"; g add -A; g commit -qm 'weights, their check, two tests'
plan19() { (cd "$R" && ORC_TEST_BASE=HEAD ORC_TEST_ALWAYS='' bash "$D/changed-tests.sh"); }
sel19="run"$'\t'"$wj"$'\t'"deleted test $dt/weighted.tst.sh is in orc-shard-weights.txt"
g rm -q "$D/weighted.tst.sh"; p19=$(plan19)
grep -qx "$sel19" <<<"$p19" && pass "19 a deleted weighted test selects $wj" || fail "19 deleted" "$p19"; g reset -q --hard
g mv "$D/weighted.tst.sh" "$D/moved.tst.sh"; p19=$(plan19)
grep -qx "$sel19" <<<"$p19" && pass "19 a renamed weighted test selects $wj" || fail "19 renamed" "$p19"
sed -i 's/^weighted/moved/' "$D/orc-shard-weights.txt"; p19=$(plan19)
grep -q "^run"$'\t'"$wj"$'\t' <<<"$p19" && pass "19 a rename that also changes the list selects $wj" || fail "19 rename + list" "$p19"; g reset -q --hard
g rm -q "$D/unweighted.tst.sh"; p19=$(plan19)
[ "$p19" = "ignore"$'\t'"$dt/unweighted.tst.sh"$'\t'"deleted test" ] && pass "19 CONTROL a deleted test the weights do not name is ignored" || fail "19 control unweighted" "$p19"; g reset -q --hard
g rm -q "$O/src/bash/features/f19/tests/weighted.tst.sh"; p19=$(plan19)
grep -q "$wj" <<<"$p19" && fail "19 control feature" "$p19" || pass "19 CONTROL a deleted feature test of a weighted name does not select $wj"
g reset -q --hard master; g clean -qfd
# 8
printf 'do_foo() { echo foo4; }\n' >"$O/lib/bash/funcs/foo.func.sh"
res="$T/bg/result"; mkdir -p "$T/bg"
start=$SECONDS
(cd "$R" && ORC_TEST_BASE=master bash "$D/run-all-tests.sh" --background "$res" --changed) >"$T/out" 2>&1
[ $((SECONDS - start)) -lt 3 ] && grep -q "result $res" "$T/out" && pass "8 --background returns at once" || fail "8 returns" "$(cat "$T/out")"
for _ in $(seq 1 100); do [ -f "$res" ] && break; sleep 0.2; done
[ "$(cat "$res" 2>/dev/null)" = "rc=0 2/2 test files passed" ] && grep -qx ran-foo "$res.log" \
  && pass "8 the result file carries rc + count, the log holds the run" || fail "8 result" "$(cat "$res" "$res.log" 2>&1)"

echo "-- run-all-tests-changed.tst.sh: $fails failed"
[ "$fails" -eq 0 ]
