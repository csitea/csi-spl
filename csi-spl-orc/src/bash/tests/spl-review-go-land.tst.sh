#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_review_go (csi-spl-orc/src/bash/run/spl-review-go.func.sh,
#          spec 157 Rule 1, row B4, SPL-4101) sends GO <sha> to the author
#          only for a verified cross-vendor review PASS. This part: the
#          docs-only and revert land requests, the post-land review, the GO of a
#          split review and the VERDICT rows the land queue reads.
#          The sandbox and the helpers are in spl-review-go.inc.sh (SPL-9478:
#          one 4000-line file, now parts that run side by side; a case keeps
#          its number). It runs for real, so a change of these picks this part
#          too: do_spl_review_line_check,
#          spl-review-verdict, test-lib.inc.sh.
#    43. a docs-only land request (SPL-6924, rounds-rulebook 2.7.3; owner
#        HUM-10, t1 d14b7820, poll c31f5a38): GREEN `docs-only: c-222@boxa
#        <sha> review/<slug>` from its author on a sha touching only *.md and
#        csi-spl-doc/ -> GO with no PASS, a POSTLAND row due 1 h later with
#        n=1, no note to the holder yet, no PASS row; the same message again -> nothing;
#        the post-land R7 PASS on it -> the PASS row, no second GO; its FAIL
#        -> the hold says revert; RED CONTROLS a sha that also touches a .sh,
#        a .go or a .vue -> rc 13; a .sh under csi-spl-doc/, a symlink .md
#        -> rc 13; a feat( subject -> rc 15 (R7 c-032 W1, W2, N5); a v1.0 / signs subject or a diff adding a
#        v1.0 line -> rc 14; a line with no branch -> rc 1; a line from
#        another agent than the one it names -> not read; controls: a v1.1
#        line and a `design` subject -> GO; the dry run -> PLAN GO only;
#        SPL-6947: RED CONTROLS `docs(SPL-1): ` (no area) -> rc 15 (c-032
#        N2); a sha that is no commit here -> rc 16, not 13 (c-006 N4); a
#        v2.0 subject, a diff adding a v2.0 line, or a Status line saying
#        Accepted / APPROVED / decided / Adopted / signed -> rc 14 (c-006 N1);
#        controls: `Status: Draft v0.3` and an `accepted` that is no Status
#        line -> GO
#    44. the post-land R7 seat reviews what landed on master (SPL-6947,
#        c-006 N2): a two-commit docs-only GO (POSTLAND n=2); a cron tick
#        before the land, or with one of the two rebased onto master -> no
#        LANDED row, no note; both rebased onto master with a code lane's
#        commit between them -> one `LANDED ... <m1>,<m2>` row and one note
#        to the holder naming those two master commits, never the code
#        lane's (R7 c-134 N5), the next tick -> none again; the seat's PASS
#        on <m2> (the review branch still at the review sha) -> the PASS
#        row, no second GO (RED CONTROL: without the LANDED row it is
#        refused rc 5)
#    45. the post-land seat when the patch-id moved or nothing matched
#        (SPL-6947, R7 c-134 W1, N3, N4, N6, N8): a docs-only GO of an
#        empty commit plus a line edit (n=2); a tick before its due -> no
#        row, no note; after its due with a failing send -> no row, the
#        next run tries again (N3); after its due -> one `UNMATCHED` row
#        and one note to place the seat by hand, the next tick -> none
#        again; both land rebased under another lane's edit 2 lines up
#        (the patch-id changes, RED CONTROL in the test) -> matched by
#        subject and files, one LANDED row, its note due by the land + 1 h
#        (N4), a send rc 5 counts as delivered; a POSTLAND row older than
#        24 h -> no row, no note
#    46. the post-land verdict is due by the land + 1 h (SPL-7012): a
#        LANDED row with no verdict -> before its due no note; past it a
#        failed send writes no row; the dry run prints PLAN OVERDUE; then
#        one `OVERDUE` row and one note to the holder naming the newest
#        master sha, two later ticks -> none again (raised once); a PASS on
#        the newest or the review sha, or a FAIL hold naming POSTLAND, in
#        time -> nothing; RED CONTROLS a PASS for another author or another
#        sha, an rc 1 hold naming no POSTLAND, an rc 3 hold -> raised; a
#        LANDED row older than 24 h -> nothing
#    47. REVIEW_GO_REPORT=postland (SPL-7012): one ROW per LANDED row of the
#        last 7 days and the POSTLAND-WEEK line (in_time / late / none /
#        open / fail), an 8-day-old land not counted, a stale lease is no
#        bar, nothing sent; RED CONTROL an unknown mode -> rc 1; an empty
#        log -> all 0
#    48. the R7 notes of SPL-7012 (SPL-7020): N3 a LANDED row whose OVERDUE
#        sends all failed leaves the 24 h window -> one WARN and one
#        `UNRAISED` row, the dry run writes none, a later tick none again;
#        RED CONTROLS an OVERDUE row or a verdict -> no UNRAISED; N4 an rc 1
#        line naming POSTLAND whose action is not `refused` -> no verdict;
#        N2 a FAIL hold binds by sha12 to its one land: the other author's
#        land is still raised
#    54. a revert land request (spec 206 F5, row R08, SPL-8186): GREEN
#        `revert: c-222@boxa <sha> revert/<end12> <last green>..<end>` from
#        its author, the sha ONE commit on the range end (on origin/master)
#        with the tree of <range start>^ -> GO with no PASS, POSTLAND due 1 h
#        later (n=1), the same message again -> nothing, the dry run -> PLAN
#        GO only; RED CONTROLS (each GO with the purity check planted to 0,
#        control h) rc 17: a revert that also adds a line, a second commit
#        under a byte-equal tip (a linear one and a merge whose first parent
#        is the range end, and one whose second parent is in the range), a
#        parent that is not the range end, a range not on origin/master, a
#        range end that a later commit on master left behind, a range with a
#        merge; rc 18: a range touching csi-spl-rdb/, csi-spl-cnf/ or a .tf,
#        one renaming a migration out of csi-spl-rdb/, one adding a .TF
#        (upper case); rc 4: a range commit message
#        naming DRY_RUN=0 (even with an Owner-go: line); rc 1: no range;
#        a line from another agent than its author -> not read
#    55. review depth by file type (spec 206 F12, SPL-8334; run() pins
#        REVIEW_DEPTH_DOCS=full, today's rule, for cases 1-54): a docs-only
#        request of an author on box boxb, no brief here: RED CONTROL full
#        -> rc 7 at once (today); short -> waits for the review-verified
#        note, then GO + POSTLAND on the brief c-001@boxb carries; the
#        carried brief naming ENV=prd -> rc 4; a note from c-513@boxb (not
#        role seat 1) -> waits, then rc 7. The LANDED note: short and only
#        non-spec *.md landed -> a SHORT docs check seat (diff only, no
#        test, under 5 min); short and a csi-spl-doc/specs/ file landed ->
#        the cross-vendor R7 seat; short and a landed code file (a code
#        revert, SPL-8186), docs plus code, a non-ASCII spec path, a *.md
#        symlink or an unreadable sha -> the R7 seat (R7 c-272 W1, N1);
#        full -> the note byte-identical to today's; the cnf key docs_only short / full / missing via
#        REVIEW_DEPTH_CNF
#    63. a split R7 GOes on BOTH halves' PASS (SPL-8929; SPL-8868's CODE
#        PASS sent the GO and queued its lander alone): RED CONTROL CODE
#        PASS + no TESTS line -> rc 10, no GO, no lander, one INFO naming
#        the TESTS half; TESTS PASS + no CODE line -> rc 10; both PASS ->
#        the one GO and one lander; one FAIL -> no GO; control: an unsplit
#        brief GOes on its one PASS as before; SPL-9450: a FAIL of either
#        seat stands in both orders, only that seat's newer PASS clears it
#    71. SPL-9450: the VERDICT rows the land queue reads (case 63 has the
#        two-seat orders). RED CONTROLS a PASS review-go refuses (unplaced,
#        same vendor, the line check, an owner-go scope) writes no row and the
#        FAIL before it stands; an older PASS verified late or read again
#        after a newer FAIL does not clear it; a FAIL whose row cannot be
#        written is not logged as seen, the next tick writes it
#   REVIEW_GO_FUNC points the test at another copy of the action: the red
#   controls run it against a mutant (see the commit that added this file).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=spl-review-go.inc.sh
source "$TEST_DIR/spl-review-go.inc.sh"

# --- 43. a docs-only land request: GO without PASS, R7 after the land (SPL-6924) ---------------------------
BASE43=$("${G[@]}" -C "$T/repo" rev-parse "$SHA^")
"${G[@]}" clone -q "$T/origin.git" "$T/repo2" 2>/dev/null
# dcommit <branch> <subject> <path=line>...: one commit on the base in a second
# clone, pushed to origin as <branch> (review-go fetches it); prints its sha
dcommit() {
  local b="$1" m="$2" kv
  shift 2
  "${G[@]}" -C "$T/repo2" checkout -q --detach "$BASE43"
  for kv in "$@"; do
    mkdir -p "$(dirname "$T/repo2/${kv%%=*}")" && printf '%s\n' "${kv#*=}" >"$T/repo2/${kv%%=*}"
    "${G[@]}" -C "$T/repo2" add "${kv%%=*}"
  done
  "${G[@]}" -C "$T/repo2" commit -qm "$m" && "${G[@]}" -C "$T/repo2" push -q origin "HEAD:refs/heads/$b"
  "${G[@]}" -C "$T/repo2" rev-parse HEAD
}
D43=$(dcommit review/c222-docs "docs(orc, SPL-1): the runbook says why" csi-spl-doc/doc/md/x.md="a fix" README.md="b fix")
# dmsg <id> <sha> <branch> [from] [line]: the author's docs-only request; prints its path
dmsg() { msg 20261028T115900Z "${4:-c-222@boxa}" "${5:-docs-only: c-222@boxa $2 $3}" "$1"; }
reset
f=$(dmsg 43000000-0000-4000-8000-000000000001 "$D43" review/c222-docs)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 ]] && ! grep -q '^PASS ' "$LOG" &&
  grep -qF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $D43 (docs-only" "$T/s/sent.log" &&
  grep -qxE "POSTLAND 20[0-9-]+T[0-9:]+Z 43000000-0000-4000-8000-000000000001 $TASK c-222 $D43 due=2026-10-28T13:00:00Z n=1" "$LOG" &&
  [[ $(holds) == 0 ]]; then
  pass "43. GREEN: a docs-only sha -> GO without PASS, POSTLAND due 1 h later (n=1), the seat placed after the land (case 44)"
else fail "43. docs-only GO rc=$rc sent=$(cat "$T/s/sent.log") log=$(cat "$LOG" 2>/dev/null) out=$(tail -4 "$T/out")"; fi
run; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 && $(count "$LOG") == 1 ]] && pass "43. the cron tick reads the request once: no second GO" ||
  fail "43. resent rc=$rc gos=$(gos) log=$(cat "$LOG")"
