#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8313 (owner HUM-10, 2026-12-17: "bash lint and checks should be
#   done only when *.sh or yaml config files are changed in the cnf submodule",
#   python checks only for *.py, terraform checks only for *.tf): the iac and
#   orc parts run their bash checks only for a bash change.
#   1. a step .tf alone            -> iac runs only the tests that read
#      terraform or name the file (RED on master: the whole iac suite)
#   2. a .github workflow alone    -> iac runs only the workflow tests
#      (RED on master: the whole iac suite)
#   3. an iac .sh a test names     -> that test + the whole-tree shell guards
#      (RED on master: the whole iac suite)
#   4. CONTROLS -> the whole iac suite: an iac .sh no test names, the iac
#      runner, an iac lib, a .tf on the full tier, a .tf + an unnamed .sh
#   5. an orc .py                  -> orc-scope=nosh, the run carries
#      ORC_TEST_ALWAYS= (empty) and bash-cleancode does not run (RED on
#      master: the always-run list and bash-cleancode ran);
#      CONTROL: an orc .sh -> no scope, the always-run default + bash-cleancode
#   6. _pp_is_shell: a no-extension file with a bash shebang is shell, a .py
#      or a no-extension text file is not, a deleted no-extension file is
#   7. only the commits select (owner HUM-10 2026-12-17: "commits - meaning
#      the commits which are targeted to mergge into the master"): a
#      .sh-only commit with an untracked .py and an uncommitted .tf edit
#      plans no python check and no iac (RED on master: lint-py and iac)
#   PLAN mode (1-5 plan) returns before any part runs; 5 then drives the real
#   orc part on a stub map, runner and bash-cleancode. PP_FUNC=<file> runs the
#   cases on another copy of the gate (the red control:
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
TD=csi-spl-iac/src/bash/tests
seed csi-spl-iac/src/terraform/030-x/main.tf 'resource "x" "y" {}'
seed .github/workflows/10_x.yml 'on: push'
seed csi-spl-iac/src/bash/run/y-act.func.sh 'do_y_act() { :; }'
seed csi-spl-iac/src/bash/run/z-act.func.sh 'do_z_act() { :; }'
seed csi-spl-iac/lib/bash/funcs/l.func.sh 'spl_lib_fn() { :; }'
seed $TD/run-all-tests.sh '#!/bin/bash'
seed $TD/tf-reader.tst.sh 'ls src/terraform'
seed $TD/wf-reader.tst.sh 'cat .github/workflows/*.yml'
seed $TD/names-y.tst.sh 'do_y_act'
seed $TD/other.tst.sh 'true'
seed $TD/bash-cleancode.tst.sh 'true'
seed $TD/action-header-tags.tst.sh 'true'
seed csi-spl-orc/src/bash/scripts/close.py 'print(1)'
seed csi-spl-orc/src/bash/run/x-act.func.sh 'do_x_act() { :; }'
seed csi-spl-orc/src/bash/hooks/pre-push '#!/usr/bin/env bash'
seed csi-spl-orc/doc/notes 'plain text'
git -C "$R" add -A; git -C "$R" commit -qm seed; git -C "$R" branch base

do_log() { echo "$*"; }
do_check_dist_hygiene() { return 0; }
export APP_PATH="$R"
# shellcheck source=../run/check-pre-push.func.sh
. "$FUNC"
# the lint, cross and feature parts have their own suites (case 7 keeps the real lint plan)
eval "$(declare -f _ppl_plan | sed '1s/^_ppl_plan/_ppl_plan_real/')"
_ppl_plan() { _PPL_SELECTED=""; }

lane() {  # <name> <path>...
  local f; git -C "$R" checkout -q -B "$1" base; shift
  for f in "$@"; do echo "edit" >>"$R/$f"; done
  git -C "$R" add -A; git -C "$R" commit -qm lane
}
plan() {  # [tier] -> "parts=<parts> only=<iac tests> orc=<orc scope>"
  local out
  out="$(PRE_PUSH_PLAN=1 PRE_PUSH_TIER="${1:-fast}" PRE_PUSH_TREE="$R" PRE_PUSH_BASE=base PRE_PUSH_LOG="$T/plan.log" \
           PRE_PUSH_CACHE="$T/cache" PRE_PUSH_EXTRA_PATH='' PRE_PUSH_CROSS=0 PRE_PUSH_FEATURES=0 do_check_pre_push 2>&1)"
  printf 'parts=%s only=%s orc=%s\n' \
    "$(sed -n 's/^PRE_PUSH_PLAN .* parts=//p' <<<"$out" | sed 's/ [a-z]*-scope=.*//')" \
    "$(sed -n 's/^PRE_PUSH_IAC_ONLY //p' <<<"$out")" \
    "$(sed -n 's/^PRE_PUSH_PLAN .* orc-scope=\([a-z]*\).*/\1/p' <<<"$out")"
}
parts() { sed 's/^parts=\(.*\) only=.*/\1/' <<<"$1"; }
only() { sed 's/.* only=\(.*\) orc=.*/\1/' <<<"$1"; }
orcs() { sed 's/.* orc=//' <<<"$1"; }

lane c1 csi-spl-iac/src/terraform/030-x/main.tf; p="$(plan)"
has "1. a .tf -> iac" iac "$(parts "$p")"
eq "1. ... only the tests that read terraform" "tf-reader.tst.sh" "$(only "$p")"

