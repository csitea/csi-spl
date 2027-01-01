#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_review_split (SPL-8408; owner HUM-10, 2026-12-18): a
#          PRIO-01 change, or one over REVIEW_SPLIT_LINES (300) changed
#          lines, gets two R7 briefs, a CODE half and a TESTS half, one
#          queue row each; any other change keeps its one seat. A sandbox:
#          a bare origin with review branches of a known size, briefs in a
#          temp dir, do_spl_spawn_enqueue and do_spl_ask_put stubbed (they
#          log their env). No network, no hub, no live spool.
#     1. NEGATIVE CONTROL a priority-3 change of 10 lines -> one seat, the
#        brief byte-identical, no second brief
#     2. PRIO-01, 10 lines, dry run -> two seats planned, nothing written
#     3. PRIO-01 live -> the brief is the CODE half, <slug>-tests-r7.md the
#        TESTS half: Review-Half / Review-Pair / Review-Vendor after Head:,
#        the two-seat section naming the half, the other slug and the sha;
#        the rest of the brief kept; both read as review briefs
#        (spool_review_brief) and carry the GO rule
#     4. 301 changed lines at priority 3 -> two seats; 300 -> one
#     5. vendors by agy -> grok -> claude: a claude author -> agy + grok, an
#        agy author -> grok + claude, a grok author -> agy + claude, Kind
#        secret with a claude author -> grok + claude, secret with a grok
#        author -> claude twice
#     6. a brief already split -> not split again (rc 0, unchanged)
#     7. no Head: sha -> rc 1; a sha not here is fetched from its branch;
#        not here, no branch, priority 3 -> rc 1 (decide by hand); a -reviewer
#        slug -> <x>-tests-reviewer; a slug with neither -> <slug>-tests; a
#        Head: with no branch and a dispatch `Branch:` line -> fetched from it
#     8. REVIEW_SPLIT_ASK + DRY_RUN=0 -> the CODE seat on that ask, the
#        TESTS seat on a new ask (put with the brief's Task: as topic), two
#        enqueue calls; no SPAWN_CLASS -> rc 1 before any enqueue
#     9. RED CONTROL (R7 c-391 W1) no SPAWN_CLASS -> rc 1 with nothing written,
#        so the re-run WITH it splits and queues (on 0d6352be36 run 1 wrote
#        both briefs and run 2 was a silent no-op, 0 rows); a TESTS enqueue
#        that fails after the briefs are written -> rc 1 with the re-run
#        hint, and the re-run queues the same two rows (the same TESTS ask
#        id); the TESTS half with REVIEW_SPLIT_ASK -> rc 1, nothing queued
#    10. RED CONTROL (R7 c-376 W1) REVIEW_SPLIT_ASK + SPAWN_CLASS with
#        DRY_RUN=1 -> rc 0, nothing queued, both enqueue: lines printed
#    11. RED CONTROL (SPL-8942) the TESTS ask gets the R7 ask's discussion:
#        the hub row of REVIEW_SPLIT_ASK (a prefix) with discussion D -> the
#        TESTS put and enqueue carry ASK_DISCUSSION=D (on 46e00a21e9 both
#        carried none, so a P1 split queued its TESTS half at P3); no hub
#        discussion, the brief's Discussion: line -> that one; NEGATIVE
#        CONTROL none anywhere -> one WARN, both seats queued as before
#    12. RED CONTROL (SPL-8942 R7 W1) REVIEW_SPLIT_ASK an ambiguous prefix:
#        two hub rows match it -> neither one's discussion; the brief's
#        Discussion: line instead (on e9b01dfe36 the first row's won)
#    13. RED CONTROL (SPL-9277 R7 W1, W2, N1; red on 765b3c30f3) the texts on
#        whole test sets: the template looks a run up by head_sha, never with
#        `gh run list --commit` (gh 2.23 has no such flag); every text keeps
#        the selected tests/e2e files on the box; the template and the spec
#        start a run on a hosted runner, and (SPL-9608) give a csi-spl-orc
#        change express_full=true, never a run without its base
#    14. RED CONTROL (SPL-9501) a head that lacks a repair listed in <spool
#        root>/dispatch/review-base-needs -> rc 3 with one line, nothing
#        written, nothing queued: one seat, two seats, dry run and live, and
#        the re-queue of a brief split before
#    15. the head has the repair as an ancestor, or by patch-id only -> passes;
#        behind an unlisted test-only commit -> passes; NEGATIVE CONTROL the
#        same head with that commit listed -> rc 3
#    16. it fails open: no file or comments only (no WARN); a malformed line,
#        an unknown sha, a sha not on origin/master, no origin/master, a head
#        not here -> one WARN naming it, today's behaviour; a bad line does
#        not hide a good one; a last line with no newline counts
#    17. REVIEW_SPLIT_BASE_OK -> passes, `Review-Base: behind, <reason>` once in
#        the one-seat brief, both halves and a re-queued pair; a dry run or an
#        up-to-date head writes none
#    18. a repair not here yet is fetched with origin/master, then refused
#    19. SPL-9351: a seat the hub parked is named PARKED with the reason and its
#        ask, the other as queued, rc 0, never "OK queued both"; both parked
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
FUNC="${REVIEW_SPLIT_FUNC:-$PROJ_ROOT/src/bash/run/spl-review-split.func.sh}"
FEAT="$PROJ_ROOT/src/bash/features/spawn-agents"
G=(git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master)
B="$T/briefs"