rbrief g-111 "c-222@boxa (claude), SPL-1" "${D43:0:12}"
sed -i 's#review/c002-x#review/c222-docs#' "$S/g-111/lifetime/brief.md"
SHA0=$SHA SHA=$D43
f=$(msg 20261028T115930Z g-111@boxa "$(line g-111 grok PASS)" 43000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 ]] && grep -qE "^PASS [^ ]+ 43000000-0000-4000-8000-000000000002 $TASK c-222 g-111 $D43$" "$LOG" &&
  grep -q 'no second GO' "$T/out"; then
  pass "43. the post-land R7 PASS -> the PASS row (accepted-close reads it), no second GO"
else fail "43. post-land PASS rc=$rc gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"; fi
f=$(msg 20261028T115940Z g-111@boxa "$(line g-111 grok FAIL)" 43000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 1 )) && grep -qE "review-go 43000000-0000-4000-8000-000000000003 action=refused rc=1 .*POSTLAND\): revert it" "$LOG" &&
  pass "43. the post-land R7 FAIL -> held, the note says revert (the weekly count greps it)" ||
  fail "43. post-land FAIL rc=$rc log=$(cat "$LOG")"
SHA=$SHA0
n=2
for ext in sh go vue; do
  n=$((n + 1))
  d=$(dcommit "review/c222-code-$ext" "docs(orc, SPL-1): text" csi-spl-doc/doc/md/x.md="a" "csi-spl-orc/x.$ext"="b")
  reset; f=$(dmsg "43000000-0000-4000-8000-00000000001$n" "$d" "review/c222-code-$ext")
  run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a docs-only request on a sha that also touches a .$ext needs its PASS" $? 13 "outside \*.md and csi-spl-doc/"
done
d=$(dcommit review/c222-doc-sh "docs(orc, SPL-1): text" csi-spl-doc/doc/md/x.md="a" csi-spl-doc/src/bash/tests/x.tst.sh="b")
reset; f=$(dmsg 43000000-0000-4000-8000-000000000016 "$d" review/c222-doc-sh)
run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a .sh under csi-spl-doc/ needs its PASS (R7 c-032 W1)" $? 13 "touches csi-spl-doc/src/bash/tests/x.tst.sh (mode"
"${G[@]}" -C "$T/repo2" checkout -q --detach "$BASE43"
ln -s ../csi-spl-orc/x.sh "$T/repo2/link.md" && "${G[@]}" -C "$T/repo2" add link.md
"${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-1): a link" && "${G[@]}" -C "$T/repo2" push -q origin HEAD:refs/heads/review/c222-link
d=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
reset; f=$(dmsg 43000000-0000-4000-8000-000000000017 "$d" review/c222-link)
run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a symlink named .md needs its PASS (R7 c-032 N5)" $? 13 "touches link.md (mode 000000 -> 120000)"
d=$(dcommit review/c222-feat "feat(orc, SPL-1): text" csi-spl-doc/doc/md/x.md="a")
reset; f=$(dmsg 43000000-0000-4000-8000-000000000018 "$d" review/c222-feat)
run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a feat( subject on a docs-only sha needs its PASS (R7 c-032 W2)" $? 15 "no docs(<area>, SPL-<n>): feat(orc, SPL-1): text"
d=$(dcommit review/c222-sign "docs(s1, SPL-1): spec 1 v1.0, signed by the panel" csi-spl-doc/specs/1/spec.md="text")
reset; f=$(dmsg 43000000-0000-4000-8000-000000000021 "$d" review/c222-sign)
run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a v1.0 / signed subject (a sign-off) needs its PASS" $? 14 "is a sign-off (a commit subject signs"
d=$(dcommit review/c222-sign2 "docs(s1, SPL-1): status" csi-spl-doc/specs/1/spec.md="**Status**: v1.0 (panel fold)")
reset; f=$(dmsg 43000000-0000-4000-8000-000000000022 "$d" review/c222-sign2)
run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a diff adding a v1.0 line (a sign-off) needs its PASS" $? 14 "adds 1 sign-off line(s)"
d=$(dcommit review/c222-v11 "docs(s1, SPL-1): the design note" csi-spl-doc/specs/1/spec.md="**Status**: v1.1 (one fix)")
reset; f=$(dmsg 43000000-0000-4000-8000-000000000023 "$d" review/c222-v11)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && pass "43. control: a v1.1 line under a 'design' subject is no sign-off -> GO" || fail "43. v1.1 rc=$rc out=$(tail -3 "$T/out")"
reset; f=$(dmsg 43000000-0000-4000-8000-000000000031 "$D43" "" c-222@boxa "docs-only: c-222@boxa $D43")
run REVIEW_GO_MSG="$f"; refused "43. a docs-only line with no review/ branch is refused" $? 1 "not a docs-only line"
reset; f=$(dmsg 43000000-0000-4000-8000-000000000032 "$D43" review/c222-docs g-111@boxa)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 1 )) && [[ $(gos) == 0 && ! -s "$LOG" ]] && pass "43. a docs-only line sent by another agent than its author is not read" ||
  fail "43. foreign sender rc=$rc gos=$(gos) log=$(cat "$LOG")"
reset; f=$(dmsg 43000000-0000-4000-8000-000000000033 "$D43" review/c222-docs)
run REVIEW_GO_MSG="$f" DRY_RUN=1; rc=$?
(( rc == 0 )) && [[ $(gos) == 0 && ! -s "$LOG" ]] && grep -q "PLAN GO $D43 to c-222@boxa .*docs-only" "$T/out" &&
  pass "43. the dry run prints PLAN GO, sends and logs nothing" || fail "43. dry rc=$rc out=$(tail -3 "$T/out")"
# SPL-6947: an area before the key (c-032 N2), no commit is its own rc (c-006 N4)
d=$(dcommit review/c222-noarea "docs(SPL-1): text" csi-spl-doc/doc/md/x.md="a")
reset; f=$(dmsg 43000000-0000-4000-8000-000000000041 "$d" review/c222-noarea)
run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: docs(SPL-1): names no area, needs its PASS (c-032 N2)" $? 15 "no docs(<area>, SPL-<n>): docs(SPL-1): text"
reset; f=$(dmsg 43000000-0000-4000-8000-000000000042 "$(printf 'e%.0s' {1..40})" review/c222-docs)
run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a sha that is no commit here is rc 16, not the path refusal rc 13 (c-006 N4)" $? 16 "is no commit here"
# SPL-6947: the sign-off forms of the spec folders (c-006 N1), one row each
n=50
for kv in "v2.0 subject|docs(s1, SPL-1): spec 1 v2.0 for the panel|**Status**: v1.9 (draft)" \
  "v2.0 line|docs(s1, SPL-1): status|**Status**: v2.0 (panel fold)" \
  "Status Accepted|docs(s1, SPL-1): status|Version: v0.8. Status: **Accepted** (R7 PASS)" \
  "Status APPROVED|docs(s1, SPL-1): status|Status: **Q1..Q4 APPROVED by the owner**" \
  "Status decided|docs(s1, SPL-1): status|Status: **decided** (section 8)" \
  "Status Adopted|docs(s1, SPL-1): status|**Status:** Adopted" \
  "Status signed|docs(s1, SPL-1): status|Status: **v0.9, signed** by all four seats" \
  "Status v0.1 signed|docs(s1, SPL-1): status|Status: v0.1 signed" \
  "a v1.1 re-sign in parentheses (spec 118, R7 c-134 round 3 W1)|docs(s118, SPL-1): status|**Status**: v1.1 (panel consensus of four seats; signed, section 11.4; v1.1 folds the owner's answer to Q1..Q10)"; do
  IFS='|' read -r form subj text <<<"$kv"
  n=$((n + 1))
  d=$(dcommit "review/c222-so$n" "$subj" csi-spl-doc/specs/1/spec.md="$text")
  reset; f=$(dmsg "43000000-0000-4000-8000-0000000000$n" "$d" "review/c222-so$n")
  run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a sign-off ($form) needs its PASS (c-006 N1)" $? 14 "is a sign-off"
done
# R7 c-134 N1, N2: a sign-off word past the Status value, after `not`, in a
# prose `status:`, and a v10.0.3 / v1.0.2 release are no sign-off
for kv in "Status Draft v0.3|**Status**: **Draft v0.3** (section 2)" "accepted outside a Status line|The panel accepted the fold of section 2." \
  "a closed Status, signed later in the line|**Status: closed 2026-11-30**: the plan v0.2 was signed by the panel" \
  "a Status not signed|Status: **v1.1-draft plan, not built, not signed.**" \
  "a lane status in prose|The lane status: not yet accepted by the holder." \
  "a v10.0.3 release|- v10.0.3: the footer shows the version" \
  "a v1.0.2 release|- v1.0.2: the footer shows the version"; do
  IFS='|' read -r form text <<<"$kv"
  n=$((n + 1))
  d=$(dcommit "review/c222-so$n" "docs(s1, SPL-1): text" csi-spl-doc/specs/1/spec.md="$text")
  reset; f=$(dmsg "43000000-0000-4000-8000-0000000000$n" "$d" "review/c222-so$n")
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 )) && [[ $(gos) == 1 ]] && pass "43. control: $form is no sign-off -> GO" || fail "43. $form rc=$rc out=$(tail -3 "$T/out")"
done

# --- 44. the post-land R7 seat reviews what landed on master (SPL-6947) -------------------------------------
"${G[@]}" -C "$T/repo2" checkout -q --detach "$BASE43"
printf 'one\n' >"$T/repo2/one.md" && "${G[@]}" -C "$T/repo2" add one.md && "${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-1): one"
P1=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
printf 'two\n' >"$T/repo2/two.md" && "${G[@]}" -C "$T/repo2" add two.md && "${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-1): two"
D44=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" push -q origin HEAD:refs/heads/review/c222-two
landed() { count "$LOG" "^LANDED "; }
reset
f=$(dmsg 44000000-0000-4000-8000-000000000001 "$D44" review/c222-two)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && grep -qE "^POSTLAND .* $D44 due=[^ ]+ n=2$" "$LOG" &&
  pass "44. a two-commit docs-only GO logs POSTLAND n=2" || fail "44. GO rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
run; rc=$?
(( rc == 0 )) && [[ $(landed) == 0 && $(holds) == 0 ]] && pass "44. a tick before the land: no LANDED row, no note" ||
  fail "44. before land rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log")"
# the land: master moves on, then the author rebases the two commits onto it
"${G[@]}" -C "$T/repo2" fetch -q origin master && "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
printf 'other\n' >"$T/repo2/other.txt" && "${G[@]}" -C "$T/repo2" add other.txt && "${G[@]}" -C "$T/repo2" commit -qm "fix(x, SPL-2): other lane"
"${G[@]}" -C "$T/repo2" cherry-pick "$P1" >/dev/null && "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
M1=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
run; rc=$?
(( rc == 0 )) && [[ $(landed) == 0 && $(holds) == 0 ]] && pass "44. one of the two commits on master: no LANDED row, no note" ||
  fail "44. half land rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log")"
