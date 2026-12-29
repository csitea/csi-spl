#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_review_fail_rounds (SPL-9993, spec 157 J3.1) counts the FAIL
#   rounds of an issue from the review verdict rows and the briefs. A temp
#   spool root, fixed timestamps, no clock, no hub, no network.
#     1. RED: three FAIL lines over two rounds (a CODE and a TESTS FAIL of one
#        task, one FAIL of a second task of the issue) -> 2, one line a round
#     2. two shas FAILed in one round count once; a rewrite on a new branch
#        (a new task of the same issue) counts on -> 3
#     3. a FAIL its reviewer cleared with a newer PASS of the sha is withdrawn
#        and not counted; another reviewer's PASS clears nothing
#     4. another issue's task is not counted (SPL-99 is no SPL-993); a FAIL of
#        a task no brief names prints its line; an unknown issue -> 0 + why
#     5. a line that is no whole row -> rc 2, nothing counted; a cut line with
#        a whole row of its msg -> counted once; one msg written twice -> once
#     6. a malformed key -> rc 1; no verdicts file -> 0 and why; read only
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
# shellcheck source=../run/spl-review-fail-rounds.func.sh
source "$PROJ_ROOT/src/bash/run/spl-review-fail-rounds.func.sh"

export SPOOL_ROOT="$T/root"; B="$SPOOL_ROOT/dispatch/briefs"; L="$SPOOL_ROOT/dispatch/verdicts.log"
unset REVIEW_ISSUE REVIEW_VERDICTS_LOG REVIEW_BRIEFS_DIR
mkdir -p "$B"
S1=$(printf 'a%.0s' {1..40}); S2=$(printf 'b%.0s' {1..40}); S3=$(printf 'c%.0s' {1..40})
brief() { printf '# brief\nIssue: new\nTask: %s\nIssue: %s\n' "$2" "$3" >"$B/$1.md"; }
brief r1-reviewer dispatch-x-r7 SPL-993
brief r1-tests-reviewer dispatch-x-r7 SPL-993
brief r2-reviewer dispatch-x-r7-r2 SPL-993
brief other dispatch-y-r7 SPL-99
row() { printf 'VERDICT 2026-12-29T10:%s:00Z %s %s %s %s %s %s\n' "$@"; }
run() { out="$(do_spl_review_fail_rounds "$@" 2>&1)"; rc=$?; }

: >"$L"
row 01 m1 dispatch-x-r7 c-1@b FAIL "$S1" header >>"$L"
row 02 m2 dispatch-x-r7 a-2@b FAIL "$S1" read >>"$L"
row 03 m3 dispatch-x-r7-r2 g-3@b FAIL "$S2" header >>"$L"
run SPL-993
[[ $rc -eq 0 && "$(sed -n 1p <<<"$out")" == 2 ]] && pass "1 three FAIL lines over two rounds print 2" || fail "1 want 2, rc 0: rc=$rc $out"
grep -qx "round 1 task=dispatch-x-r7 first=2026-12-29T10:01:00Z fails=2 shas=${S1:0:12} reviewers=c-1@b,a-2@b" <<<"$out" &&
  grep -qx "round 2 task=dispatch-x-r7-r2 first=2026-12-29T10:03:00Z fails=1 shas=${S2:0:12} reviewers=g-3@b" <<<"$out" &&
  pass "1 one line a round, oldest first" || fail "1 round lines: $out"

brief r3-reviewer dispatch-x-rw-r7 SPL-993
row 04 m4 dispatch-x-r7-r2 g-3@b FAIL "$S3" open-w >>"$L"
row 05 m5 dispatch-x-rw-r7 c-4@b FAIL "$S3" header >>"$L"
run SPL-993
[[ "$(sed -n 1p <<<"$out")" == 3 ]] && grep -q "task=dispatch-x-r7-r2 .*fails=2 shas=${S2:0:12},${S3:0:12} " <<<"$out" &&
  pass "2 two shas of one round count once, a rewrite counts on" || fail "2 want 3: $out"

row 06 m6 dispatch-x-rw-r7 c-9@b PASS "$S3" pass >>"$L"
row 07 m7 dispatch-x-rw-r7 c-4@b PASS "$S3" pass >>"$L"
run SPL-993
[[ "$(sed -n 1p <<<"$out")" == 2 ]] && grep -q "^withdrawn: FAIL msg m5 of c-4@b" <<<"$out" && ! grep -q "m4" <<<"$out" &&
  pass "3 a FAIL cleared by its reviewer's newer PASS is withdrawn" || fail "3 want 2 + withdrawn m5: $out"

row 08 m8 dispatch-y-r7 c-5@b FAIL "$S1" header >>"$L"
row 09 m9 dispatch-z-r7 c-6@b FAIL "$S1" header >>"$L"
run SPL-993
[[ "$(sed -n 1p <<<"$out")" == 2 ]] && grep -q "^FAIL msg m9 of c-6@b on ${S1:0:12}: task dispatch-z-r7 is in no brief" <<<"$out" &&
  pass "4 another issue's task not counted, an unmapped FAIL named" || fail "4: $out"
run SPL-99
[[ "$(sed -n 1p <<<"$out")" == 1 ]] && grep -q "round 1 task=dispatch-y-r7 " <<<"$out" && pass "4 SPL-99 counts its own round only" || fail "4 SPL-99: $out"
: >"$T/l2"; row 01 m1 dispatch-x-r7 c-1@b FAIL "$S1" header >>"$T/l2"
REVIEW_VERDICTS_LOG="$T/l2" run SPL-4242
[[ $rc -eq 0 && "$out" == $'0\nno FAIL round of SPL-4242: no FAIL row of a task its briefs name' ]] && pass "4 an unknown issue -> 0 and why" || fail "4 unknown: rc=$rc $out"

cp "$L" "$T/l3"; printf 'VERDICT 2026-12-29T10:10:00Z m10 dispatch-x-r7 c-1@b FA\n' >>"$T/l3"
REVIEW_VERDICTS_LOG="$T/l3" run SPL-993
[[ $rc -eq 2 && "$out" == *"cannot read line 10"* && "$out" != 2* ]] && pass "5 a line that is no whole row -> rc 2, no count" || fail "5 cut: rc=$rc $out"
row 11 m10 dispatch-x-r7 c-1@b FAIL "$S2" header >>"$T/l3"; row 12 m10 dispatch-x-r7 c-1@b FAIL "$S2" header >>"$T/l3"
REVIEW_VERDICTS_LOG="$T/l3" run SPL-993
[[ $rc -eq 0 && "$(sed -n 1p <<<"$out")" == 2 ]] && grep -q "task=dispatch-x-r7 .*fails=3 " <<<"$out" &&
  pass "5 a cut line with its whole row and a row written twice count once" || fail "5 whole: rc=$rc $out"

sum="$(md5sum "$L" "$B"/*.md)"
run 'SPL 9'
[[ $rc -eq 1 ]] && pass "6 a malformed key -> rc 1" || fail "6 key: rc=$rc"
REVIEW_ISSUE=SPL-993 REVIEW_VERDICTS_LOG="$T/none" run
[[ $rc -eq 0 && "$out" == 0$'\n'"no FAIL round of SPL-993 counted: no review verdicts at $T/none" ]] && pass "6 no verdicts file -> 0 and why" || fail "6 none: rc=$rc $out"
[[ "$(md5sum "$L" "$B"/*.md)" == "$sum" ]] && pass "6 reads only" || fail "6 a file changed"

if [[ "$fails" -eq 0 ]]; then echo "ALL PASS: spl-review-fail-rounds"; exit 0; fi
echo "FAILED: $fails"; exit 1