"${G[@]}" init -q --bare "$T/origin.git"
"${G[@]}" clone -q "$T/origin.git" "$T/repo" 2>/dev/null
seq 1 400 >"$T/repo/a.txt" && "${G[@]}" -C "$T/repo" add a.txt && "${G[@]}" -C "$T/repo" commit -qm base
"${G[@]}" -C "$T/repo" push -q origin HEAD:master
# head <name> <changed lines>: a commit on origin/review/<name> off master changing that many lines; prints its sha
head_of() {
  "${G[@]}" -C "$T/repo" checkout -q -B "$1" origin/master
  seq 1 "$2" | sed 's/^/x/' >"$T/repo/b-$1.txt" && "${G[@]}" -C "$T/repo" add "b-$1.txt" && "${G[@]}" -C "$T/repo" commit -qm "$1"
  "${G[@]}" -C "$T/repo" push -q origin "HEAD:refs/heads/review/$1"
  "${G[@]}" -C "$T/repo" rev-parse HEAD
}
S10=$(head_of s10 10); S300=$(head_of s300 300); S301=$(head_of s301 301)
"${G[@]}" -C "$T/repo" checkout -q master
# brief <slug> <prio> <sha> <branch> [author] [kind]: an R7 brief as the template fills it
brief() {
  mkdir -p "$B"
  printf '# Lane brief: R7 of SPL-1 (%s): a fix, %s on review/%s (%s@boxa)\n\nIssue: SPL-1\nKind: %s\nPriority: %s\nAuthor: %s@boxa (x)\nHead: %s (branch origin/review/%s)\nTask: dispatch-r7-spl1\n\nFRESH session, read-only.\n\n## Scope\n1. the fix\n' \
    "PRIO-0$2" "$3" "$4" "${5:-c-222}" "${6:-specs_and_docs}" "$2" "${5:-c-222}" "$3" "$4" >"$B/$1.md"
}
# run [VAR=value]...: the action in a fresh bash; output in $T/out, rc returned
run() {
  # shellcheck disable=SC2016 # the script is single-quoted on purpose
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool" REVIEW_SPLIT_REPO="$T/repo" DRY_RUN=0 CALLS="$T/calls" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    spl_role_seat() { echo c-001; }
    do_spl_spawn_enqueue() { echo "enqueue ask=$ASK_ID place=$SPAWN_PLACE class=$SPAWN_CLASS" >>"$CALLS"; echo "enqueue disc=${ASK_DISCUSSION:-}" >>"$CALLS.disc"; SPAWN_ENQUEUE_PARKED=""; [[ " ${PARK_PLACES:-} " != *" $SPAWN_PLACE "* ]] || SPAWN_ENQUEUE_PARKED="$PARKED"; [[ "$SPAWN_PLACE" != "${FAIL_PLACE:-}" ]]; }
    do_spl_ask_put() { echo "put ask=$ASK_ID kind=$ASK_KIND from=$ASK_FROM topic=$ASK_TOPIC" >>"$CALLS"; echo "put disc=${ASK_DISCUSSION:-}" >>"$CALLS.disc"; }
    source "$0" || { echo "FATAL cannot source $0"; exit 97; }
    do_spl_review_split' "$FUNC" >"$T/out" 2>&1
}
is_review() { ( . "$FEAT/lib/review-scope.inc.sh" && spool_review_brief "$@" ) 2>/dev/null; }

# --- 1. one seat -----------------------------------------------------------------
brief c001-spl1-r7 3 "$S10" s10; cp "$B/c001-spl1-r7.md" "$T/orig"
run REVIEW_BRIEF="$B/c001-spl1-r7.md"; rc=$?
(( rc == 0 )) && grep -qx 'review-split: one seat (not PRIO-01, 10 changed lines, at most 300)' "$T/out" &&
  cmp -s "$T/orig" "$B/c001-spl1-r7.md" && [[ ! -e "$B/c001-spl1-tests-r7.md" ]] &&
  pass "1. NEGATIVE CONTROL: a priority-3 change of 10 lines keeps one seat, the brief byte-identical" ||
  fail "1. one seat rc=$rc out=$(cat "$T/out")"

# --- 2. PRIO-01, dry run --------------------------------------------------------------
rm -rf "$B"; brief c001-spl1-r7 1 "$S10" s10; cp "$B/c001-spl1-r7.md" "$T/orig"
run REVIEW_BRIEF="$B/c001-spl1-r7.md" DRY_RUN=1; rc=$?
(( rc == 0 )) && grep -qx 'review-split: two seats (PRIO-01, 10 changed lines): CODE agy:c001-spl1-r7, TESTS grok:c001-spl1-tests-r7' "$T/out" &&
  grep -q '^PLAN write' "$T/out" && cmp -s "$T/orig" "$B/c001-spl1-r7.md" && [[ ! -e "$B/c001-spl1-tests-r7.md" ]] &&
  pass "2. PRIO-01 dry run: two seats planned, nothing written" || fail "2. dry rc=$rc out=$(cat "$T/out")"