# a code lane lands between the two (the push-every-commit rule): the note never names it (R7 c-134 N5)
printf 'code\n' >"$T/repo2/code.sh" && "${G[@]}" -C "$T/repo2" add code.sh && "${G[@]}" -C "$T/repo2" commit -qm "fix(x, SPL-3): code lane"
MX=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" cherry-pick "$D44" >/dev/null && "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
M2=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
run; rc=$?
if (( rc == 0 )) && grep -qxE "LANDED [^ ]+ 44000000-0000-4000-8000-000000000001 $TASK c-222 $D44 $M1,$M2" "$LOG" &&
  [[ $(holds) == 1 ]] && grep -qF "landed on master as $M1,$M2 (oldest first). Place a cross-vendor R7 seat on those master commit(s), its R7 line on $M2, by 2026-10-28T13:00:00Z" "$T/s/sent.log" &&
  ! grep -q "$MX" "$T/s/sent.log" "$LOG" && ! grep -qF "Skip this if" "$T/s/sent.log"; then
  pass "44. both on master: one LANDED row and one note naming the two master commits $M1,$M2, not the code lane's between them (N5) nor the review sha"
else fail "44. land rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"; fi
run; rc=$?
(( rc == 0 )) && [[ $(landed) == 1 && $(holds) == 1 ]] && pass "44. the next tick: no second LANDED row or note" ||
  fail "44. second tick rc=$rc log=$(cat "$LOG")"
run DRY_RUN=1 RUN_PRE="sed -i '/^LANDED /d' '$LOG'"; rc=$?
(( rc == 0 )) && grep -qF "PLAN LANDED msg 44000000-0000-4000-8000-000000000001 (c-222 ${D44:0:12}) $M1,$M2: the holder is told it landed on master as $M1,$M2 (oldest first)" "$T/out" &&
  [[ $(holds) == 1 ]] && pass "44. the dry run prints PLAN LANDED, sends nothing" || fail "44. dry rc=$rc out=$(tail -3 "$T/out")"
rbrief g-111 "c-222@boxa (claude), SPL-1" "${M2:0:12}"
sed -i 's#review/c002-x#review/c222-two#' "$S/g-111/lifetime/brief.md"
SHA0=$SHA SHA=$M2
: >"$T/s/sent.log"
f=$(msg 20261028T115945Z g-111@boxa "$(line g-111 grok PASS)" 44000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; refused "44. RED CONTROL: the PASS on the master sha with no LANDED row (the review branch is elsewhere)" $? 5 "not the reviewed ${M2:0:12}"
printf 'LANDED 2026-10-28T12:30:00Z 44000000-0000-4000-8000-000000000001 %s c-222 %s %s,%s\n' "$TASK" "$D44" "$M1" "$M2" >>"$LOG"
: >"$T/s/sent.log"
f=$(msg 20261028T115950Z g-111@boxa "$(line g-111 grok PASS)" 44000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 0 ]] && grep -qE "^PASS [^ ]+ 44000000-0000-4000-8000-000000000002 $TASK c-222 g-111 $M2$" "$LOG" &&
  grep -q 'no second GO' "$T/out"; then
  pass "44. the post-land R7 PASS on the landed master sha -> the PASS row, no second GO"
else fail "44. post-land PASS on master rc=$rc gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"; fi
SHA=$SHA0

# --- 45. the post-land seat when the patch-id moved or nothing matched (SPL-6947, R7 c-134 W1, N3, N4, N6, N8) ---
"${G[@]}" -C "$T/repo2" fetch -q origin master && "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
printf 'l1\nl2\nl3\nl4\nl5\n' >"$T/repo2/five.md" && "${G[@]}" -C "$T/repo2" add five.md &&
  "${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-2): five" && "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
B45=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" commit -q --allow-empty -m "docs(orc, SPL-1): an empty note"
P45=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
sed -i 's/^l4$/l4 fixed/' "$T/repo2/five.md" && "${G[@]}" -C "$T/repo2" commit -qam "docs(orc, SPL-1): line 4"
D45=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" push -q origin HEAD:refs/heads/review/c222-five
unmatched() { count "$LOG" "^UNMATCHED "; }
reset
f=$(dmsg 45000000-0000-4000-8000-000000000001 "$D45" review/c222-five)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && grep -qE "^POSTLAND .* $D45 due=2026-10-28T13:00:00Z n=2$" "$LOG" &&
  pass "45. an empty commit plus a line edit: docs-only GO, POSTLAND n=2 due 13:00Z" || fail "45. GO rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
run; rc=$?
(( rc == 0 )) && [[ $(landed) == 0 && $(unmatched) == 0 && $(holds) == 0 ]] && pass "45. a tick before its due: no row, no note" ||
  fail "45. before due rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log")"
run REVIEW_GO_NOW=2026-10-28T13:30:00Z SEND_RC=1; rc=$?
(( rc == 0 )) && [[ $(unmatched) == 0 ]] && grep -qE "POSTLAND UNMATCHED note to c-002(@boxa)? failed \(rc 1\); the next run tries again" "$T/out" &&
  pass "45. past its due, the send fails: no UNMATCHED row, the next run tries again (N3)" ||
  fail "45. failed send rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
: >"$T/s/sent.log"
run REVIEW_GO_NOW=2026-10-28T13:30:00Z; rc=$?
if (( rc == 0 )) && grep -qxE "UNMATCHED [^ ]+ 45000000-0000-4000-8000-000000000001 $TASK c-222 $D45 -" "$LOG" && [[ $(holds) == 1 ]] &&
  grep -qF "is not found on master by its due 2026-10-28T13:00:00Z" "$T/s/sent.log"; then
  pass "45. not on master past its due: one UNMATCHED row, the holder told once to place the seat by hand (W1)"
else fail "45. unmatched rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"; fi
run REVIEW_GO_NOW=2026-10-28T13:40:00Z; rc=$?
(( rc == 0 )) && [[ $(unmatched) == 1 && $(holds) == 1 ]] && pass "45. the next tick: no second UNMATCHED row or note" ||
  fail "45. second unmatched tick rc=$rc log=$(cat "$LOG")"
# the land: another lane edits line 2 first, a context line of line 4's hunk, then both are rebased onto it
"${G[@]}" -C "$T/repo2" checkout -q --detach "$B45"
sed -i 's/^l2$/l2 other lane/' "$T/repo2/five.md" && "${G[@]}" -C "$T/repo2" commit -qam "docs(x, SPL-3): other lane, line 2"
"${G[@]}" -C "$T/repo2" cherry-pick --allow-empty "$P45" >/dev/null && M45A=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" cherry-pick "$D45" >/dev/null && M45B=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" push -q origin HEAD:master
pid() { "${G[@]}" -C "$T/repo2" show "$1" | git patch-id --stable | cut -d' ' -f1; }
[[ -n "$(pid "$D45")" && "$(pid "$D45")" != "$(pid "$M45B")" ]] &&
  pass "45. RED CONTROL: the rebased line 4 commit has another patch-id than the reviewed one" ||
  fail "45. the patch-id did not move: $(pid "$D45") $(pid "$M45B")"
: >"$T/s/sent.log"
run REVIEW_GO_NOW=2026-10-28T14:00:00Z SEND_RC=5; rc=$?
if (( rc == 0 )) && grep -qxE "LANDED [^ ]+ 45000000-0000-4000-8000-000000000001 $TASK c-222 $D45 $M45A,$M45B" "$LOG" && [[ $(holds) == 1 ]] &&
  grep -qF "landed on master as $M45A,$M45B (oldest first). Place a cross-vendor R7 seat on those master commit(s), its R7 line on $M45B, by 2026-10-28T15:00:00Z" "$T/s/sent.log" &&
  grep -qF "Skip this if you placed that seat by hand after the UNMATCHED note." "$T/s/sent.log"; then
  pass "45. landed with a moved patch-id and an empty commit: matched by subject and files, one LANDED row, due by the land + 1 h, the note says skip it after a by-hand seat (W1, N4, N6, round 3 N1)"
else fail "45. moved patch-id rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"; fi
printf 'POSTLAND 2026-10-27T13:59:00Z 45000000-0000-4000-8000-000000000009 %s c-222 %s due=2026-10-27T14:59:00Z n=1\n' "$TASK" "$D45" >>"$LOG"
: >"$T/s/sent.log"
run REVIEW_GO_NOW=2026-10-28T14:00:00Z; rc=$?
(( rc == 0 )) && [[ $(holds) == 0 ]] && ! grep -qE "^(LANDED|UNMATCHED) .* 45000000-0000-4000-8000-000000000009 " "$LOG" &&
  pass "45. a POSTLAND row older than 24 h: no row, no note (N8)" || fail "45. old row rc=$rc log=$(cat "$LOG")"

lmatch() { bash -c 'source "$0" && _spl_review_go_landed_match "$@"' "$FUNC" "$@"; }
# R7 c-134 round 3 N3: a review branch that merged a newer master commit;
# only its first-parent commits are the lane's, so nothing matches yet
"${G[@]}" -C "$T/repo2" fetch -q origin master && "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
printf 'n3\n' >"$T/repo2/n3.md" && "${G[@]}" -C "$T/repo2" add n3.md && "${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-1): n3"
D45M=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
printf 'o\n' >"$T/repo2/o.md" && "${G[@]}" -C "$T/repo2" add o.md &&
  GIT_COMMITTER_DATE="2099-01-01T00:00:00Z" "${G[@]}" -C "$T/repo2" commit -qm "fix(orc, SPL-2): other lane, newest by date" &&
  "${G[@]}" -C "$T/repo2" push -q origin HEAD:master && "${G[@]}" -C "$T/repo2" fetch -q origin master
"${G[@]}" -C "$T/repo2" checkout -q --detach "$D45M" && "${G[@]}" -C "$T/repo2" merge -q --no-edit origin/master >/dev/null
M45M=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
got=$(lmatch "$T/repo2" "$M45M" 1); rc=$?
(( rc == 1 )) && [[ -z "$got" ]] && pass "45. a review branch that merged master: the merged-in commit is not the lane's, no match (round 3 N3)" ||
  fail "45. merged master rc=$rc got=$got"
# round 3 N2: the master side is read once per run into the cache, then reused
C45="$T/landed.cache"; : >"$C45"
got=$(lmatch "$T/repo2" "$M45B" 1 "$C45"); rc=$?
(( rc == 0 )) && [[ "$got" == "$M45B" && -s "$C45" ]] && pass "45. the first row reads master and fills the cache (round 3 N2)" ||
  fail "45. cache fill rc=$rc got=$got"
printf '[[], {}]' >"$C45"
got=$(lmatch "$T/repo2" "$M45B" 1 "$C45"); rc=$?
(( rc == 1 )) && pass "45. RED CONTROL: the next row reads the cache, not master (an empty cache matches nothing)" ||
  fail "45. cache not read rc=$rc got=$got"

