#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8306 (owner HUM-10: "all of those gates should fire ONLY for
#   the changes of the specific file types they are supposed to check"): the
#   code parts iac, orc and api fire only for their own file types; a doc a
#   part's files name selects only the tests that read it.
#   1. cnf-only push                         -> cnf + iac-cross with the fast
#      iac tests that read the cnf, no iac suite, no orc; a slow-tier cnf
#      reader is not selected; a test that hands an action the real tree
#      with an env (APP_PATH="$APP_ROOT" ENV=dev, R7 c-660 W1) is selected,
#      one that hands it the tree with no env is not
#   2. cnf + an orc .sh                      -> orc + cnf + iac-cross with
#      the cnf readers, no iac suite (RED on 27a82d35bb: no cnf reader ran,
#      R7 c-655 W1; RED on its parent: the whole iac suite); an orc .sh
#      ALONE -> orc, no cnf, no cnf reader (c-655 N2)
#   3. an iac .md no iac file names          -> no iac (RED on master: iac)
#   4. an iac .md only an iac test names     -> iac, IAC_TEST_ONLY = that test
#      (RED on master: the whole suite)
#   5. CONTROLS: an iac .md an iac action names, or an iac .md + an iac .sh
#      -> the whole iac suite; an iac .sh alone -> the whole suite; an iac
#      .md only a workflow names -> the whole suite (c-655 N4)
#   6. an rdb/api .md no file names          -> no api (RED on master: api);
#      CONTROLS: a .md under testdata/ and .version -> api
#   7. an orc .md no orc file names          -> no orc (RED on master: orc);
#      CONTROL: an orc .md an orc test names -> orc
#   8. the real orc part: no orc code changed (an outside-map path) -> the
#      run carries ORC_TEST_ALWAYS= (empty) and bash-cleancode does not run
#      (RED on master: the always-run list and bash-cleancode ran);
#      CONTROL: an orc .sh -> the always-run default and bash-cleancode
#   PLAN mode (cases 1-7) returns before any part runs; case 8 stubs the orc
#   suite's runner, map and bash-cleancode. PP_FUNC=<file> runs the cases on
#   another copy of the gate (the red control:
#   git show origin/master:csi-spl-iac/src/bash/run/check-pre-push.func.sh).
#------------------------------------------------------------------------------
set -uo pipefail
unset PRE_PUSH_NO_CACHE PRE_PUSH_MODE PRE_PUSH_SKIP_PASSED PRE_PUSH_ONLY PRE_PUSH_LINT PRE_PUSH_LINT_ONLY PRE_PUSH_CROSS PRE_PUSH_E2E PRE_PUSH_FEATURES PRE_PUSH_TIER PRE_PUSH_REF PRE_PUSH_REVIEW_PARTS PRE_PUSH_SLOT_PARTS AGENT_ID SPOOL_AGENT_ID 2>/dev/null || true
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC="${PP_FUNC:-$PROJ_ROOT/src/bash/run/check-pre-push.func.sh}"

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1" "want '$2' got '$3'"; }
has() { [[ " $3 " == *" $2 "* ]] && pass "$1" || fail "$1" "'$2' not in '$3'"; }
hasnt() { [[ " $3 " != *" $2 "* ]] && pass "$1" || fail "$1" "'$2' in '$3'"; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export XDG_CACHE_HOME="$T/xdg"
R="$T/repo"; git init -q "$R"
seed() { mkdir -p "$R/$(dirname "$1")"; printf '%s\n' "$2" >"$R/$1"; }
seed csi-spl-cnf/csi-spl/dev.env.yaml 'a: 1'
seed csi-spl-orc/src/bash/run/x-act.func.sh 'do_x_act() { :; }'
seed csi-spl-orc/README.md 'orc doc'
seed csi-spl-orc/doc/named.md 'orc doc a test reads'
seed csi-spl-orc/src/bash/tests/named-doc.tst.sh 'cat doc/named.md'
seed csi-spl-iac/README.md 'iac doc'
seed csi-spl-iac/doc/test-read.md 'iac doc a test reads'
seed csi-spl-iac/doc/action-read.md 'iac doc an action reads'
seed csi-spl-iac/src/bash/tests/reads-doc.tst.sh 'grep x doc/test-read.md'
seed csi-spl-iac/src/bash/run/reads-doc.func.sh 'cat doc/action-read.md'
seed csi-spl-iac/src/bash/run/y-act.func.sh 'do_y_act() { :; }'
seed csi-spl-iac/doc/gh-read.md 'iac doc a workflow reads'
seed .github/workflows/w.yml 'run: cat csi-spl-iac/doc/gh-read.md'
seed csi-spl-iac/src/bash/tests/cnf-reader.tst.sh 'grep x "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"'
seed csi-spl-iac/src/bash/tests/cnf-indirect.tst.sh 'APP_PATH="$APP_ROOT" ENV=dev bash -c do_x_act'
seed csi-spl-iac/src/bash/tests/tree-no-env.tst.sh 'APP_PATH="$APP_ROOT" bash -c do_x_act'
printf '#!/bin/bash\n# pre-push-tier: slow -- CI owns it\ngrep x prd.env.yaml\n' >"$R/csi-spl-iac/src/bash/tests/cnf-slow.tst.sh"
seed csi-spl-rdb/README.md 'rdb doc'
seed csi-spl-api/src/go/x/testdata/case.md 'test input'
seed .version '1.0.0'
git -C "$R" add -A; git -C "$R" commit -qm seed; git -C "$R" branch base

do_log() { echo "$*"; }
do_check_dist_hygiene() { return 0; }
export APP_PATH="$R"
# shellcheck source=../run/check-pre-push.func.sh
. "$FUNC"
# the lint parts have their own suite; here they would only add words
_ppl_plan() { _PPL_SELECTED=""; }

# A lane branch off base that edits the given files.
lane() {  # <name> <path>...
  local f; git -C "$R" checkout -q -B "$1" base; shift
  for f in "$@"; do echo "edit" >>"$R/$f"; done
  git -C "$R" add -A; git -C "$R" commit -qm lane
}
# PLAN mode -> "parts=<parts> only=<iac test list>"
plan() {
  local out
  out="$(PRE_PUSH_PLAN=1 PRE_PUSH_TREE="$R" PRE_PUSH_BASE=base PRE_PUSH_LOG="$T/plan.log" \
           PRE_PUSH_CACHE="$T/cache" PRE_PUSH_EXTRA_PATH='' do_check_pre_push 2>&1)"
  printf 'parts=%s only=%s\n' "$(sed -n 's/^PRE_PUSH_PLAN .* parts=//p' <<<"$out")" \
    "$(sed -n 's/^PRE_PUSH_IAC_ONLY //p' <<<"$out")"
}
parts() { sed 's/^parts=\(.*\) only=.*/\1/' <<<"$1"; }
only() { sed 's/.* only=//' <<<"$1"; }
# the iac-cross tests a change selects (the real map + the cnf readers)
# shellcheck disable=SC2034 # parts: _ppx_parts appends to it
cross() { local parts="" _PP_TOP="$R"; _ppx_parts "$(git -C "$R" diff --name-only base...HEAD)" "$R"; echo "$_PPX_TESTS"; }

lane c1 csi-spl-cnf/csi-spl/dev.env.yaml; p="$(plan)"
has "1. cnf-only -> cnf" cnf "$(parts "$p")"
hasnt "1. ... no iac" iac "$(parts "$p")"
hasnt "1. ... no orc" orc "$(parts "$p")"
has "1. ... iac-cross" iac-cross "$(parts "$p")"
x="$(cross)"
has "1. ... runs the fast cnf reader" cnf-reader.tst.sh "$x"
hasnt "1. ... not the slow-tier one" cnf-slow.tst.sh "$x"
has "1. ... runs the indirect reader (R7 c-660 W1)" cnf-indirect.tst.sh "$x"
hasnt "1. ... not a real-tree test with no env" tree-no-env.tst.sh "$x"

lane c2 csi-spl-cnf/csi-spl/dev.env.yaml csi-spl-orc/src/bash/run/x-act.func.sh; p="$(plan)"
has "2. cnf + orc .sh -> orc" orc "$(parts "$p")"
has "2. ... and cnf" cnf "$(parts "$p")"
hasnt "2. ... no iac suite (the cnf yaml is the cnf part's)" iac "$(parts "$p")"
has "2. ... iac-cross" iac-cross "$(parts "$p")"
x="$(cross)"
has "2. ... runs the cnf reader (R7 c-655 W1)" cnf-reader.tst.sh "$x"
has "2. ... runs the indirect reader (R7 c-660 W1)" cnf-indirect.tst.sh "$x"
lane c2b csi-spl-orc/src/bash/run/x-act.func.sh; p="$(plan)"
has "2. an orc .sh ALONE -> orc" orc "$(parts "$p")"
hasnt "2. ... no cnf" cnf "$(parts "$p")"
hasnt "2. ... no cnf reader" cnf-reader.tst.sh "$(cross)"

lane c3 csi-spl-iac/README.md; p="$(plan)"
hasnt "3. an iac .md no iac file names -> no iac" iac "$(parts "$p")"

lane c4 csi-spl-iac/doc/test-read.md; p="$(plan)"
has "4. an iac .md an iac test names -> iac" iac "$(parts "$p")"
eq "4. ... runs only that test" reads-doc.tst.sh "$(only "$p")"

lane c5a csi-spl-iac/doc/action-read.md; p="$(plan)"
has "5. CONTROL: an iac .md an iac action names -> iac" iac "$(parts "$p")"
eq "5. ... the whole suite" "" "$(only "$p")"
lane c5b csi-spl-iac/doc/test-read.md csi-spl-iac/src/bash/run/y-act.func.sh; p="$(plan)"
eq "5. CONTROL: a named iac .md + an iac .sh -> the whole suite" "" "$(only "$p")"
lane c5c csi-spl-iac/src/bash/run/y-act.func.sh; p="$(plan)"
has "5. CONTROL: an iac .sh -> iac" iac "$(parts "$p")"
eq "5. ... the whole suite" "" "$(only "$p")"
lane c5d csi-spl-iac/doc/gh-read.md; p="$(plan)"
has "5. CONTROL: an iac .md only a workflow names -> iac" iac "$(parts "$p")"
eq "5. ... the whole suite" "" "$(only "$p")"

lane c6 csi-spl-rdb/README.md; p="$(plan)"
hasnt "6. an rdb .md no file names -> no api" api "$(parts "$p")"
lane c6b csi-spl-api/src/go/x/testdata/case.md; p="$(plan)"
has "6. CONTROL: a .md under testdata/ -> api" api "$(parts "$p")"
lane c6c .version; p="$(plan)"
has "6. CONTROL: .version -> api" api "$(parts "$p")"

lane c7 csi-spl-orc/README.md; p="$(plan)"
hasnt "7. an orc .md no orc file names -> no orc" orc "$(parts "$p")"
lane c7b csi-spl-orc/doc/named.md; p="$(plan)"
has "7. CONTROL: an orc .md an orc test names -> orc" orc "$(parts "$p")"

# 8. the real orc part on stubs: the map plans one test, the runner records
# ORC_TEST_ALWAYS as it sees it, bash-cleancode records that it ran.
mkdir -p "$R/csi-spl-orc/src/bash/tests" "$R/csi-spl-iac/src/bash/tests" "$R/csi-spl-iac/src/terraform/030-x"
printf '#!/bin/bash\nprintf "run\\tx.tst.sh\\tmap\\n"\n' >"$R/csi-spl-orc/src/bash/tests/changed-tests.sh"
printf '#!/bin/bash\necho "always=${ORC_TEST_ALWAYS-unset}" >>"%s"\n' "$T/orc.runs" >"$R/csi-spl-orc/src/bash/tests/run-all-tests.sh"
printf '#!/bin/bash\necho cleancode >>"%s"\n' "$T/orc.runs" >"$R/csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh"
echo 'x' >"$R/csi-spl-iac/src/terraform/030-x/main.tf"
git -C "$R" add -A; git -C "$R" commit -qm orc-stubs; git -C "$R" branch -f base HEAD
_pp_load_read() { :; }
_pp_budget() { echo 60; }
orc_run() {  # -> what the stubs recorded, space separated
  : >"$T/orc.runs"
  ( _PP_TOP="$R" base=base _PP_TIER=fast _pp_part_orc "$R" ) >/dev/null 2>&1
  paste -sd' ' "$T/orc.runs"
}
lane c8 csi-spl-iac/src/terraform/030-x/main.tf; o="$(orc_run)"
eq "8. no orc code changed -> only the mapped tests, no always-run list, no bash-cleancode" "always=" "$o"
lane c8b csi-spl-orc/src/bash/run/x-act.func.sh; o="$(orc_run)"
eq "8. CONTROL: an orc .sh -> the always-run default and bash-cleancode" "always=unset cleancode" "$o"

echo "-- $(basename "$0"): $fails failed"
[ "$fails" -eq 0 ]