# --- 3. PRIO-01 live -----------------------------------------------------------------
run REVIEW_BRIEF="$B/c001-spl1-r7.md"; rc=$?
C="$B/c001-spl1-r7.md" TS="$B/c001-spl1-tests-r7.md"
hdr() { grep -A3 -m1 '^Head:' "$1" | tail -n 3 | paste -sd'|'; }
if (( rc == 0 )) && [[ "$(hdr "$C")" == "Review-Half: CODE|Review-Pair: c001-spl1-tests-r7|Review-Vendor: agy" &&
  "$(hdr "$TS")" == "Review-Half: TESTS|Review-Pair: c001-spl1-r7|Review-Vendor: grok" ]] &&
  grep -qF 'Your half: **CODE**. The other seat'"'"'s half: TESTS, placed as' "$C" && grep -qF '`c001-spl1-tests-r7`' "$C" &&
  grep -qF 'Your half: **TESTS**. The other seat'"'"'s half: CODE, placed as' "$TS" &&
  grep -qF "merge-base(origin/master, $S10)..$S10" "$TS" && grep -qxF 'PRIO-01, 10 changed lines.' "$C" &&
  diff <(grep -v '^Review-' "$C" | sed '/^## Two-seat review/,$d') <(cat "$T/orig"; echo) >/dev/null &&
  grep -qx "enqueue: SPAWN_PLACE=agy:c001-spl1-r7 (CODE half, the R7 ask)" "$T/out" &&
  grep -qx "enqueue: SPAWN_PLACE=grok:c001-spl1-tests-r7 (TESTS half, its own ask: one row per ask)" "$T/out" && [[ ! -s "$T/calls" ]]; then
  pass "3. PRIO-01: the CODE half in place, the TESTS half beside it, header lines after Head:, the section, two enqueue lines, nothing queued"
else fail "3. live rc=$rc out=$(cat "$T/out") code=$(hdr "$C") tests=$(hdr "$TS" 2>/dev/null)"; fi
[[ -s "$C" && -s "$TS" ]] && is_review "$C" && is_review "$TS" && pass "3. both halves read as review briefs" || fail "3. a half is no review brief"
GR='sends the change back; one PASS while the other seat has not reported'
grep -qF "$GR" "$C" && grep -qF "$GR" "$TS" && pass "3. both halves carry the GO rule" || fail "3. a half lacks the GO rule"

# --- 4. the line count -------------------------------------------------------------------
for c in "$S301:s301:two seats (301 changed lines over 300)" "$S300:s300:one seat (not PRIO-01, 300 changed lines, at most 300)"; do
  IFS=: read -r sha br want <<<"$c"
  rm -rf "$B"; brief c001-spl1-r7 3 "$sha" "$br"
  run REVIEW_BRIEF="$B/c001-spl1-r7.md"; rc=$?
  (( rc == 0 )) && grep -q "^review-split: $want" "$T/out" && pass "4. $br at priority 3: $want" || fail "4. $br rc=$rc out=$(cat "$T/out")"
done

# --- 5. vendors ----------------------------------------------------------------------------
for c in "a-333 specs_and_docs grok claude" "g-111 specs_and_docs agy claude" "c-222 secret grok claude" "g-111 secret claude claude" "c-222 orchestration grok claude"; do
  read -r au kd v1 v2 <<<"$c"
  rm -rf "$B"; brief c001-spl1-r7 1 "$S10" s10 "$au" "$kd"
  run REVIEW_BRIEF="$B/c001-spl1-r7.md" DRY_RUN=1
  grep -q "CODE $v1:c001-spl1-r7, TESTS $v2:c001-spl1-tests-r7\$" "$T/out" && pass "5. author $au, Kind $kd -> $v1 + $v2" ||
    fail "5. $au $kd: $(cat "$T/out")"
done

# --- 6. not split twice -----------------------------------------------------------------------
rm -rf "$B"; brief c001-spl1-r7 1 "$S10" s10; run REVIEW_BRIEF="$B/c001-spl1-r7.md"; cp "$B/c001-spl1-r7.md" "$T/split"
rm -f "$B/c001-spl1-tests-r7.md"; run REVIEW_BRIEF="$B/c001-spl1-r7.md"; rc=$?
(( rc == 0 )) && grep -q 'not split again' "$T/out" && cmp -s "$T/split" "$B/c001-spl1-r7.md" && [[ ! -e "$B/c001-spl1-tests-r7.md" ]] &&
  pass "6. a split brief is not split again" || fail "6. twice rc=$rc out=$(cat "$T/out")"

# --- 7. the head -------------------------------------------------------------------------------
rm -rf "$B"; brief c001-spl1-r7 1 "$S10" s10; sed -i '/^Head:/d' "$B/c001-spl1-r7.md"
run REVIEW_BRIEF="$B/c001-spl1-r7.md"; (( $? == 1 )) && grep -q "FATAL .* has no 'Head: <40-hex sha>' line" "$T/out" &&
  pass "7. no Head: line -> rc 1" || fail "7. no head: $(cat "$T/out")"
rm -rf "$B" "$T/repo2"; "${G[@]}" clone -q --no-local --single-branch --branch master "$T/origin.git" "$T/repo2" 2>/dev/null
"${G[@]}" -C "$T/repo2" cat-file -e "$S301^{commit}" 2>/dev/null && fail "7. fixture: the clone has the review sha" || true
brief c001-spl1-r7 3 "$S301" s301; run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_REPO="$T/repo2" DRY_RUN=1; rc=$?
(( rc == 0 )) && grep -q '^review-split: two seats (301 changed lines over 300)' "$T/out" && pass "7. a sha not here is fetched from its branch and counted" ||
  fail "7. fetch rc=$rc out=$(cat "$T/out")"