# --- 46. the post-land verdict is due by the land + 1 h: the holder is told once (SPL-7012) -------------------
D46=$(printf '46%038d' 1) M46=$(printf 'e6%038d' 1) X46=$(printf '46%038d' 9)
overdue() { count "$LOG" "^OVERDUE "; }
# land46: a POSTLAND and its LANDED row at 12:30Z (its verdict due 13:30Z), the newest master sha M46
land46() {
  printf 'POSTLAND 2026-10-28T12:00:00Z 46000000-0000-4000-8000-000000000001 %s c-222 %s due=2026-10-28T13:00:00Z n=1\n' "$TASK" "$D46" >>"$LOG"
  printf 'LANDED 2026-10-28T12:30:00Z 46000000-0000-4000-8000-000000000001 %s c-222 %s %s\n' "$TASK" "$D46" "$M46" >>"$LOG"
}
reset; land46
run REVIEW_GO_NOW=2026-10-28T13:29:00Z; rc=$?
(( rc == 0 )) && [[ $(overdue) == 0 && $(holds) == 0 ]] && pass "46. no verdict, before its due (13:30Z): no OVERDUE row, no note" ||
  fail "46. before due rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log")"
run REVIEW_GO_NOW=2026-10-28T13:31:00Z SEND_RC=1; rc=$?
(( rc == 0 )) && [[ $(overdue) == 0 ]] && grep -qE "POSTLAND OVERDUE note to c-002(@boxa)? failed \(rc 1\); the next run tries again" "$T/out" &&
  pass "46. past its due, the send fails: no OVERDUE row, the next run tries again" || fail "46. failed send rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
: >"$T/s/sent.log"
run REVIEW_GO_NOW=2026-10-28T13:31:00Z DRY_RUN=1; rc=$?
(( rc == 0 )) && [[ $(overdue) == 0 && $(holds) == 0 ]] && grep -qF "PLAN OVERDUE msg 46000000-0000-4000-8000-000000000001 (c-222 ${D46:0:12}) $M46: the holder is told it has no post-land R7 verdict by its due 2026-10-28T13:30:00Z (the land + 1 h)" "$T/out" &&
  pass "46. the dry run prints PLAN OVERDUE, sends and writes nothing" || fail "46. dry rc=$rc out=$(tail -3 "$T/out")"
run REVIEW_GO_NOW=2026-10-28T13:31:00Z; rc=$?
if (( rc == 0 )) && grep -qxE "OVERDUE [^ ]+ 46000000-0000-4000-8000-000000000001 $TASK c-222 $D46 $M46" "$LOG" && [[ $(holds) == 1 ]] &&
  grep -qF "REVIEW-GO POSTLAND OVERDUE (rounds-rulebook 2.7.3, SPL-6924): docs-only msg 46000000-0000-4000-8000-000000000001 on task $TASK: c-222's ${D46:0:12} has no post-land R7 verdict by its due 2026-10-28T13:30:00Z (the land + 1 h). Place or chase the cross-vendor R7 seat on $M46 now" "$T/s/sent.log"; then
  pass "46. no verdict past its due: one OVERDUE row, the holder told once to place or chase the seat on the newest master sha"
else fail "46. overdue rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"; fi
run REVIEW_GO_NOW=2026-10-28T13:45:00Z; rc=$?
run REVIEW_GO_NOW=2026-10-28T14:30:00Z; rc2=$?
(( rc == 0 && rc2 == 0 )) && [[ $(overdue) == 1 && $(holds) == 1 ]] && pass "46. two later ticks: no second OVERDUE row or note (raised once)" ||
  fail "46. raised again rc=$rc/$rc2 log=$(cat "$LOG") sent=$(cat "$T/s/sent.log")"
# a verdict in time: nothing; each verdict form, and RED CONTROLS that are no verdict for this land
for kv in "a PASS on the newest master sha|0|PASS 2026-10-28T13:10:00Z 46000000-0000-4000-8000-0000000000a1 $TASK c-222 g-111 $M46" \
  "a PASS on the review sha|0|PASS 2026-10-28T13:10:00Z 46000000-0000-4000-8000-0000000000a1 $TASK c-222 g-111 $D46" \
  "a FAIL hold naming POSTLAND|0|2026-10-28T13:10:00Z review-go 46000000-0000-4000-8000-0000000000a1 action=refused rc=1 task=$TASK holder=c-002 note_rc=0 why=REVIEW FAIL from g-111@boxa for ${M46:0:12}; it landed docs-only before its R7 (POSTLAND): revert it and place a fix lane" \
  "RED CONTROL a PASS for another author|1|PASS 2026-10-28T13:10:00Z 46000000-0000-4000-8000-0000000000a1 $TASK c-333 g-111 $M46" \
  "RED CONTROL a PASS on another sha|1|PASS 2026-10-28T13:10:00Z 46000000-0000-4000-8000-0000000000a1 $TASK c-222 g-111 $X46" \
  "RED CONTROL an rc 1 hold that names no POSTLAND|1|2026-10-28T13:10:00Z review-go 46000000-0000-4000-8000-0000000000a1 action=refused rc=1 task=$TASK holder=c-002 note_rc=0 why=REVIEW FAIL from g-111@boxa for ${M46:0:12}" \
  "RED CONTROL an rc 3 hold naming POSTLAND|1|2026-10-28T13:10:00Z review-go 46000000-0000-4000-8000-0000000000a1 action=refused rc=3 task=$TASK holder=c-002 note_rc=0 why=REVIEW FAIL from g-111@boxa for ${M46:0:12} (POSTLAND)"; do
  IFS='|' read -r form want row <<<"$kv"
  reset; land46; printf '%s\n' "$row" >>"$LOG"
  run REVIEW_GO_NOW=2026-10-28T13:31:00Z; rc=$?
  (( rc == 0 )) && [[ $(overdue) == "$want" && $(holds) == "$want" ]] && pass "46. $form -> $want OVERDUE note(s)" ||
    fail "46. $form rc=$rc want=$want overdue=$(overdue) log=$(cat "$LOG")"
done
reset
printf 'LANDED 2026-10-27T11:00:00Z 46000000-0000-4000-8000-000000000002 %s c-222 %s %s\n' "$TASK" "$D46" "$M46" >>"$LOG"
run REVIEW_GO_NOW=2026-10-28T13:31:00Z; rc=$?
(( rc == 0 )) && [[ $(overdue) == 0 && $(holds) == 0 ]] && pass "46. a LANDED row older than 24 h: no OVERDUE note" || fail "46. old LANDED rc=$rc log=$(cat "$LOG")"

# --- 47. REVIEW_GO_REPORT=postland: the weekly count of post-land verdicts (SPL-7012) -------------------------
reset c-002@boxa 999999
for i in 1 2 3 4 5; do
  printf 'LANDED %s 47000000-0000-4000-8000-00000000000%s %s c-222 %s %s\n' \
    "$(cut -d' ' -f"$i" <<<'2026-10-28T08:00:00Z 2026-10-28T09:00:00Z 2026-10-28T10:00:00Z 2026-10-28T11:30:00Z 2026-10-20T11:00:00Z')" "$i" "$TASK" "$(printf '47%s%037d' "$i" 0)" "$(printf 'e7%s%037d' "$i" 0)" >>"$LOG"
done
printf 'PASS 2026-10-28T08:40:00Z 47000000-0000-4000-8000-0000000000a1 %s c-222 g-111 %s\n' "$TASK" "$(printf 'e7%s%037d' 1 0)" >>"$LOG"
printf '2026-10-28T10:30:00Z review-go 47000000-0000-4000-8000-0000000000a2 action=refused rc=1 task=%s holder=c-002 note_rc=0 why=REVIEW FAIL from g-111@boxa for %s; it landed docs-only before its R7 (POSTLAND): revert it\n' "$TASK" "$(printf '47%s%037d' 2 0 | cut -c1-12)" >>"$LOG"
printf 'PASS 2026-10-28T11:00:00Z 47000000-0000-4000-8000-0000000000a3 %s c-222 g-111 %s\n' "$TASK" "$(printf '47%s%037d' 5 0)" >>"$LOG"
run REVIEW_GO_REPORT=postland; rc=$?
if (( rc == 0 )) && grep -qxF "POSTLAND-WEEK since=2026-10-21T12:00:00Z lands=4 in_time=1 late=1 none=1 open=1 fail=1" "$T/out" &&
  grep -qxF "ROW 47000000-0000-4000-8000-000000000001 c-222 471000000000 landed=2026-10-28T08:00:00Z verdict=PASS at=2026-10-28T08:40:00Z class=in_time" "$T/out" &&
  grep -qxF "ROW 47000000-0000-4000-8000-000000000002 c-222 472000000000 landed=2026-10-28T09:00:00Z verdict=FAIL at=2026-10-28T10:30:00Z class=late" "$T/out" &&
  grep -qxF "ROW 47000000-0000-4000-8000-000000000003 c-222 473000000000 landed=2026-10-28T10:00:00Z verdict=- at=- class=none" "$T/out" &&
  grep -qxF "ROW 47000000-0000-4000-8000-000000000004 c-222 474000000000 landed=2026-10-28T11:30:00Z verdict=- at=- class=open" "$T/out" &&
  ! grep -q '47000000-0000-4000-8000-000000000005' "$T/out" && [[ ! -s "$T/s/sent.log" && $(overdue) == 0 ]]; then
  pass "47. the weekly report: 4 lands of the week, one each in time, late (a FAIL), none, open; the 8-day-old land not counted; no lease holder needed, nothing sent"
else fail "47. report rc=$rc out=$(cat "$T/out") sent=$(cat "$T/s/sent.log")"; fi
run REVIEW_GO_REPORT=weekly; rc=$?
(( rc == 1 )) && grep -qF "FATAL REVIEW_GO_REPORT must be postland, got: 'weekly'" "$T/out" && pass "47. RED CONTROL: an unknown report mode -> rc 1, FATAL" ||
  fail "47. bad mode rc=$rc out=$(tail -2 "$T/out")"
reset; : >"$LOG"
run REVIEW_GO_REPORT=postland; rc=$?
(( rc == 0 )) && grep -qxF "POSTLAND-WEEK since=2026-10-21T12:00:00Z lands=0 in_time=0 late=0 none=0 open=0 fail=0" "$T/out" &&
  pass "47. an empty log: all counts 0" || fail "47. empty rc=$rc out=$(cat "$T/out")"

# --- 48. the R7 notes N2, N3, N4 of SPL-7012 (SPL-7020) ------------------------------------------------------
unraised() { count "$LOG" "^UNRAISED "; }
# N3: every OVERDUE send fails until the row leaves the 24 h window (landed 12:30Z, the window ends 10-29 12:30Z)
reset; land46
run REVIEW_GO_NOW=2026-10-28T13:31:00Z SEND_RC=1; rc=$?
run REVIEW_GO_NOW=2026-10-29T12:29:00Z SEND_RC=1; rc2=$?
(( rc == 0 && rc2 == 0 )) && [[ $(overdue) == 0 && $(unraised) == 0 ]] && pass "48. N3 sends fail inside the window: no OVERDUE, no UNRAISED row yet" ||
  fail "48. N3 inside rc=$rc/$rc2 log=$(cat "$LOG")"
