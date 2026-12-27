#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_check_new_sh_cap and the pre-push part lint-new-sh-cap (SPL-9759,
#          decision D7) refuse a NEW non-test .sh over 100 logic lines, and
#          only that: an edit, a rename, a restore, a test, a delete all pass.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
RUN_DIR="$TEST_DIR/../run" fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
do_log() { echo "$*"; }
do_check_dist_hygiene() { return 0; }
# shellcheck source=../run/check-pre-push.func.sh
. "$RUN_DIR/check-pre-push.func.sh"
_pp_release_note() { return 0; }  # the fixture commits carry no release note

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
G="$T/repo" D=csi-spl-orc/src/bash
g() { git -C "$G" "$@"; }
# body <n> [tag]: a shebang, a comment, blank lines and n logic lines
body() { printf '#!/bin/bash\n\n  # note\n\t\n'; seq -f "echo ${2:-x} %g" "$1"; }
put() { mkdir -p "$G/$(dirname "$1")"; body "${@:2}" >"$G/$1"; }
save() { g add -A; g commit -qm "$1"; }
fresh() { g reset -q --hard base; }
gate() {  # -> $rc, $out, $verdict of the part, through do_check_pre_push
  : >"$T/log"; rc=0
  out="$(PRE_PUSH_LINT_ONLY=lint-new-sh-cap PRE_PUSH_EXTRA_PATH='' PRE_PUSH_ONLY=lint PRE_PUSH_TREE="$G" \
    PRE_PUSH_BASE=base PRE_PUSH_LOG="$T/log" PRE_PUSH_CACHE="$T/cache" do_check_pre_push 2>&1)" || rc=$?
  verdict="$(sed -nE 's/.* PART lint-new-sh-cap ([A-Za-z-]+) .*/\1/p' "$T/log" | tail -1)"
}
refused() {  # <case> <text in the output>
  gate; [[ "$rc" == 1 && "$verdict" == FAIL && "$out" == *"$2"* ]] && pass "$1" || fail "$1" "rc=$rc verdict=$verdict $out"
}
allowed() {  # <case> <verdict>
  gate; [[ "$rc" == 0 && "$verdict" == "$2" ]] && pass "$1" || fail "$1" "rc=$rc verdict=$verdict $out"
}

mkdir -p "$G"; g init -q
put "$D/run/gone.sh" 300 gone; save old
g rm -q "$D/run/gone.sh"; g commit -qm drop
put "$D/run/big.sh" 4000 big; save baseline; g branch -f base

put "$D/run/new.sh" 101; save new
refused "1a. a new script of 101 logic lines is refused with its count and the limit" "NEW-SH-CAP $D/run/new.sh: 101 logic lines in a new script, the limit is 100"
[[ "$out" == *"smaller files, or write the logic in Perl"* && "$out" == *"NEW_SH_CAP_BASE=base ./run -a do_check_new_sh_cap"* ]] \
  && pass "1b. the refusal names the way out and the command" || fail "1b" "$out"
fresh; put "$D/run/new.sh" 100; save new
allowed "2. a new script of exactly 100 passes; blank and comment lines do not count" PASS
fresh; echo 'echo more' >>"$G/$D/run/big.sh"; save edit
allowed "3. an edit of an existing 4,000-line script passes" PASS
fresh; g mv "$D/run/big.sh" "$D/run/moved.sh"; save move
allowed "4a. a rename passes" PASS
g checkout -q base -- "$D/run/big.sh"; save copy
refused "4b. the same blob as a copy is new: the rename's PASS is not reused" "$D/run/"
fresh; put "$D/tests/a.sh" 900; put "$D/run/b.tst.sh" 900; put "$D/run/test-c.sh" 900; save tests
allowed "5. new long test files do not select the part" SKIP-untouched
fresh; g rm -q "$D/run/big.sh"; g commit -qm rm
allowed "6. a deleted script does not select the part" SKIP-untouched
fresh; put "$D/run/gone.sh" 300 gone; save restore
allowed "7a. an old script put back unchanged (a revert) passes" PASS
fresh; put "$D/run/new.sh" 101; save a; g rm -q "$D/run/new.sh"; g commit -qm b; put "$D/run/new.sh" 101; save c
refused "7b. add, delete, add again in one push is still new" "$D/run/new.sh: 101"

# 8. CI: every commit after the one that added the check itself
ci() { rc=0; out="$(NEW_SH_CAP_TREE="$G" NEW_SH_CAP_BASE=switch do_check_new_sh_cap 2>&1)" || rc=$?; }
fresh; ci
[[ "$rc" == 1 && "$out" == *"cannot list"* ]] && pass "8a. no anchor in the history fails closed" || fail "8a" "rc=$rc $out"
put "$D/run/before.sh" 500; save before; put "$_NSC_SELF" 5; save check
put "$D/run/split.sh" 150; save long; put "$D/run/split.sh" 90; save split
put "$D/run/grown.sh" 90; save short; put "$D/run/grown.sh" 150; save grown
g mv "$D/run/big.sh" "$D/run/moved.sh"; save move; ci
[[ "$rc" == 0 ]] && pass "8b. an older script, one split since, one grown since and a rename pass" || fail "8b" "rc=$rc $out"
put "$D/run/late.sh" 101; save late; put "$D/run/next.sh" 3; save next; ci
[[ "$rc" == 1 && "$out" == *"$D/run/late.sh: 101"* && "$(grep -c 'limit is' <<<"$out")" == 1 ]] \
  && pass "8c. a script over the limit that landed is refused at a later head" || fail "8c" "rc=$rc $out"

[[ "$fails" -eq 0 ]] && echo "PASS: all $(basename "$0") assertions"
exit "$fails"