rm -rf "$B"; brief c001-spl1-r7 3 0123456789abcdef0123456789abcdef01234567 gone
run REVIEW_BRIEF="$B/c001-spl1-r7.md" DRY_RUN=1; (( $? == 1 )) && grep -q 'FATAL .* cannot be counted here' "$T/out" &&
  pass "7. not here, no branch, priority 3 -> rc 1, decide by hand" || fail "7. uncounted: $(cat "$T/out")"
rm -rf "$B" "$T/repo3"; "${G[@]}" clone -q --no-local --single-branch --branch master "$T/origin.git" "$T/repo3" 2>/dev/null
brief c001-spl1-r7 3 "$S301" s301; sed -i 's/^Head: \([0-9a-f]*\).*/Head: \1 (round 1)\nBranch: review\/s301/' "$B/c001-spl1-r7.md"
run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_REPO="$T/repo3" DRY_RUN=1; rc=$?
(( rc == 0 )) && grep -qx 'Branch: review/s301' "$B/c001-spl1-r7.md" && grep -q '^review-split: two seats (301 changed lines over 300)' "$T/out" &&
  pass "7. a Head: with no branch is fetched from the dispatch Branch: line" || fail "7. Branch: rc=$rc out=$(cat "$T/out")"
for c in "c001-x-agy-reviewer:c001-x-agy-tests-reviewer" "c001-x:c001-x-tests"; do
  rm -rf "$B"; brief "${c%%:*}" 1 "$S10" s10; run REVIEW_BRIEF="$B/${c%%:*}.md"
  [[ -s "$B/${c#*:}.md" ]] && pass "7. slug ${c%%:*} -> TESTS ${c#*:}" || fail "7. slug ${c%%:*}: $(ls "$B")"
done