run REVIEW_GO_NOW=2026-10-29T12:31:00Z SEND_RC=1 DRY_RUN=1; rc=$?
(( rc == 0 )) && [[ $(unraised) == 0 ]] && grep -qF "PLAN UNRAISED msg 46000000-0000-4000-8000-000000000001 (c-222 ${D46:0:12}): left the 24 h OVERDUE window" "$T/out" &&
  pass "48. N3 the dry run prints PLAN UNRAISED and writes nothing" || fail "48. N3 dry rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
: >"$T/s/sent.log"
run REVIEW_GO_NOW=2026-10-29T12:31:00Z SEND_RC=1; rc=$?
if (( rc == 0 )) && [[ $(overdue) == 0 && $(unraised) == 1 && $(holds) == 0 ]] &&
  grep -qxE "UNRAISED [^ ]+ 46000000-0000-4000-8000-000000000001 $TASK c-222 $D46 $M46" "$LOG" &&
  grep -qF "WARN msg 46000000-0000-4000-8000-000000000001: docs-only land c-222 ${D46:0:12} left the 24 h OVERDUE window with no post-land R7 verdict and no OVERDUE raised" "$T/out"; then
  pass "48. N3 the row left the window unraised: one WARN, one UNRAISED row, no note"
else fail "48. N3 unraised rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"; fi
run REVIEW_GO_NOW=2026-10-29T12:45:00Z; rc=$?
(( rc == 0 )) && [[ $(unraised) == 1 ]] && ! grep -qF "WARN msg 46000000-0000-4000-8000-000000000001: docs-only land" "$T/out" &&
  pass "48. N3 a later tick: no second WARN or UNRAISED row (once per row)" || fail "48. N3 again rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
for kv in "RED CONTROL an OVERDUE row|OVERDUE 2026-10-28T13:31:00Z 46000000-0000-4000-8000-000000000001 $TASK c-222 $D46 $M46" \
  "RED CONTROL a PASS in time|PASS 2026-10-28T13:10:00Z 46000000-0000-4000-8000-0000000000a1 $TASK c-222 g-111 $M46"; do
  IFS='|' read -r form row <<<"$kv"
  reset; land46; printf '%s\n' "$row" >>"$LOG"
  run REVIEW_GO_NOW=2026-10-29T12:31:00Z; rc=$?
  (( rc == 0 )) && [[ $(unraised) == 0 && $(holds) == 0 ]] && pass "48. N3 $form, out of the window -> no UNRAISED row" ||
    fail "48. N3 $form rc=$rc log=$(cat "$LOG")"
done
# N4: an rc 1 line naming POSTLAND and the REVIEW FAIL text is a verdict only with action=refused
reset; land46
printf '2026-10-28T13:10:00Z review-go 46000000-0000-4000-8000-0000000000a1 action=dedup rc=1 task=%s holder=c-002 note_rc=0 why=REVIEW FAIL from g-111@boxa for %s; it landed docs-only before its R7 (POSTLAND)\n' "$TASK" "${M46:0:12}" >>"$LOG"
run REVIEW_GO_NOW=2026-10-28T13:31:00Z; rc=$?
(( rc == 0 )) && [[ $(overdue) == 1 && $(holds) == 1 ]] && pass "48. N4 RED CONTROL an rc 1 POSTLAND line whose action is not refused -> no verdict, raised" ||
  fail "48. N4 rc=$rc overdue=$(overdue) log=$(cat "$LOG")"
# N2: a FAIL hold carries no author; its sha12 binds it to the one land of that commit
D48=$(printf '48%038d' 1) M48=$(printf 'e8%038d' 1)
reset; land46
printf 'LANDED 2026-10-28T12:30:00Z 48000000-0000-4000-8000-000000000001 %s c-333 %s %s\n' "$TASK" "$D48" "$M48" >>"$LOG"
printf '2026-10-28T13:10:00Z review-go 46000000-0000-4000-8000-0000000000a1 action=refused rc=1 task=%s holder=c-002 note_rc=0 why=REVIEW FAIL from g-111@boxa for %s; it landed docs-only before its R7 (POSTLAND): revert it and place a fix lane\n' "$TASK" "${M46:0:12}" >>"$LOG"
run REVIEW_GO_NOW=2026-10-28T13:31:00Z; rc=$?
if (( rc == 0 )) && [[ $(overdue) == 1 && $(holds) == 1 ]] && grep -qxE "OVERDUE [^ ]+ 48000000-0000-4000-8000-000000000001 $TASK c-333 $D48 $M48" "$LOG"; then
  pass "48. N2 a FAIL hold for c-222's sha12: c-222's land has its verdict, c-333's other land is still raised"
else fail "48. N2 rc=$rc overdue=$(overdue) log=$(cat "$LOG")"; fi

# --- 54. a revert land request: a pure inverse GOs without an R7 (spec 206 F5, row R08) ---------------
"${G[@]}" -C "$T/repo2" fetch -q origin master && "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
G54=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
# c54 <subject> <path=line>...: one commit on repo2's HEAD; prints its sha
c54() {
  local m="$1" kv
  shift
  for kv in "$@"; do
    mkdir -p "$(dirname "$T/repo2/${kv%%=*}")" && printf '%s\n' "${kv#*=}" >"$T/repo2/${kv%%=*}"
    "${G[@]}" -C "$T/repo2" add "${kv%%=*}"
  done
  "${G[@]}" -C "$T/repo2" commit -qm "$m" && "${G[@]}" -C "$T/repo2" rev-parse HEAD
}
S54=$(c54 "fix(orc, SPL-2): the lane's first change" csi-spl-orc/rv.sh="one")
E54=$(c54 "fix(orc, SPL-2): the lane's second change" csi-spl-orc/rv.txt="two")
"${G[@]}" -C "$T/repo2" push -q origin HEAD:master
# rv54 <tree-ish> <branch> <parent>...: a commit with that tree on those parents, pushed as <branch>; prints its sha
rv54() {
  local t="$1" b="$2" c ps=()
  shift 2
  for c in "$@"; do ps+=(-p "$c"); done
  c=$("${G[@]}" -C "$T/repo2" commit-tree "$t^{tree}" "${ps[@]}" -m "revert(orc, SPL-2): undo the lane") &&
    "${G[@]}" -C "$T/repo2" push -q origin "$c:refs/heads/$b" && echo "$c"
}
# rmsg <id> <sha> <branch> <range> [from]: the revert request; prints its path
rmsg() { msg 20261028T115900Z "${5:-c-222@boxa}" "revert: c-222@boxa $2 $3${4:+ $4}" "$1"; }
P54=$(rv54 "$G54" "revert/${E54:0:12}" "$E54")
reset; f=$(rmsg 54000000-0000-4000-8000-000000000001 "$P54" "revert/${E54:0:12}" "$G54..$E54")
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 && $(holds) == 0 ]] && ! grep -q '^PASS ' "$LOG" &&
  grep -qF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $P54 (revert: a pure inverse of ${G54:0:12}..${E54:0:12}" "$T/s/sent.log" &&
  grep -qxE "POSTLAND 20[0-9-]+T[0-9:]+Z 54000000-0000-4000-8000-000000000001 $TASK c-222 $P54 due=2026-10-28T13:00:00Z n=1" "$LOG"; then
  pass "54. GREEN: a pure revert (one commit on the range end, the tree of <range start>^) -> GO without PASS, POSTLAND due 1 h later (n=1)"
else fail "54. revert GO rc=$rc sent=$(cat "$T/s/sent.log") log=$(cat "$LOG" 2>/dev/null) out=$(tail -4 "$T/out")"; fi
run; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 && $(count "$LOG") == 1 ]] && pass "54. the cron tick reads the revert request once: no second GO" ||
  fail "54. resent rc=$rc gos=$(gos) log=$(cat "$LOG")"
reset; f=$(rmsg 54000000-0000-4000-8000-000000000002 "$P54" "revert/${E54:0:12}" "$G54..$E54")
run REVIEW_GO_MSG="$f" DRY_RUN=1; rc=$?
(( rc == 0 )) && [[ $(gos) == 0 && ! -s "$LOG" ]] && grep -q "PLAN GO $P54 to c-222@boxa .*revert" "$T/out" &&
  pass "54. the dry run prints PLAN GO, sends and logs nothing" || fail "54. dry rc=$rc out=$(tail -3 "$T/out")"
# the impure ones: n54 <id> <label> <sha> <branch> <range> <rc> <log grep>; each rc 17 one GOs with the purity check planted to 0 (control h)
H54=0
n54() {
  reset; f=$(rmsg "54000000-0000-4000-8000-0000000000$1" "$3" "$4" "$5")
  run REVIEW_GO_MSG="$f"; refused "54. RED CONTROL: $2" $? "$6" "$7"
  if [[ "$6" == 17 ]]; then
    reset; f=$(rmsg "54000000-0000-4000-8000-0000000000$1" "$3" "$4" "$5")
    run REVIEW_GO_MSG="$f" RUN_PRE='_spl_review_go_revert_pure() { return 0; }'
    [[ $(gos) == 1 ]] && H54=$((H54 + 1))
  fi
}
"${G[@]}" -C "$T/repo2" checkout -q --detach "$G54"
X54=$(c54 "tmp" csi-spl-orc/extra.sh="added")
n54 11 "a revert that also adds a line" "$(rv54 "$X54" revert/x-add "$E54")" revert/x-add "$G54..$E54" 17 "not a pure inverse: its tree is not the tree of ${S54:0:12}^"
Q1=$(rv54 "$X54" revert/x-two "$E54"); Q2=$(rv54 "$G54" revert/x-two "$Q1")
n54 12 "a second commit on the revert branch under a byte-equal tip" "$Q2" revert/x-two "$G54..$E54" 17 "not a pure inverse: .* 2 commits on the range end"
n54 13 "a merge revert under a byte-equal tip (first parent the range end)" "$(rv54 "$G54" revert/x-merge "$E54" "$X54")" revert/x-merge "$G54..$E54" 17 "not a pure inverse: .* 2 commits on the range end"
n54 14 "a revert whose parent is not the range end" "$(rv54 "$G54" revert/x-parent "$S54")" revert/x-parent "$G54..$E54" 17 "not a pure inverse: its parent is not the range end ${E54:0:12}"
"${G[@]}" -C "$T/repo2" checkout -q --detach "$E54"
O54=$(c54 "fix(orc, SPL-2): off master" csi-spl-orc/rv.txt="three")
n54 15 "a range that is not on origin/master" "$(rv54 "$G54" revert/x-off "$O54")" revert/x-off "$G54..$O54" 17 "not a pure inverse: the range end ${O54:0:12} is not on origin/master"
n54 16 "a range with a merge commit" "$(rv54 "$G54" revert/x-mrange "$E54")" revert/x-mrange "$X54..$E54" 17 "not a pure inverse: ${X54:0:12}..${E54:0:12} is no linear range"
n54 17 "a merge revert whose second parent is in the range (one commit on the range end)" "$(rv54 "$G54" revert/x-merge2 "$E54" "$S54")" revert/x-merge2 "$G54..$E54" 17 "not a pure inverse: it is a merge commit"
"${G[@]}" -C "$T/repo2" checkout -q --detach "$E54"
c54 "fix(orc, SPL-3): a later lane" csi-spl-orc/later.txt="later" >/dev/null && "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
n54 18 "a range end that is no longer the head of origin/master" "$P54" "revert/${E54:0:12}" "$G54..$E54" 17 "not a pure inverse: the range end ${E54:0:12} is not the head of origin/master"
# the scope of the range: rdb (S8), cnf, terraform; an owner-go commit message
for k in rdb=csi-spl-rdb/src/sql/postgres/spool-hub/0999_x.sql cnf=csi-spl-cnf/csi-spl/all.env.yaml tf=csi-spl-iac/src/terraform/x/main.tf; do
  "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
  e=$(c54 "fix(orc, SPL-2): touches ${k%%=*}" "${k#*=}=x") && b=$("${G[@]}" -C "$T/repo2" rev-parse HEAD~1)
  "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
  reset; f=$(rmsg 54000000-0000-4000-8000-0000000000"$((20 + ${#k}))" "$(rv54 "$b" "revert/x-${k%%=*}" "$e")" "revert/x-${k%%=*}" "$b..$e")
  run REVIEW_GO_MSG="$f"; refused "54. RED CONTROL: a range touching ${k#*=} is no auto-revert" $? 18 "touches ${k#*=} .*fix forward or ask the owner"