lane c2 .github/workflows/10_x.yml; p="$(plan)"
has "2. a workflow .yml -> iac" iac "$(parts "$p")"
eq "2. ... only the workflow tests" "wf-reader.tst.sh" "$(only "$p")"

lane c3 csi-spl-iac/src/bash/run/y-act.func.sh; p="$(plan)"
eq "3. an iac .sh a test names -> that test + the shell guards" \
  "action-header-tags.tst.sh bash-cleancode.tst.sh names-y.tst.sh" "$(only "$p")"

lane c4a csi-spl-iac/src/bash/run/z-act.func.sh; p="$(plan)"
eq "4. CONTROL: an iac .sh no test names -> the whole suite" "" "$(only "$p")"
lane c4b $TD/run-all-tests.sh; p="$(plan)"
eq "4. CONTROL: the iac runner -> the whole suite" "" "$(only "$p")"
lane c4c csi-spl-iac/lib/bash/funcs/l.func.sh; p="$(plan)"
eq "4. CONTROL: an iac lib -> the whole suite" "" "$(only "$p")"
lane c4d csi-spl-iac/src/terraform/030-x/main.tf; p="$(plan full)"
eq "4. CONTROL: a .tf on the full tier -> the whole suite" "" "$(only "$p")"
lane c4e csi-spl-iac/src/terraform/030-x/main.tf csi-spl-iac/src/bash/run/z-act.func.sh; p="$(plan)"
eq "4. CONTROL: a .tf + an unnamed iac .sh -> the whole suite" "" "$(only "$p")"

lane c5 csi-spl-orc/src/bash/scripts/close.py; p="$(plan)"
has "5. an orc .py -> orc" orc "$(parts "$p")"
eq "5. ... orc-scope=nosh" nosh "$(orcs "$p")"
lane c5b csi-spl-orc/src/bash/run/x-act.func.sh; p="$(plan)"
eq "5. CONTROL: an orc .sh -> no orc scope" "" "$(orcs "$p")"

# 5, the real orc part: a stub map plans one test, the runner records
# ORC_TEST_ALWAYS as it sees it, bash-cleancode records that it ran
git -C "$R" checkout -q base
mkdir -p "$R/csi-spl-orc/src/bash/tests"
printf '#!/bin/bash\nprintf "run\\tx.tst.sh\\tmap\\n"\n' >"$R/csi-spl-orc/src/bash/tests/changed-tests.sh"
printf '#!/bin/bash\necho "always=${ORC_TEST_ALWAYS-unset}" >>"%s"\n' "$T/orc.runs" >"$R/csi-spl-orc/src/bash/tests/run-all-tests.sh"
printf '#!/bin/bash\necho cleancode >>"%s"\n' "$T/orc.runs" >"$R/$TD/bash-cleancode.tst.sh"
git -C "$R" add -A; git -C "$R" commit -qm orc-stubs
_pp_load_read() { :; }
_pp_budget() { echo 60; }
orc_run() {  # <orc scope> -> what the stubs recorded, space separated
  : >"$T/orc.runs"
  ( _PP_TOP="$R" base=base _PP_TIER=fast _PP_ORC_SCOPE="$1" _pp_part_orc "$R" ) >/dev/null 2>&1
  paste -sd' ' "$T/orc.runs"
}
lane c5c csi-spl-orc/src/bash/scripts/close.py; o="$(orc_run nosh)"
eq "5. an orc .py, the run: no always-run list, no bash-cleancode" "always=" "$o"
lane c5d csi-spl-orc/src/bash/run/x-act.func.sh; o="$(orc_run "")"
eq "5. CONTROL: an orc .sh, the run: the always-run default and bash-cleancode" "always=unset cleancode" "$o"

if declare -F _pp_is_shell >/dev/null; then
  _pp_is_shell "$R" csi-spl-orc/src/bash/hooks/pre-push && pass "6. a bash-shebang hook is shell" || fail "6. a bash-shebang hook is shell"
  _pp_is_shell "$R" csi-spl-orc/src/bash/scripts/close.py && fail "6. a .py is not shell" || pass "6. a .py is not shell"
  _pp_is_shell "$R" csi-spl-orc/doc/notes && fail "6. a no-extension text file is not shell" || pass "6. a no-extension text file is not shell"
  _pp_is_shell "$R" csi-spl-orc/gone && pass "6. a deleted no-extension file counts as shell" || fail "6. a deleted no-extension file counts as shell"
else
  fail "6. _pp_is_shell" "not defined"
fi

# 7. the working tree never selects a check
lane c7 csi-spl-orc/src/bash/run/x-act.func.sh
echo 'print(1)' >"$R/csi-spl-orc/src/bash/scripts/new.py"
echo 'edit' >>"$R/csi-spl-iac/src/terraform/030-x/main.tf"
_ppl_plan() { _ppl_plan_real "$@"; }
p="$(plan)"
hasnt "7. an uncommitted .tf selects no iac" iac "$(parts "$p")"
hasnt "7. an untracked .py selects no lint-py" lint-py "$(parts "$p")"
has "7. ... the committed .sh still selects orc" orc "$(parts "$p")"
_ppl_plan() { _PPL_SELECTED=""; }
git -C "$R" checkout -q -- . && rm -f "$R/csi-spl-orc/src/bash/scripts/new.py"

echo "-- $(basename "$0"): $fails failed"
[ "$fails" -eq 0 ]