# --- 8. queued ------------------------------------------------------------------------------
rm -rf "$B"; brief c001-spl1-r7 1 "$S10" s10; : >"$T/calls"
run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=feature; rc=$?
mapfile -t calls <"$T/calls"
if (( rc == 0 )) && [[ ${#calls[@]} == 3 && "${calls[0]}" == "enqueue ask=8a70dfd7 place=agy:c001-spl1-r7 class=feature" ]] &&
  [[ "${calls[1]}" =~ ^put\ ask=([0-9a-f-]{36})\ kind=task\ from=c-001\ topic=dispatch-r7-spl1$ ]] &&
  [[ "${calls[2]}" == "enqueue ask=${BASH_REMATCH[1]} place=grok:c001-spl1-tests-r7 class=feature" ]]; then
  pass "8. REVIEW_SPLIT_ASK: CODE on the R7 ask, TESTS on a new ask put with the brief's Task:, one row each"
else fail "8. queue rc=$rc calls=$(cat "$T/calls") out=$(tail -3 "$T/out")"; fi
rm -rf "$B"; brief c001-spl1-r7 1 "$S10" s10; : >"$T/calls"
run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=; rc=$?
(( rc == 1 )) && [[ ! -s "$T/calls" ]] && grep -q 'FATAL REVIEW_SPLIT_ASK needs SPAWN_CLASS' "$T/out" &&
  pass "8. REVIEW_SPLIT_ASK with no SPAWN_CLASS -> rc 1, nothing queued" || fail "8. no class rc=$rc calls=$(cat "$T/calls")"

# --- 9. a failed queue is re-run as it was -----------------------------------------------------
rm -rf "$B"; brief c001-spl1-r7 1 "$S10" s10; cp "$B/c001-spl1-r7.md" "$T/orig"; : >"$T/calls"
run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=; rc1=$?
w1="$(cmp -s "$T/orig" "$B/c001-spl1-r7.md" && [[ ! -e "$B/c001-spl1-tests-r7.md" ]] && echo none || echo written)"
run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=feature; rc2=$?
mapfile -t calls <"$T/calls"
(( rc1 == 1 && rc2 == 0 )) && [[ "$w1" == none && ${#calls[@]} == 3 && "${calls[0]}" == "enqueue ask=8a70dfd7 place=agy:c001-spl1-r7 class=feature" ]] &&
  grep -q '^Review-Half: CODE' "$B/c001-spl1-r7.md" && [[ -s "$B/c001-spl1-tests-r7.md" ]] &&
  pass "9. RED CONTROL: no SPAWN_CLASS writes nothing (rc 1), the re-run with it splits and queues both seats" ||
  fail "9. retry rc1=$rc1 rc2=$rc2 run1=$w1 calls=$(cat "$T/calls") out=$(tail -3 "$T/out")"
rm -rf "$B"; brief c001-spl1-r7 1 "$S10" s10; : >"$T/calls"
run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=feature FAIL_PLACE=grok:c001-spl1-tests-r7; rc1=$?
grep -q 'FATAL the briefs are written, not queued: run again' "$T/out"; hint=$?
mapfile -t first <"$T/calls"; : >"$T/calls"
run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=feature; rc2=$?
mapfile -t calls <"$T/calls"
(( rc1 == 1 && hint == 0 && rc2 == 0 )) && [[ ${#first[@]} == 3 && "${calls[*]}" == "${first[*]}" ]] &&
  grep -q 'is split already: queueing its two seats' "$T/out" &&
  pass "9. a TESTS enqueue failing after the write -> rc 1 + re-run hint; the re-run queues the same two rows, the same TESTS ask" ||
  fail "9. requeue rc1=$rc1 hint=$hint rc2=$rc2 first=${first[*]} calls=${calls[*]} out=$(tail -3 "$T/out")"
: >"$T/calls"; run REVIEW_BRIEF="$B/c001-spl1-tests-r7.md" REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=feature; rc=$?
(( rc == 1 )) && [[ ! -s "$T/calls" ]] && grep -q 'FATAL .* is the TESTS half: queue the pair with REVIEW_BRIEF set to its CODE half' "$T/out" &&
  pass "9. the TESTS half with REVIEW_SPLIT_ASK -> rc 1, nothing queued" || fail "9. tests half rc=$rc calls=$(cat "$T/calls") out=$(cat "$T/out")"

# --- 10. a dry run never queues ---------------------------------------------------------------------
rm -rf "$B"; brief c001-spl1-r7 1 "$S10" s10; : >"$T/calls"
run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=feature DRY_RUN=1; rc=$?
(( rc == 0 )) && [[ ! -s "$T/calls" ]] && grep -qx "enqueue: SPAWN_PLACE=agy:c001-spl1-r7 (CODE half, the R7 ask)" "$T/out" &&
  grep -qx "enqueue: SPAWN_PLACE=grok:c001-spl1-tests-r7 (TESTS half, its own ask: one row per ask)" "$T/out" &&
  pass "10. RED CONTROL: REVIEW_SPLIT_ASK + SPAWN_CLASS in a dry run -> rc 0, nothing queued, both enqueue: lines" ||
  fail "10. dry ask rc=$rc calls=$(cat "$T/calls") out=$(cat "$T/out")"

# --- 11. the TESTS ask carries the R7 ask's discussion (SPL-8942) -----------------------------------
D=6bedcfb8-1111-4222-8333-444455556666 D2=59f725e4-08ca-4e6e-8490-1902a708eba3
ROWS='[{"ask_id":"0000aaaa-0000-0000-0000-000000000000","discussion":"'$D2'"},{"ask_id":"8a70dfd7-0000-0000-0000-000000000001","discussion":"'$D'"}]'
rm -rf "$B"; brief c001-spl1-r7 1 "$S10" s10; : >"$T/calls"; : >"$T/calls.disc"
run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=feature ASKS_ROWS="$ROWS"; rc=$?
mapfile -t calls <"$T/calls"; mapfile -t discs <"$T/calls.disc"
(( rc == 0 )) && [[ ${#calls[@]} == 3 && "${discs[*]}" == "enqueue disc= put disc=$D enqueue disc=$D" ]] && ! grep -q '^WARN no discussion' "$T/out" &&
  pass "11. RED CONTROL: the R7 ask's hub discussion D -> the TESTS put and enqueue carry ASK_DISCUSSION=D" ||
  fail "11. hub disc rc=$rc discs=${discs[*]} calls=${calls[*]} out=$(tail -3 "$T/out")"
rm -rf "$B"; brief c001-spl1-r7 1 "$S10" s10; sed -i "s/^Task:.*/&\nDiscussion: $D2/" "$B/c001-spl1-r7.md"; : >"$T/calls"; : >"$T/calls.disc"
run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=feature ASKS_ROWS='[{"ask_id":"8a70dfd7-0000-0000-0000-000000000001","discussion":""}]'; rc=$?
mapfile -t discs <"$T/calls.disc"
(( rc == 0 )) && [[ "${discs[*]}" == "enqueue disc= put disc=$D2 enqueue disc=$D2" ]] &&
  pass "11. no hub discussion: the brief's Discussion: line -> the TESTS ask's" || fail "11. brief disc rc=$rc discs=${discs[*]} out=$(tail -3 "$T/out")"
rm -rf "$B"; brief c001-spl1-r7 1 "$S10" s10; : >"$T/calls"; : >"$T/calls.disc"
run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=feature; rc=$?
mapfile -t calls <"$T/calls"; mapfile -t discs <"$T/calls.disc"
(( rc == 0 )) && [[ ${#calls[@]} == 3 && "${calls[0]}" == "enqueue ask=8a70dfd7 place=agy:c001-spl1-r7 class=feature" &&
  "${calls[2]}" =~ ^enqueue\ ask=[0-9a-f-]{36}\ place=grok:c001-spl1-tests-r7\ class=feature$ && "${discs[*]}" == "enqueue disc= put disc= enqueue disc=" ]] &&
  [[ "$(grep -c '^WARN no discussion on ask 8a70dfd7' "$T/out")" == 1 ]] &&
  pass "11. NEGATIVE CONTROL: no discussion anywhere -> one WARN, both seats queued as before" ||
  fail "11. none rc=$rc discs=${discs[*]} calls=${calls[*]} out=$(cat "$T/out")"

# --- 12. an ambiguous ask prefix reads no hub discussion (SPL-8942 R7 W1) ---------------------------
D3=0d3c1f00-2222-4333-8444-555566667777
ROWS='[{"ask_id":"8a70dfd7-0000-0000-0000-000000000001","discussion":"'$D'"},{"ask_id":"8a70dfd7-0000-0000-0000-000000000002","discussion":"'$D2'"}]'
rm -rf "$B"; brief c001-spl1-r7 1 "$S10" s10; sed -i "s/^Task:.*/&\nDiscussion: $D3/" "$B/c001-spl1-r7.md"; : >"$T/calls"; : >"$T/calls.disc"
run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=feature ASKS_ROWS="$ROWS"; rc=$?
mapfile -t discs <"$T/calls.disc"
(( rc == 0 )) && [[ "${discs[*]}" == "enqueue disc= put disc=$D3 enqueue disc=$D3" ]] &&
  pass "12. RED CONTROL: an ask prefix two hub rows match -> neither's discussion, the brief's Discussion: line" ||
  fail "12. ambiguous rc=$rc discs=${discs[*]} out=$(tail -3 "$T/out")"

# --- 13. the texts on whole test sets (SPL-9277 R7 W1, W2, N1) ---------------------------------------
A13="$PROJ_ROOT/src/bash/run/assets/spl-review-split" SPEC13="$APP_ROOT/csi-spl-doc/specs/206-delivery-throughput/two-reviewer-split.md"
TPL13="$A13/r7-brief-template.md"
flat13() { tr -s ' \n' ' ' <"$1"; }
# shellcheck disable=SC2016 # literal text of the template
grep -qF "gh api 'repos/{owner}/{repo}/actions/workflows/10_ci-quality.yml/runs?head_sha={{SHA}}'" "$TPL13" &&
  ! flat13 "$TPL13" | grep -E 'gh run list [^`]*--commit' >/dev/null &&
  pass "13. RED CONTROL W1: the template finds the run by head_sha, no gh run list --commit" || fail "13. W1: the template's run lookup"
BOX13="$(flat13 "$TPL13" | sed -n 's/.*Run on the box only\(.*\)A whole module suite.*/\1/p')"
[[ "$BOX13" == *'`tests/e2e/` file the line check selects'* ]] &&
  pass "13. RED CONTROL W2: the template keeps the selected e2e files on the box" || fail "13. W2: the template's box part: $BOX13"
for f13 in "$FEAT/assets/seed-review-split.txt" "$A13/two-seat.md" "$SPEC13"; do
  flat13 "$f13" | grep -E '[Oo]n the box.*(e2e files? the line check selects|tests/e2e/ file the line check selects)' >/dev/null &&
    pass "13. W2: ${f13##*/} says the same" || fail "13. W2: ${f13##*/} does not keep the e2e files on the box"
done
for f13 in "$TPL13" "$SPEC13"; do
  n13="$(flat13 "$f13" | grep -oE 'gh workflow run 10_ci-quality\.yml[^`]*`' | grep -cvF -- "-f runner='\"ubuntu-latest\"'")"
  flat13 "$f13" | grep -F 'gh workflow run 10_ci-quality.yml' >/dev/null && [[ "$n13" == 0 ]] &&
    pass "13. RED CONTROL N1: ${f13##*/} starts the run on a hosted runner" || fail "13. N1: ${f13##*/}: $n13 start(s) with no runner"
  x13="$(flat13 "$f13" | grep -oE '[^.]*touches `?csi-spl-orc`?[^.]*\.')"
  [[ "$x13" == *"-f express_full=true"* && "$x13" != *leave* && "$x13" != *unless* ]] &&
    pass "13. RED CONTROL SPL-9608: ${f13##*/} starts a csi-spl-orc change with express_full" || fail "13. SPL-9608: ${f13##*/}: $x13"
done

# --- 14. a head that lacks a listed repair (SPL-9501) ------------------------------------------------
NEEDS="$T/spool/dispatch/review-base-needs"; mkdir -p "${NEEDS%/*}"
# master_commit <file> <subject>: one commit on origin/master; prints its sha
master_commit() {
  "${G[@]}" -C "$T/repo" checkout -q -B master origin/master
  echo "$2" >"$T/repo/$1" && "${G[@]}" -C "$T/repo" add "$1" && "${G[@]}" -C "$T/repo" commit -qm "$2"
  "${G[@]}" -C "$T/repo" push -q origin HEAD:master
  "${G[@]}" -C "$T/repo" rev-parse HEAD
}
FIX=$(master_commit t-date.txt "the date test repair"); OTHER=$(master_commit t-other.txt "another test only")
HAS=$(head_of has 10)
# the repair by patch-id only: cherry-picked onto the old head, another sha
"${G[@]}" -C "$T/repo" checkout -q -B picked "$S10" && "${G[@]}" -C "$T/repo" cherry-pick "$FIX" >/dev/null 2>&1
PICKED=$("${G[@]}" -C "$T/repo" rev-parse HEAD); "${G[@]}" -C "$T/repo" push -q origin HEAD:refs/heads/review/picked
"${G[@]}" -C "$T/repo" checkout -q master
Q=(REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=feature)
fresh() { rm -rf "$B"; brief c001-spl1-r7 "$@"; cp "$B/c001-spl1-r7.md" "$T/orig"; : >"$T/calls"; }
untouched() { cmp -s "$T/orig" "$B/c001-spl1-r7.md" && [[ "$(ls "$B")" == c001-spl1-r7.md && ! -s "$T/calls" ]]; }
refused() { [[ "$(grep -c "^review-split: head ${S10:0:12} lacks ${FIX:0:7}.* (the date test repair), .*: broke on 25 December\. Way out: rebase the branch on origin/master" "$T/out")" == 1 ]]; }
printf '# repairs every head needs\n\n%s broke on 25 December\n' "$FIX" >"$NEEDS"
for c in "3 1 one seat, dry run" "3 0 one seat, live" "1 1 two seats, dry run" "1 0 two seats, live"; do
  read -r prio dry what <<<"$c"
  fresh "$prio" "$S10" s10; run "${Q[@]}" DRY_RUN="$dry"; rc=$?
  (( rc == 3 )) && refused && untouched && pass "14. RED CONTROL: $what: rc 3, one line, nothing written or queued" ||
    fail "14. $what rc=$rc calls=$(cat "$T/calls") out=$(cat "$T/out")"
done
mv "$NEEDS" "$T/needs"; fresh 1 "$S10" s10; run REVIEW_BRIEF="$B/c001-spl1-r7.md"; mv "$T/needs" "$NEEDS"
cp -r "$B" "$T/pair"; : >"$T/calls"; run "${Q[@]}"; rc=$?
(( rc == 3 )) && refused && diff -r "$T/pair" "$B" >/dev/null && [[ -s "$B/c001-spl1-tests-r7.md" && ! -s "$T/calls" ]] &&
  pass "14. RED CONTROL: the re-queue of a brief split before: rc 3, nothing written or queued" ||
  fail "14. re-queue rc=$rc calls=$(cat "$T/calls") out=$(cat "$T/out")"

# --- 15. the head has it, or lacks only an unlisted commit ----------------------------------------------
"${G[@]}" -C "$T/repo" merge-base --is-ancestor "$FIX" "$PICKED" && fail "15. fixture: the picked head descends from the repair"
for c in "$HAS:has:the repair is an ancestor" "$PICKED:picked:the repair is there by patch-id only, behind an unlisted test-only commit"; do
  IFS=: read -r sha br what <<<"$c"
  fresh 1 "$sha" "$br"; run "${Q[@]}"; rc=$?
  (( rc == 0 )) && [[ "$(wc -l <"$T/calls")" == 3 ]] && ! grep -qE 'lacks|WARN .*(review-base-needs|compared)' "$T/out" && ! grep -q '^Review-Base:' "$B"/*.md &&
    pass "15. $what: passes, both seats queued" || fail "15. $what rc=$rc out=$(cat "$T/out")"
done
echo "$OTHER now listed" >"$NEEDS"; fresh 1 "$PICKED" picked; run "${Q[@]}"; rc=$?
(( rc == 3 )) && untouched && grep -q "lacks ${OTHER:0:7}" "$T/out" && pass "15. NEGATIVE CONTROL: the same head with that commit listed: rc 3" ||
  fail "15. listed rc=$rc out=$(cat "$T/out")"

# --- 16. it fails open --------------------------------------------------------------------------------
# open <what> <WARN regex or -> [VAR=value]...: the priority-3 head goes on as one seat, with one such WARN or none
open() {
  local what="$1" want="$2" n rc; shift 2
  fresh 3 "$S10" s10; run REVIEW_BRIEF="$B/c001-spl1-r7.md" "$@"; rc=$?; n="$(grep -c '^WARN' "$T/out")"
  if (( rc == 0 )) && untouched && grep -q '^review-split: one seat' "$T/out" &&
    { [[ "$want" == - && "$n" == 0 ]] || { [[ "$want" != - && "$n" == 1 ]] && grep -qE "^WARN .*$want" "$T/out"; }; }; then pass "16. $what"
  else fail "16. $what rc=$rc warns=$n out=$(cat "$T/out")"; fi
}
UNK=0123456789abcdef0123456789abcdef01234567
rm -f "$NEEDS"; open "no file: no rule, no WARN" -
printf '# %s x\n\n  \n  # y\n' "$FIX" >"$NEEDS"; open "comments and empty lines only: no WARN" -
for l in "${FIX:0:12} short" "$FIX" "x$FIX glued" "${FIX}0 41 digits" "see $FIX here"; do
  printf '%s\n' "$l" >"$NEEDS"; open "malformed line '$l': one WARN" "skipped: '$l'"
done
echo "$UNK gone" >"$NEEDS"; open "an unknown sha: one WARN" "$UNK is not on origin/master"
echo "$S300 a branch commit" >"$NEEDS"; open "a sha that is not on origin/master: one WARN" "$S300 is not on origin/master"
echo "$FIX broke" >"$NEEDS"
"${G[@]}" clone -q --no-local "$T/origin.git" "$T/repo4" 2>/dev/null; "${G[@]}" -C "$T/repo4" fetch -q origin review/s10
"${G[@]}" -C "$T/repo4" remote set-url origin "$T/none.git"; "${G[@]}" -C "$T/repo4" update-ref -d refs/remotes/origin/master
fresh 1 "$S10" s10; run "${Q[@]}" REVIEW_SPLIT_REPO="$T/repo4" DRY_RUN=1; rc=$?
(( rc == 0 )) && grep -q '^review-split: two seats' "$T/out" && [[ "$(grep -c '^WARN' "$T/out")" == 1 ]] && grep -q "^WARN 'origin/master' cannot be read" "$T/out" &&
  pass "16. no origin/master: one WARN, two seats as before" || fail "16. no master rc=$rc out=$(cat "$T/out")"
fresh 1 "$UNK" gone; run "${Q[@]}" DRY_RUN=1; rc=$?
(( rc == 0 )) && grep -q '^review-split: two seats' "$T/out" && [[ "$(grep -c '^WARN' "$T/out")" == 1 ]] && grep -q "^WARN '$UNK' cannot be read" "$T/out" &&
  pass "16. a head that is not here: one WARN, two seats as before" || fail "16. no head rc=$rc out=$(cat "$T/out")"
printf 'junk\n%s gone\n%s broke on 25 December' "$UNK" "$FIX" >"$NEEDS"; fresh 1 "$S10" s10; run "${Q[@]}"; rc=$?
(( rc == 3 )) && refused && untouched && [[ "$(grep -c '^WARN' "$T/out")" == 2 ]] &&
  pass "16. two bad lines do not hide a good last line with no newline: rc 3" || fail "16. mixed rc=$rc out=$(cat "$T/out")"

# --- 17. the holder goes on ---------------------------------------------------------------------------
echo "$FIX broke on 25 December" >"$NEEDS"; OK='the author is & gone, a\b'
stamps() { grep -c '^Review-Base:' "$1"; }
stamped() { [[ "$(stamps "$1")" == 1 ]] && grep -qxF "Review-Base: behind, $OK" "$1"; }
for i in first second; do
  [[ $i == second ]] || fresh 3 "$S10" s10
  run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_BASE_OK="$OK"; rc=$?
  (( rc == 0 )) && refused && stamped "$B/c001-spl1-r7.md" && cmp -s <(grep -v '^Review-Base:' "$B/c001-spl1-r7.md") "$T/orig" &&
    grep -qF "Review-Base: behind, $OK" "$T/out" && pass "17. one seat, $i run: goes on, the reason printed and once in the brief" ||
    fail "17. one seat $i rc=$rc out=$(cat "$T/out") brief=$(cat "$B/c001-spl1-r7.md")"
done
fresh 1 "$S10" s10; run "${Q[@]}" REVIEW_SPLIT_BASE_OK="$OK"; rc=$?
(( rc == 0 )) && stamped "$C" && stamped "$TS" && [[ "$(wc -l <"$T/calls")" == 3 && "$(hdr "$C")" == Review-Half:\ CODE* ]] &&
  pass "17. two seats: both halves carry the line, both queued" || fail "17. two seats rc=$rc out=$(cat "$T/out")"
rm -rf "$B"; cp -r "$T/pair" "$B"; : >"$T/calls"; run "${Q[@]}" REVIEW_SPLIT_BASE_OK="$OK"; rc=$?
(( rc == 0 )) && stamped "$C" && stamped "$TS" && [[ "$(wc -l <"$T/calls")" == 3 ]] &&
  pass "17. the re-queue: both halves carry the line, both queued" || fail "17. re-queue rc=$rc out=$(cat "$T/out")"
fresh 3 "$S10" s10; run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_BASE_OK="$OK" DRY_RUN=1; rc=$?
(( rc == 0 )) && untouched && pass "17. a dry run writes no line" || fail "17. dry rc=$rc out=$(cat "$T/out")"
fresh 3 "$HAS" has; run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_BASE_OK="$OK"; rc=$?
(( rc == 0 )) && untouched && pass "17. an up-to-date head gets no line" || fail "17. current rc=$rc out=$(cat "$T/out")"

# --- 18. a repair landed since this checkout's last fetch ------------------------------------------------
"${G[@]}" clone -q --no-local "$T/origin.git" "$T/repo5" 2>/dev/null; NEW=$(master_commit t-new.txt "a new repair")
"${G[@]}" -C "$T/repo5" cat-file -e "$NEW^{commit}" 2>/dev/null && fail "18. fixture: the clone has the new repair"
echo "$NEW landed just now" >"$NEEDS"; fresh 3 "$HAS" has; run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_REPO="$T/repo5"; rc=$?
(( rc == 3 )) && untouched && grep -q "lacks ${NEW:0:7}" "$T/out" && pass "18. a repair not here yet is fetched, then refused" ||
  fail "18. fetch rc=$rc out=$(cat "$T/out")"

# --- 19. a seat the hub parked (SPL-9351) ------------------------------------------------------------
W="its discussion 3830d600-3a38-4278-81d6-1c88a494d056 is archived: parked until it is unarchived"
rm -f "$T/spool/dispatch/review-base-needs"
CS=agy:c001-spl1-r7 TE=grok:c001-spl1-tests-r7
for c in "$CS|PARKED: $W|queued" "$TE|queued|PARKED: $W" "$CS $TE|PARKED: $W|PARKED: $W"; do
  IFS='|' read -r pl w1 w2 <<<"$c"
  rm -rf "$B"; brief c001-spl1-r7 1 "$S10" s10; : >"$T/calls"
  run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=feature PARK_PLACES="$pl" PARKED="$W"; rc=$?
  id="$(sed -nE 's/^put ask=([^ ]+).*/\1/p' "$T/calls")"
  (( rc == 0 )) && grep -qF "WARN not both seats are in the queue: CODE $CS on ask 8a70dfd7 $w1; TESTS $TE on ask $id $w2. A parked" "$T/out" &&
    ! grep -q 'OK queued' "$T/out" && [[ "$(grep -c '^enqueue' "$T/calls")" == 2 ]] && pass "19. parked: $pl" || fail "19. $pl rc=$rc out=$(tail -3 "$T/out")"
done
run REVIEW_BRIEF="$B/c001-spl1-r7.md" REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=feature SPAWN_ENQUEUE_PARKED=stale
grep -q "^OK queued both seats: $CS on ask 8a70dfd7, $TE on ask $id$" "$T/out" && pass "19. control: both queued, as before, on the same two asks" || fail "19. control: $(tail -3 "$T/out")"

echo "spl-review-split: ${fails} failure(s)"
[ "$fails" -eq 0 ]