done
# a rename out of csi-spl-rdb/ (git diff names only the target unless --no-renames), and a .TF spelled upper case
"${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
b=$(c54 "fix(rdb, SPL-2): a migration" csi-spl-rdb/src/sql/postgres/spool-hub/0998_y.sql="create table y (i int);")
"${G[@]}" -C "$T/repo2" mv csi-spl-rdb/src/sql/postgres/spool-hub/0998_y.sql tmp-0998_y.sql &&
  "${G[@]}" -C "$T/repo2" commit -qm "fix(orc, SPL-2): move it out" && e=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" push -q origin HEAD:master
reset; f=$(rmsg 54000000-0000-4000-8000-000000000027 "$(rv54 "$b" revert/x-mv "$e")" revert/x-mv "$b..$e")
run REVIEW_GO_MSG="$f"; refused "54. RED CONTROL: a range that renames a migration out of csi-spl-rdb/ is no auto-revert" $? 18 "touches csi-spl-rdb/src/sql/postgres/spool-hub/0998_y.sql "
e=$(c54 "fix(orc, SPL-2): an upper-case tf" csi-spl-orc/x/MAIN.TF="x") && b=$("${G[@]}" -C "$T/repo2" rev-parse HEAD~1)
"${G[@]}" -C "$T/repo2" push -q origin HEAD:master
reset; f=$(rmsg 54000000-0000-4000-8000-000000000028 "$(rv54 "$b" revert/x-uptf "$e")" revert/x-uptf "$b..$e")
run REVIEW_GO_MSG="$f"; refused "54. RED CONTROL: a range touching an upper-case .TF is no auto-revert" $? 18 "touches csi-spl-orc/x/MAIN.TF "
MID54=6b1f2c3d-0000-4000-8000-00000000abcd
for m in "DRY_RUN=0" $'DRY_RUN=0\n\nOwner-go: '"$MID54"; do
  "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
  e=$(c54 "fix(orc, SPL-2): run the cron with $m" csi-spl-orc/og.sh="${#m}") && b=$("${G[@]}" -C "$T/repo2" rev-parse HEAD~1)
  "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
  reset; printf '{"msg_id":"%s","from":"HUM-10"}\n' "$MID54" >"$S/c-002/archive/x-${MID54:0:8}.json"
  f=$(rmsg 54000000-0000-4000-8000-0000000000"$((30 + ${#m}))" "$(rv54 "$b" "revert/x-og${#m}" "$e")" "revert/x-og${#m}" "$b..$e")
  run REVIEW_GO_MSG="$f"; rc=$?
  refused "54. RED CONTROL: a range commit message naming DRY_RUN=0$([[ $m == *Owner-go* ]] && echo ' with an Owner-go: line')" "$rc" 4 "owner-go range: a commit message of it names an owner-go keyword"
done
reset; f=$(rmsg 54000000-0000-4000-8000-000000000041 "$P54" "revert/${E54:0:12}" "")
run REVIEW_GO_MSG="$f"; refused "54. a revert line with no range is refused" $? 1 "not a revert line"
reset; f=$(rmsg 54000000-0000-4000-8000-000000000042 "$P54" "revert/${E54:0:12}" "$G54..$E54" g-111@boxa)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 1 )) && [[ $(gos) == 0 && ! -s "$LOG" ]] && pass "54. a revert line sent by another agent than its author is not read" ||
  fail "54. foreign sender rc=$rc gos=$(gos) log=$(cat "$LOG")"
[[ "$H54" == 8 ]] && pass "54. CONTROL h: with the purity check planted to 0 the 8 impure reverts each GO, so the rc 17 checks FAIL without it" ||
  fail "54. CONTROL h: only $H54 of 8 impure reverts GO without the purity check: the rc 17 checks prove less"

# --- 55. review depth by file type: docs-only (spec 206 F12, SPL-8334) --------------------------------------
D55=$(dcommit review/c222-depth "docs(orc, SPL-1): the guide says why" csi-spl-doc/doc/md/guide.md="a fix")
M55=55000000-0000-4000-8000-000000000001
reset55() { reset; rm -rf "${S:?}/c-222"; f=$(dmsg $M55 "$D55" review/c222-depth c-222@boxb "docs-only: c-222@boxb $D55 review/c222-depth"); }
reset55; run REVIEW_GO_MSG="$f" REVIEW_GO_REMOTE_VERIFY=; refused "55. RED CONTROL depth full (today): a docs-only author on boxb with no brief here -> rc 7 at once" $? 7 "docs-only author c-222@boxb has no brief on this box"
reset55; run REVIEW_GO_MSG="$f" REVIEW_GO_REMOTE_VERIFY= REVIEW_DEPTH_DOCS=short; rc=$?
(( rc == 0 )) && [[ $(gos) == 0 && $(holds) == 0 && ! -s "$LOG" ]] && grep -q 'waits for a review-verified note from role seat 1 of boxb' "$T/out" &&
  pass "55. depth short, no note yet: waits, nothing sent or logged" || fail "55. short wait rc=$rc log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset55; vnote 20261028T120100Z c-001@boxb $M55 ok "Do: a docs fix of the guide." "" "$D55"
run REVIEW_GO_MSG="$f" REVIEW_GO_REMOTE_VERIFY= REVIEW_DEPTH_DOCS=short; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 ]] && grep -qF -- "--to c-222@boxb --kind task --task $TASK --body GO $D55 (docs-only" "$T/s/sent.log" &&
  grep -qE "^POSTLAND [^ ]+ $M55 $TASK c-222 $D55 due=2026-10-28T13:00:00Z n=1$" "$LOG"; then
  pass "55. depth short: the author brief from c-001@boxb -> GO without PASS, POSTLAND"
else fail "55. short GO rc=$rc sent=$(cat "$T/s/sent.log") log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
reset55; vnote 20261028T120100Z c-001@boxb $M55 ok $'Do: a docs fix.\nThen ENV=prd ./run -a do_x.' "" "$D55"
run REVIEW_GO_MSG="$f" REVIEW_GO_REMOTE_VERIFY= REVIEW_DEPTH_DOCS=short; refused "55. RED CONTROL depth short: the carried brief names ENV=prd -> rc 4" $? 4 "owner-go keyword 'ENV=prd'"
reset55; vnote 20261028T120100Z c-513@boxb $M55 ok "Do: a docs fix of the guide." "" "$D55"
run REVIEW_GO_MSG="$f" REVIEW_GO_REMOTE_VERIFY= REVIEW_DEPTH_DOCS=short; rc=$?
(( rc == 0 )) && [[ $(gos) == 0 && ! -s "$LOG" ]] && pass "55. RED CONTROL a note from c-513@boxb (not role seat 1): waits" || fail "55. forged rc=$rc gos=$(gos)"
run REVIEW_GO_MSG="$f" REVIEW_GO_REMOTE_VERIFY= REVIEW_DEPTH_DOCS=short REVIEW_GO_NOW=$LATE; refused "55. ... past the wait it is held rc 7, never GO" $? 7 "no review-verified note for this msg and sha from role seat 1 of boxb"
# land55 <subject> <path=line>: one commit on origin/master; its POSTLAND row (11:30Z, due 12:30Z); prints the sha
land55() {
  local m="$1" kv
  shift
  "${G[@]}" -C "$T/repo2" fetch -q origin master && "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
  for kv in "$@"; do
    mkdir -p "$(dirname "$T/repo2/${kv%%=*}")" && printf '%s\n' "${kv#*=}" >"$T/repo2/${kv%%=*}" && "${G[@]}" -C "$T/repo2" add "${kv%%=*}"
  done
  "${G[@]}" -C "$T/repo2" commit -qm "$m" && "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
  "${G[@]}" -C "$T/repo2" rev-parse HEAD
}
L55=$(land55 "docs(orc, SPL-1): the help page" csi-spl-doc/doc/help/h55.md="help")
S55=$(land55 "docs(s1, SPL-1): the design note" csi-spl-doc/specs/1-x/spec.md="design")
row55() { reset; printf 'POSTLAND 2026-10-28T11:30:00Z %s %s c-222 %s due=2026-10-28T12:30:00Z n=1\n' "$1" "$TASK" "$2" >"$LOG"; }
body55() { printf -- '--body REVIEW-GO POSTLAND LANDED (rounds-rulebook 2.7.3, SPL-6924): docs-only msg %s on task %s: c-222'"'"'s %s landed on master as %s (oldest first). %s on those master commit(s), its R7 line on %s, by 2026-10-28T13:00:00Z; a FAIL is a revert plus a fix lane.' \
  "$1" "$TASK" "${2:0:12}" "$2" "$3" "$2"; }
SHORT55="Place a SHORT docs check seat (rounds-rulebook 2.7.3, review depth short: of any vendor but the author's, it reads only the diff (git show), runs no test, under 5 min)"
row55 $M55 "$L55"; run REVIEW_DEPTH_DOCS=short; rc=$?
(( rc == 0 )) && [[ $(holds) == 1 ]] && grep -qF -- "$(body55 $M55 "$L55" "$SHORT55")" "$T/s/sent.log" &&
  pass "55. depth short, a help page landed: the LANDED note asks for a SHORT docs check seat" || fail "55. short LANDED rc=$rc sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
row55 $M55 "$S55"; run REVIEW_DEPTH_DOCS=short; rc=$?
(( rc == 0 )) && [[ $(holds) == 1 ]] && grep -qF -- "$(body55 $M55 "$S55" "Place a cross-vendor R7 seat")" "$T/s/sent.log" && ! grep -q SHORT "$T/s/sent.log" &&
  pass "55. RED CONTROL depth short, a spec file landed: the full cross-vendor R7 seat" || fail "55. spec LANDED sent=$(cat "$T/s/sent.log")"
C55=$(land55 "revert(orc, SPL-1): back out p-short" csi-spl-orc/src/bash/run/p-short.func.sh="echo x")
X55=$(land55 "docs(orc, SPL-1): docs and code" csi-spl-doc/doc/md/x55.md="x" csi-spl-orc/src/bash/run/x55.func.sh="echo x")
U55=$(land55 "docs(s1, SPL-1): a non-ASCII spec" "csi-spl-doc/specs/1-x/$(printf '\xc3\xa9').md=design")
"${G[@]}" -C "$T/repo2" fetch -q origin master && "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master &&
  ln -s ../../../csi-spl-orc/run "$T/repo2/csi-spl-doc/doc/md/l55.md" && "${G[@]}" -C "$T/repo2" add csi-spl-doc/doc/md/l55.md &&
  "${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-1): a link" && "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
K55=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
# R7 c-835 W1: a *.md that drives code or agents is not docs
F55=$(land55 "docs(orc, SPL-1): a test fixture" csi-spl-orc/src/bash/tests/fixtures/f55/spec.md="fixture")
E55=$(land55 "docs(orc, SPL-1): a fixture file" csi-spl-orc/src/bash/features/f55/tests/today.fixture.md="fixture")
D55=$(land55 "docs(orc, SPL-1): a doc-tree test fixture" csi-spl-doc/doc/md/tests/f55.md="fixture")
SK55=$(land55 "docs(orc, SPL-1): a skill" csi-spl-orc/src/bash/features/f55/assets/skills/s55/SKILL.md="skill")
CM55=$(land55 "docs(orc, SPL-1): a claude-md part" csi-spl-orc/src/bash/features/f55/assets/claude/claude-md/55-x.md="rule")
GH55=$(land55 "docs(ci, SPL-1): a PR template" .github/pull_request_template.md="tpl")
AG55=$(land55 "docs(orc, SPL-1): the agents file" AGENTS.md="agents")
# R7 c-304 W1: agent-steering *.md under csi-spl-doc/ is not docs either
SP55=$(land55 "docs(orc, SPL-1): a spec-kit prompt" csi-spl-doc/.specify/extensions/git/commands/speckit.git.commit.md="git add .")
ST55=$(land55 "docs(orc, SPL-1): a spec-kit template" csi-spl-doc/.specify/templates/plan-template.md="tpl")
SM55=$(land55 "docs(orc, SPL-1): the spec-kit constitution" csi-spl-doc/.specify/memory/constitution.md="law")
DC55=$(land55 "docs(orc, SPL-1): a nested CLAUDE.md" csi-spl-doc/CLAUDE.md="rules")
DA55=$(land55 "docs(orc, SPL-1): a nested AGENTS.md" csi-spl-doc/doc/md/AGENTS.md="agents")
DG55=$(land55 "docs(orc, SPL-1): a nested GEMINI.md" csi-spl-doc/doc/md/GEMINI.md="agents")
DS55=$(land55 "docs(orc, SPL-1): a doc-tree SKILL.md" csi-spl-doc/doc/md/s55/SKILL.md="skill")
DL5C=$(land55 "docs(orc, SPL-1): a .claude command" csi-spl-doc/.claude/commands/c55.md="cmd")
# R7 c-865 W1: every dot-dir and the qwen and claude-local instruction files; N1: a gitlink
DQ55=$(land55 "docs(orc, SPL-1): a doc-tree QWEN.md" csi-spl-doc/QWEN.md="agents")
DCL55=$(land55 "docs(orc, SPL-1): a CLAUDE.local.md" csi-spl-doc/CLAUDE.local.md="rules")
DAW55=$(land55 "docs(orc, SPL-1): an .agent workflow" csi-spl-doc/.agent/workflows/x55.md="wf")
DGC55=$(land55 "docs(orc, SPL-1): a .gemini command" csi-spl-doc/.gemini/commands/x55.md="cmd")
DCX55=$(land55 "docs(orc, SPL-1): a nested .codex prompt" csi-spl-doc/doc/.codex/prompts/x55.md="cmd")
# R7 c-882 W1: grok loads Agents.md, AGENT.md, Claude.md; codex AGENTS.override.md
DAm55=$(land55 "docs(orc, SPL-1): a doc-tree Agents.md" csi-spl-doc/Agents.md="agents")
DAs55=$(land55 "docs(orc, SPL-1): a doc-tree AGENT.md" csi-spl-doc/AGENT.md="agents")
DCm55=$(land55 "docs(orc, SPL-1): a doc-tree Claude.md" csi-spl-doc/Claude.md="rules")
DAo55=$(land55 "docs(orc, SPL-1): a doc-tree AGENTS.override.md" csi-spl-doc/AGENTS.override.md="agents")
DAn55=$(land55 "docs(orc, SPL-1): a nested AGENT.md" csi-spl-doc/doc/md/AGENT.md="agents")
"${G[@]}" -C "$T/repo2" fetch -q origin master && "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master &&
  "${G[@]}" -C "$T/repo2" update-index --add --cacheinfo 160000,"$L55",csi-spl-doc/doc/md/g55.md &&
  "${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-1): a gitlink" && "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
GL55=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" rm -q csi-spl-orc/src/bash/run/p-short.func.sh && "${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-1): drop p-short" &&
  "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
DL55=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
R55=$(land55 "docs(orc, SPL-1): the readmes" README.md="top" csi-spl-orc/README.md="orc")
ok55=1
for kv in "a landed code revert:$C55" "docs plus code:$X55" "a non-ASCII spec path:$U55" "a *.md symlink:$K55" \
  "a tests/fixtures *.md:$F55" "a *.fixture.md under tests/:$E55" "a tests/ *.md under csi-spl-doc:$D55" "a SKILL.md:$SK55" \
  "a claude-md part:$CM55" "a .github *.md:$GH55" "AGENTS.md:$AG55" "a deleted code file:$DL55" \
  "a .specify prompt:$SP55" "a .specify template:$ST55" "the .specify constitution:$SM55" "csi-spl-doc/CLAUDE.md:$DC55" \
  "a doc-tree AGENTS.md:$DA55" "a doc-tree GEMINI.md:$DG55" "a doc-tree SKILL.md:$DS55" "a .claude/ *.md:$DL5C" \
  "a doc-tree QWEN.md:$DQ55" "a CLAUDE.local.md:$DCL55" "an .agent/workflows *.md:$DAW55" "a .gemini/ *.md:$DGC55" \
  "a nested .codex/ *.md:$DCX55" "a *.md gitlink:$GL55" "a doc-tree Agents.md:$DAm55" "a doc-tree AGENT.md:$DAs55" \
  "a doc-tree Claude.md:$DCm55" "a doc-tree AGENTS.override.md:$DAo55" "a nested AGENT.md:$DAn55"; do
  row55 $M55 "${kv#*:}"; run REVIEW_DEPTH_DOCS=short
  grep -qF -- "$(body55 $M55 "${kv#*:}" "Place a cross-vendor R7 seat")" "$T/s/sent.log" && ! grep -q SHORT "$T/s/sent.log" ||
    { ok55=0; fail "55. depth short, ${kv%%:*}: want the R7 seat, sent=$(cat "$T/s/sent.log")"; }
done
for kv in "an unreadable sha:0000000000000000000000000000000000000055" "no sha:" "the help page (GREEN):$L55" "the top and a module README.md (GREEN):$R55"; do
  got=$(REVIEW_DEPTH_DOCS=short bash -c 'source "$1"; _spl_review_go_seat_text "$2" "$3" 2>/dev/null' _ "$FUNC" "$T/repo2" "${kv#*:}")
  [[ "$got" == "$([[ ${kv%%:*} == *GREEN* ]] && echo "$SHORT55" || echo "Place a cross-vendor R7 seat")" ]] || { ok55=0; fail "55. depth short, ${kv%%:*}: got '$got'"; }
done
(( ok55 )) && pass "55. RED CONTROL depth short: a landed code revert, docs plus code, a non-ASCII spec path, a *.md symlink, a test fixture, a skill, a claude-md part, a .github or AGENTS.md file, a deleted code file, a *.md under any dot-dir (.specify, .claude, .agent, .gemini, .codex), a *.md gitlink, a CLAUDE.md, CLAUDE.local.md, AGENTS.md, GEMINI.md, QWEN.md or SKILL.md under csi-spl-doc/, an Agents.md, AGENT.md, Claude.md or AGENTS.override.md in any case, an unreadable or no sha -> the R7 seat, never SHORT; a README.md -> SHORT"
row55 $M55 "$L55"; run; rc=$?
want="$(body55 $M55 "$L55" "Place a cross-vendor R7 seat")"
(( rc == 0 )) && [[ $(holds) == 1 && "$(sed -n 's/^SEND .* --body /--body /p' "$T/s/sent.log")" == "$want" ]] &&
  pass "55. RED CONTROL depth full: the LANDED note is today's, byte-identical" || fail "55. full LANDED got=$(cat "$T/s/sent.log") want=$want"
ok55=1
for kv in "short:SHORT docs check" "full:cross-vendor R7 seat" "missing:cross-vendor R7 seat" "SHORT:cross-vendor R7 seat" \
  "bogus:cross-vendor R7 seat" "nofile:cross-vendor R7 seat" "badyaml:cross-vendor R7 seat" "noyq:cross-vendor R7 seat"; do
  pre=""
  case "${kv%%:*}" in
    missing) printf 'env:\n  box: {}\n' >"$T/cnf55.yaml" ;;
    nofile) rm -f "$T/cnf55.yaml" ;;
    badyaml) printf 'env: [\n' >"$T/cnf55.yaml" ;;
    noyq) printf 'env:\n  box:\n    review_depth:\n      docs_only: short\n' >"$T/cnf55.yaml"; pre='yq() { return 127; }' ;;
    *) printf 'env:\n  box:\n    review_depth:\n      docs_only: %s\n' "${kv%%:*}" >"$T/cnf55.yaml" ;;
  esac
  row55 $M55 "$L55"; run REVIEW_DEPTH_DOCS= REVIEW_DEPTH_CNF="$T/cnf55.yaml" RUN_PRE="$pre"
  grep -qF "${kv#*:}" "$T/s/sent.log" || { ok55=0; fail "55. cnf docs_only ${kv%%:*}: want '${kv#*:}', sent=$(cat "$T/s/sent.log")"; }
done
(( ok55 )) && pass "55. the cnf key docs_only: short -> the short seat; full, a missing key, an upper-case or unknown value, no or a malformed cnf file, no yq -> the R7 seat"
[[ "$(yq -r '.env.box.review_depth.docs_only' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")" =~ ^(short|full)$ ]] &&
  pass "55. the cnf names the review depth (short or full)" || fail "55. all.env.yaml has no env.box.review_depth.docs_only"

# --- 63. a split R7 GOes on BOTH halves' PASS (SPL-8929) ----------------------------------------------------
# go63 <file-ts> <reviewer> <vendor> <verdict> <msg id>: run its one message; the lander stubbed to a count
go63() {
  f=$(msg "$1" "$2@boxa" "$(line "$2" "$3" "$4")" "$5")
  run REVIEW_GO_MSG="$f" REVIEW_GO_LANDER=1 RUN_PRE="spl_review_go_lander() { echo \"LANDER \$7\" >>'$T/lander63'; }"; rc=$?
  mv "$f" "$S/c-002/archive/"
}
landers() { count "$T/lander63" '^LANDER '; }
reset63() { reset; : >"$T/lander63"; seat63 g-111 CODE c003-x-tests-r7; seat63 a-333 TESTS c003-x-r7; }
reset63; go63 20261028T115800Z g-111 grok PASS 63000000-0000-4000-8000-000000000001
(( rc == 10 && $(gos) == 0 && $(landers) == 0 && $(waits) == 1 )) &&
  grep -q 'INFO the CODE half.s PASS on .* waits for the TESTS half (c003-x-tests-r7)' "$T/out" &&
  grep -q 'the TESTS half (c003-x-tests-r7) has no verified PASS on this sha' "$T/s/sent.log" &&
  pass "63. RED CONTROL: CODE PASS, no TESTS line -> rc 10, no GO, no lander, one INFO names the TESTS half" ||
  fail "63. CODE alone rc=$rc gos=$(gos) landers=$(landers) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset63; go63 20261028T115800Z a-333 agy PASS 63000000-0000-4000-8000-000000000002
(( rc == 10 && $(gos) == 0 && $(landers) == 0 )) && grep -q 'waits for the CODE half (c003-x-r7)' "$T/out" &&
  pass "63. TESTS PASS, no CODE line -> rc 10, no GO, no lander" ||
  fail "63. TESTS alone rc=$rc gos=$(gos) landers=$(landers) out=$(tail -3 "$T/out")"
reset63; go63 20261028T115800Z g-111 grok PASS 63000000-0000-4000-8000-000000000003
go63 20261028T115900Z a-333 agy PASS 63000000-0000-4000-8000-000000000004
r2=$rc; run REVIEW_GO_LANDER=1 RUN_PRE="spl_review_go_lander() { echo \"LANDER \$7\" >>'$T/lander63'; }"
(( r2 == 0 && $(gos) == 1 && $(landers) == 1 && $(count "$LOG" '^PASS ') == 1 )) &&
  pass "63. CODE PASS then TESTS PASS -> the one GO and one lander, a later tick sends no second" ||
  fail "63. both rc=$r2 gos=$(gos) landers=$(landers) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset63; go63 20261028T115800Z a-333 agy FAIL 63000000-0000-4000-8000-000000000005
go63 20261028T115900Z g-111 grok PASS 63000000-0000-4000-8000-000000000006
(( rc == 10 && $(gos) == 0 && $(landers) == 0 )) && grep -q 'FAIL from a-333@boxa on this sha' "$T/s/sent.log" &&
  pass "63. TESTS FAIL, CODE PASS -> rc 10, no GO, no lander" ||
  fail "63. one FAIL rc=$rc gos=$(gos) landers=$(landers) out=$(tail -3 "$T/out")"
reset63; seat63 g-111 - -; go63 20261028T115800Z g-111 grok PASS 63000000-0000-4000-8000-000000000007
(( rc == 0 && $(gos) == 1 && $(landers) == 1 )) && ! grep -q 'SPL-8929' "$T/out" &&
  pass "63. control: an unsplit brief GOes on its one PASS, its lander queued, as before" ||
  fail "63. unsplit rc=$rc gos=$(gos) landers=$(landers) out=$(tail -3 "$T/out")"

# SPL-9450: what the land queue reads of it (spl_review_verdict_newest), in both orders
V63="$S/dispatch/verdicts.log"
stands() { bash -c 'source "$1"; spl_review_verdict_newest "$2" "$3"' _ "$PROJ_ROOT/src/bash/run/spl-review-verdict.func.sh" "$LOG" "$SHA"; }
says63() {  # <label> <the reader's answer>
  local got; got="$(stands)"
  [[ "$got" == "$2" ]] && pass "$1" || fail "$1: '$got' (want '$2') rows=$(cat "$V63" 2>&1) out=$(tail -3 "$T/out")"
}
u63() { echo "63000000-0000-4000-8000-0000000000$1"; }
reset63; go63 20261028T115800Z a-333 agy FAIL "$(u63 11)"; go63 20261028T115900Z g-111 grok PASS "$(u63 12)"
says63 "63. SPL-9450 RED CONTROL: TESTS FAIL then CODE PASS -> the FAIL stands" "FAIL $(u63 11) a-333@boxa header"
grep -q " $(u63 12) .* g-111@boxa PASS $SHA pass$" "$V63" && pass "63. SPL-9450: the verified CODE PASS that waits has its row" || fail "63. no row of the waiting PASS: $(cat "$V63")"
reset63; go63 20261028T115800Z g-111 grok PASS "$(u63 13)"; go63 20261028T115900Z a-333 agy FAIL "$(u63 14)"
says63 "63. SPL-9450: CODE PASS then TESTS FAIL -> the FAIL stands" "FAIL $(u63 14) a-333@boxa header"
go63 20261028T115930Z a-333 agy PASS "$(u63 15)"
says63 "63. SPL-9450: the TESTS seat's newer PASS clears its own FAIL" "PASS $(u63 15) a-333@boxa pass"
(( rc == 0 && $(gos) == 1 )) && pass "63. SPL-9450: and the pair GOes" || fail "63. cleared pair rc=$rc gos=$(gos)"
# the GO is out, then one seat FAILs, then PASSes again: no second GO, its FAIL cleared
go63 20261028T115940Z a-333 agy FAIL "$(u63 16)"
says63 "63. SPL-9450: a FAIL after the GO stands" "FAIL $(u63 16) a-333@boxa header"
go63 20261028T115945Z g-111 grok PASS "$(u63 17)"
says63 "63. SPL-9450 RED CONTROL: the other seat's new PASS after the GO clears nothing" "FAIL $(u63 16) a-333@boxa header"
go63 20261028T115950Z a-333 agy PASS "$(u63 18)"
says63 "63. SPL-9450: the FAILing seat's newer PASS after the GO clears it" "PASS $(u63 18) a-333@boxa pass"
[[ $(gos) == 1 && $(landers) == 1 && $(count "$LOG" "review-go $(u63 18) action=dedup ") == 1 ]] && pass "63. SPL-9450: still one GO and one lander, that PASS logged as a duplicate" || fail "63. after the GO gos=$(gos) landers=$(landers) log=$(cat "$LOG")"

# --- 71. SPL-9450: a PASS review-go refuses never clears a FAIL ---------------------------------------------
# after71 <label> <rc> <message file>: that message is refused with rc and the FAIL still stands
after71() {
  run REVIEW_GO_MSG="$3"; rc=$?
  (( rc == $2 )) && ! grep -q ' PASS ' "$V63" && [[ "$(stands)" == "FAIL $(u63 20) "* ]] && pass "71. RED CONTROL: $1 (rc $2) after a FAIL has no row, the FAIL stands" ||
    fail "71. $1: rc=$rc (want $2) stands='$(stands)' rows=$(cat "$V63") out=$(tail -3 "$T/out")"
}
fail71() { reset; run REVIEW_GO_MSG="$(msg 20261028T115800Z g-111@boxa "$(line g-111 grok FAIL)" "$(u63 20)")"; }
fail71; after71 "an unplaced reviewer's PASS" 3 "$(msg 20261028T115900Z g-999@boxa "$(line g-999 grok PASS)" "$(u63 21)")"
fail71; rbrief c-333 "c-222@boxa (claude)" "${SHA:0:12}"; rlog c-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
after71 "a same-vendor PASS" 2 "$(msg 20261028T115900Z c-333@boxa "$(line c-333 claude PASS)" "$(u63 22)")"
fail71; rlog g-111 "git status"
after71 "the same reviewer's PASS that fails the line check" 8 "$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" "$(u63 23)")"
fail71; abrief c-222 "Do: turn on the billing (terraform apply) on prd."
after71 "the same reviewer's PASS on an owner-go scope" 4 "$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" "$(u63 24)")"
fail71; run REVIEW_GO_MSG="$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" "$(u63 25)")" DRY_RUN=1
[[ "$(stands)" == "FAIL $(u63 20) "* ]] && pass "71. a dry run writes no row" || fail "71. the dry run wrote: $(cat "$V63")"
# an older PASS read (again) after the newer FAIL: first held for another box's check, then verified
reset; rm -rf "$T/s/logs"; msg 20261028T115900Z g-111@boxa "$(xline)" "$(u63 26)" >/dev/null
run50 REVIEW_GO_NOW=$LATE
[[ ! -s "$V63" ]] && pass "71. a PASS that waits for its check has no row" || fail "71. a held PASS has a row: $(cat "$V63")"
msg 20261028T115930Z g-111@boxa "$(line g-111 grok FAIL | sed 's/^review: g-111@boxa /review: g-111@boxb /')" "$(u63 27)" >/dev/null
vnote 20261028T122000Z c-001@boxb "$(u63 26)" ok
run50 REVIEW_GO_NOW=$LATE; run50 REVIEW_GO_NOW=$LATE
grep -q "^VERDICT 2026-10-28T11:59:00Z $(u63 26) .* PASS " "$V63" && pass "71. setup: the older PASS got its row, with the time it was sent" || fail "71. setup: $(cat "$V63") out=$(tail -3 "$T/out")"
says63 "71. RED CONTROL: an older PASS verified after a newer FAIL -> the FAIL stands" "FAIL $(u63 27) g-111@boxb header"
reset; f="$(msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" "$(u63 28)")"; run REVIEW_GO_MSG="$f"
run REVIEW_GO_MSG="$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok FAIL)" "$(u63 29)")"; run REVIEW_GO_MSG="$f"; run
says63 "71. an older PASS read again after a newer FAIL -> the FAIL stands" "FAIL $(u63 29) g-111@boxa header"
# a FAIL whose row cannot be written is not logged as seen: the next tick writes it
reset; mkdir "$V63"; f="$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok FAIL)" "$(u63 30)")"
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 1 )) && [[ ! -s "$LOG" && $(holds) == 0 ]] && grep -q 'ERROR .*cannot be written' "$T/out" && pass "71. RED CONTROL: a FAIL row that cannot be written: an ERROR, not logged as seen" || fail "71. unwritable rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
rmdir "$V63"; run REVIEW_GO_MSG="$f"; refused "71. the next tick reads that FAIL again" $? 1 "REVIEW FAIL from g-111@boxa"
says63 "71. and its row is there" "FAIL $(u63 30) g-111@boxa header"

parts_end spl-review-go-land
