#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the fixed 5-line author summary (spec 208 part 9, SPL-9262) on a
# fixture repo in a temp dir.
#   A. spl_author_summary_check / do_spl_author_summary_check:
#      1. a valid block PASSes; RED CONTROLS: a missing `3. Blast radius:`
#         FAILs, an invalid risk tier FAILs, a line still holding the
#         template's <...> FAILs, no block at all FAILs naming all 5 lines
#      2. the tier against the part 10 classifier (a stub spl_risk_tier):
#         equal -> OK "= the part 10 classifier"; different -> FAIL; the
#         classifier cannot read the change -> FAIL (never read as low); no
#         classifier file -> OK "not cross-checked"
#      3. the block is one, contiguous, in order and unquoted: a <...> with
#         words round it or twice in a value, a whitespace-only value, words
#         after the tier, a `>`-quoted block, lines out of order or twice, a
#         blank or other line inside, a second block all FAIL; CONTROL: a
#         valid block with text round it and a quoted one beside it PASSes
#   B. do_spl_review_ready refuses BEFORE READY: no summary file, or one with
#      a missing line -> rc 2, no gate call, the block to fill printed with
#      line 1 = the touched files; a valid one -> rc 0, after the self-check
#      line the 5-line block, line 1 and line 4 (the self-check) filled
#      A re-review with the fix-only gate: the summary is of the WHOLE change
#      (line 1, the tier), the gate of the fix alone; the enqueue takes the
#      same block. A faulty shape in the file is refused, never put in order.
#      More than 6 files: "+N more"; a `&` or a backslash stays as it is
#   C. the R7 enqueue check (spl_spawn_q_enqueue_author_summary):
#      a -reviewer brief with a valid block -> queued; with a bad block ->
#      refused naming the missing line; no block and a head that carries the
#      check -> refused; no block and a head made before part 9 (an old
#      READY) -> queued, INFO line; no block and an Author: line that names
#      no READY msg, or no Author: line (a post-land docs seat, a plan review)
#      -> queued, INFO line; a Head: sha not in this checkout or no Head: line
#      -> no block is let through with an INFO line, a bad block is refused;
#      a -tests-r7 slug is an R7 seat; a non-review slug -> not read.
#      The call from the enqueue itself: spl-spawn-queue-holds.tst.sh case 51
#  RED on master: spl-author-summary-check.func.sh does not exist, and
#  do_spl_review_ready runs (rc 0) with no summary.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
export REVIEW_READY_LAST="$T/review-ready-last" SPOOL_TEST=1 SPOOL_ROOT="$T/spool"
do_log() { echo "$*"; }
CHK="$PROJ_ROOT/src/bash/run/spl-author-summary-check.func.sh"
[[ -r "$CHK" ]] || { echo "FAIL: $CHK is missing"; exit 1; }
# shellcheck source=/dev/null
source "$CHK"

good=$'Author-Summary:\n1. What changed: a.sh\n2. Why: SPL-1 goal\n3. Blast radius: orc only\n4. Proof: a.tst.sh rc 0\n5. Risk tier: medium'
chk() { out="$(spl_author_summary_check "$@")"; rc=$?; }

# A1
chk "$good"
[[ $rc == 0 && "$out" == "OK author-summary 5/5, tier medium not cross-checked (no head given)" ]] \
  && pass "A1. a valid block PASSes" || fail "A1 valid: rc=$rc out=$out"
chk "$(grep -v '^3\.' <<<"$good")"
[[ $rc == 1 && "$out" == "FAIL author-summary: 3. Blast radius: (missing or empty)" ]] \
  && pass "A1. RED CONTROL: a missing 3. Blast radius: FAILs" || fail "A1 no 3: rc=$rc out=$out"
chk "${good/medium/severe}"
[[ $rc == 1 && "$out" == *"5. Risk tier: 'severe' is not low, medium or high"* ]] \
  && pass "A1. RED CONTROL: an invalid risk tier FAILs" || fail "A1 tier: rc=$rc out=$out"
chk "${good/SPL-1 goal/<issue key + root cause or goal>}"
[[ $rc == 1 && "$out" == *"2. Why: (still the template's"* ]] \
  && pass "A1. RED CONTROL: a template placeholder FAILs" || fail "A1 placeholder: rc=$rc out=$out"
chk "1. What changed: a.sh"
[[ $rc == 1 && "$out" == *"no Author-Summary: block"*"5. Risk tier:"* ]] \
  && pass "A1. RED CONTROL: no block FAILs, naming all 5 lines" || fail "A1 none: rc=$rc out=$out"
# A3: the shapes a bad block can take
bad() {  # <name> <text> <part of the FAIL line>
  chk "$2"
  [[ $rc == 1 && "$out" == "FAIL author-summary: "*"$3"* ]] && pass "A3. RED CONTROL: $1 FAILs" || fail "A3 $1: rc=$rc out=$out"
}
bad "a placeholder with words round it" "${good/SPL-1 goal/see <issue key> here}" "2. Why: (still the template's <issue key>)"
bad "two placeholders on line 5" "${good/medium/<a> and <b>}" "5. Risk tier: (still the template's <a>)"
bad "words after the tier" "${good/medium/low because docs}" "5. Risk tier: 'low because docs' is not low, medium or high"
bad "a whitespace-only value" "${good/orc only/$' \t '}" "3. Blast radius: (missing or empty)"
quoted="$(sed 's/^/> /' <<<"$good")"
bad "a quoted block alone" "$quoted" "no Author-Summary: block"
bad "a quoted block before an incomplete one" "$quoted"$'\n\n'"$(grep -v '^3\.' <<<"$good")" "3. Blast radius: (missing or empty)"
bad "lines in the order 5,3,1,4,2" "Author-Summary:"$'\n'"$(for n in 5 3 1 4 2; do grep "^$n\." <<<"$good"; done)" "line 3. is out of order or there twice"
bad "a line that is there twice" "${good/$'\n3.'/$'\n2. Why: SPL-2\n3.'}" "line 2. is out of order or there twice"
bad "an incomplete block completed by a second one" "$(head -n 3 <<<"$good")"$'\n\nsome prose\n\nAuthor-Summary:\n'"$(tail -n 3 <<<"$good")" "a second Author-Summary: block"
bad "a second complete block" "$good"$'\n\n'"$good" "a second Author-Summary: block"
bad "a blank line inside the block" "${good/$'\n4.'/$'\n\n4.'}" "4. Proof: (missing or empty)"
bad "another line inside the block" "${good/$'\n4.'/$'\nprose\n4.'}" "4. Proof: (missing or empty)"
chk "# READY"$'\n\n'"$quoted"$'\n\n'"$good"$'\n\n1. a numbered list\n2. of the brief'
[[ $rc == 0 ]] && pass "A3. CONTROL: a valid block between other text, a quoted block and a list PASSes" || fail "A3 control: rc=$rc out=$out"
printf '%s\n' "$good" >"$T/good.md"
out="$(AUTHOR_SUMMARY_FILE="$T/good.md" do_spl_author_summary_check)" && [[ "$out" == "OK author-summary 5/5"* ]] \
  && pass "A1. the action reads AUTHOR_SUMMARY_FILE" || fail "A1 action: $out"

# the fixture repo: master, then a lane commit
R="$T/repo"
g() { git -C "$R" -c user.name=t -c user.email=t@example.com "$@"; }
mkdir -p "$R/csi-spl-iac" "$R/doc"; git -C "$R" init -q -b master
echo keep >"$R/csi-spl-iac/README.md"; g add -A; g commit -qm base
g checkout -q -b lane; echo x >"$R/doc/x.md"; g add -A; g commit -qm lane

# A2: a stub classifier, its answer in $T/tier (rc 1 when the file says fail)
printf 'spl_risk_tier() { cat >"%s/paths"; t="$(cat "%s/tier")"; [[ "$t" != fail ]] || return 1; echo "$t"; }\n' "$T" "$T" >"$T/classifier.sh"
cls() { echo "$1" >"$T/tier"; out="$(AUTHOR_SUMMARY_CLASSIFIER="$T/classifier.sh" spl_author_summary_check "$good" "$R" lane master)"; rc=$?; }
cls medium
[[ $rc == 0 && "$out" == *"tier medium = the part 10 classifier"* && "$(cat "$T/paths")" == "doc/x.md" ]] \
  && pass "A2. tier equal to the classifier's (fed the change's paths) PASSes" || fail "A2 equal: rc=$rc out=$out"
cls high
[[ $rc == 1 && "$out" == *"'medium', but the part 10 classifier reads 'high'"* ]] \
  && pass "A2. RED CONTROL: a tier the classifier contradicts FAILs" || fail "A2 differ: rc=$rc out=$out"
cls fail
[[ $rc == 1 && "$out" == *"could not read the change"*"never read as low"* ]] \
  && pass "A2. RED CONTROL: a classifier that cannot read the change FAILs" || fail "A2 unread: rc=$rc out=$out"
out="$(AUTHOR_SUMMARY_CLASSIFIER="$T/absent.sh" spl_author_summary_check "$good" "$R" lane master)"; rc=$?
[[ $rc == 0 && "$out" == *"not cross-checked (no part 10 classifier on this tree)"* ]] \
  && pass "A2. no classifier: PASS, said not cross-checked" || fail "A2 absent: rc=$rc out=$out"

# B: do_spl_review_ready on the lane, a gate that records its calls
printf '#!/usr/bin/env bash\necho "call base=$PRE_PUSH_BASE" >>"$GATE_CALLS"\necho "PRE_PUSH_PLAN mode=fast tier=$PRE_PUSH_TIER parts=hygiene"\n' >"$T/gate.sh"
rr() {  # <summary file> [env...]: rc in $rc, output in $out
  local sf="$1"; shift
  : >"$T/calls"
  out="$(env -u AGENT_ID -u SPOOL_ROOT REVIEW_READY_LAST="$T/last" PROJ_PATH="$PROJ_ROOT" REVIEW_READY_TREE="$R" REVIEW_READY_BASE=master REVIEW_READY_GATE="bash $T/gate.sh" \
    REVIEW_READY_LOG="$T/rr.log" REVIEW_READY_BRIEF="$T/none.md" REVIEW_READY_SUMMARY="$sf" GATE_CALLS="$T/calls" \
    AUTHOR_SUMMARY_CLASSIFIER="$T/absent.sh" "$@" bash -c 'do_log() { echo "$*"; }
      source "$PROJ_PATH/src/bash/run/spl-review-go.func.sh"; source "$PROJ_PATH/src/bash/run/spl-review-ready.func.sh"
      do_spl_review_ready' 2>&1)"; rc=$?
}
rr "$T/absent.md"
[[ $rc == 2 && ! -s "$T/calls" && "$out" == *"FATAL review-ready: no valid 5-line author summary"* \
   && "$out" == *"1. What changed: doc/x.md"* && "$out" == *"3. Blast radius: <"* && "$out" != *"self-check:"* ]] \
  && pass "B. no summary: refused before READY (rc 2, no gate call, no self-check line), the block to fill printed" \
  || fail "B absent: rc=$rc calls=$(cat "$T/calls") out=$out"
printf 'Author-Summary:\n2. Why: SPL-1\n5. Risk tier: low\n' >"$T/part.md"
rr "$T/part.md"
[[ $rc == 2 && ! -s "$T/calls" && "$out" == *"3. Blast radius: (missing or empty)"* ]] \
  && pass "B. RED CONTROL: a summary without line 3 is refused, rc 2, no gate call" || fail "B part: rc=$rc out=$out"
printf 'Author-Summary:\n2. Why: SPL-1 goal\n3. Blast radius: docs-only\n5. Risk tier: low\n' >"$T/auth.md"
rr "$T/auth.md"
sha="$(g rev-parse HEAD)"
blk="$(sed -n '/^self-check:/,$p' <<<"$out")"
[[ $rc == 0 && "$(grep -c call "$T/calls")" == 1 && "$blk" == "self-check: $sha PASS"*$'\nAuthor-Summary:\n1. What changed: doc/x.md\n2. Why: SPL-1 goal\n3. Blast radius: docs-only\n4. Proof: do_spl_review_ready self-check PASS: do_check_pre_push PRE_PUSH_TIER=fast parts=hygiene\n5. Risk tier: low' ]] \
  && pass "B. a valid summary: the run, then the 5-line block after the self-check line, lines 1 and 4 filled" \
  || fail "B valid: rc=$rc out=$out"

# B: a file whose shape is bad is refused, not put in order
printf 'Author-Summary:\n5. Risk tier: low\n3. Blast radius: docs-only\n2. Why: SPL-1 goal\n' >"$T/order.md"
rr "$T/order.md"
[[ $rc == 2 && ! -s "$T/calls" && "$out" == *"line 3. is out of order or there twice"* ]] \
  && pass "B. RED CONTROL: a summary file with its lines out of order is refused" || fail "B order: rc=$rc out=$out"
{ cat "$T/auth.md"; echo; cat "$T/auth.md"; } >"$T/two.md"
rr "$T/two.md"
[[ $rc == 2 && ! -s "$T/calls" && "$out" == *"a second Author-Summary: block"* ]] \
  && pass "B. RED CONTROL: a summary file with two blocks is refused" || fail "B two: rc=$rc out=$out"

# B: a re-review with the fix-only gate. c1 touches the rdb (high), c2, the fix,
# only the docs (low); the last PASS is c1. The stub classifier reads the paths.
g checkout -q -b multi master; mkdir -p "$R/csi-spl-rdb" "$R/csi-spl-doc"
echo 1 >"$R/csi-spl-rdb/001.sql"; g add -A; g commit -qm c1; c1="$(g rev-parse HEAD)"
echo 2 >"$R/csi-spl-doc/x.md"; g add -A; g commit -qm c2
g update-ref refs/remotes/origin/master master
printf 'spl_risk_tier() { if grep -q ^csi-spl-rdb/; then echo high; else echo low; fi; }\n' >"$T/paths-classifier.sh"
printf 'Author-Summary:\n2. Why: SPL-1 goal\n3. Blast radius: the hub database\n5. Risk tier: high\n' >"$T/multi.md"
re() { printf '%s %s\n' "$c1" "$R" >"$T/last"; rr "$1" REVIEW_READY_FIX_ONLY=on AUTHOR_SUMMARY_CLASSIFIER="$T/paths-classifier.sh"; }
re "$T/multi.md"
[[ $rc == 0 && "$(cat "$T/calls")" == "call base=$c1" && "$out" == *"tier high = the part 10 classifier"* \
   && "$out" == *$'\n1. What changed: csi-spl-doc/x.md, csi-spl-rdb/001.sql\n'* ]] \
  && pass "B. a re-review: line 1 and the tier are the whole change's, the gate runs on the fix alone" \
  || fail "B re-review: rc=$rc calls=$(cat "$T/calls") out=$out"
multi_block="$(sed -n '/^Author-Summary:/,$p' <<<"$out")"; multi_head="$(g rev-parse HEAD)"
sed 's/high/low/' "$T/multi.md" >"$T/multi-low.md"; re "$T/multi-low.md"
[[ $rc == 2 && ! -s "$T/calls" && "$out" == *"'low', but the part 10 classifier reads 'high'"* ]] \
  && pass "B. RED CONTROL: a re-review with the fix's own tier (low) is refused" || fail "B re-review low: rc=$rc out=$out"

# B: values are kept as they are
g checkout -q -b many master; for n in 1 2 3 4 5 6 7 8; do echo x >"$R/f$n"; done; g add -A; g commit -qm many
rr "$T/auth.md"
[[ $rc == 0 && "$out" == *$'\n1. What changed: f1, f2, f3, f4, f5, f6, +2 more\n'* ]] \
  && pass "B. 8 touched files: the first 6, then +2 more" || fail "B many: rc=$rc out=$out"
g checkout -q lane
val() { bash -c 'source "$0"; source "$1"; '"$1" "$CHK" "$PROJ_ROOT/src/bash/run/spl-review-ready.func.sh"; }
# shellcheck disable=SC2016 # run by val's shell
out="$(val 'srr_ran=("bash a&b\n\\c.tst.sh"); srr_summary=$'"'"'Author-Summary:\n2. Why: x\n4. Proof: @PROOF@'"'"'; _spl_review_ready_summary_print 0')"
[[ "$out" == $'Author-Summary:\n2. Why: x\n4. Proof: do_spl_review_ready self-check PASS: bash a&b\\n\\c.tst.sh' ]] \
  && pass "B. a & and a backslash in a test's name are printed as they are on line 4" || fail "B proof chars: $out"
# shellcheck disable=SC2016 # run by val's shell
out="$(val '_spl_review_ready_summary_set "Author-Summary:" 1 '"'"'dir\\new&\t.sh'"'")"
[[ "$out" == $'Author-Summary:\n1. What changed: dir\\\\new&\\t.sh' ]] \
  && pass "B. a & and a backslash in a path are kept as they are on line 1" || fail "B set chars: $out"

# B: the default summary file, with the seed's own command (AGENT_ID, no SPOOL_ROOT)
f="$(env -u SPOOL_ROOT -u REVIEW_READY_SUMMARY AGENT_ID=c-1 bash -c 'source "$0"; _spl_review_ready_summary_file' "$PROJ_ROOT/src/bash/run/spl-review-ready.func.sh")"
[[ "$f" == /var/spool-hub/c-1/lifetime/author-summary.md ]] \
  && pass "B. RED CONTROL: AGENT_ID without SPOOL_ROOT names the lane's lifetime/author-summary.md under /var/spool-hub" \
  || fail "B default file: '$f'"
f="$(env -u REVIEW_READY_SUMMARY SPOOL_ROOT="$T/root" AGENT_ID=c-1 bash -c 'source "$0"; _spl_review_ready_summary_file' "$PROJ_ROOT/src/bash/run/spl-review-ready.func.sh")"
[[ "$f" == "$T/root/c-1/lifetime/author-summary.md" ]] && pass "B. SPOOL_ROOT set: the file is under it" || fail "B root file: '$f'"

# C: the R7 enqueue check
# shellcheck source=/dev/null
source "$PROJ_ROOT/src/bash/run/spl-spawn-enqueue.func.sh"
export PROJ_PATH="$PROJ_ROOT" SPAWN_SUMMARY_REPO="$R" AUTHOR_SUMMARY_CLASSIFIER="$T/absent.sh"
old="$(g rev-parse master)"
mkdir -p "$R/csi-spl-orc/src/bash/run"; echo x >"$R/csi-spl-orc/src/bash/run/spl-author-summary-check.func.sh"
g add -A; g commit -qm part9; new="$(g rev-parse HEAD)"
READY='Author: c-1@box-a (claude), READY msg 207158bc-0000-4000-8000-000000000001'
brief() { printf '# R7\n%s\nHead: %s (branch origin/review/x)\n%s\n' "${3-$READY}" "$1" "$2" >"$T/b.md"; }  # <head> <block> [Author: line]
enq() { out="$(spl_spawn_q_enqueue_author_summary "$1" "$T/b.md" 2>&1)"; rc=$?; }
brief "$new" "$good"; enq claude:c-1-x-reviewer
[[ $rc == 0 ]] && pass "C. a -reviewer brief with a valid block is queued" || fail "C good: rc=$rc out=$out"
brief "$new" "$(grep -v '^3\.' <<<"$good")"; enq claude:c-1-x-r7
[[ $rc == 1 && "$out" == *"FATAL ask not queued: R7 seat claude:c-1-x-r7"*"3. Blast radius: (missing or empty)"*"Answer the author's READY"* ]] \
  && pass "C. RED CONTROL: a bad block refuses the R7 seat, naming the missing line" || fail "C bad: rc=$rc out=$out"
brief "$new" ""; enq claude:c-1-x-reviewer
[[ $rc == 1 && "$out" == *"missing 5-line author summary"*"no Author-Summary: block"* ]] \
  && pass "C. RED CONTROL: no block on a head that carries the check is refused" || fail "C none-new: rc=$rc out=$out"
brief "$old" ""; enq claude:c-1-x-reviewer
[[ $rc == 0 && "$out" == *"INFO R7 seat"*"predates spec 208 part 9"* ]] \
  && pass "C. an old READY (head before part 9, no block) still gets its review" || fail "C old: rc=$rc out=$out"
# no author READY, no block needed; a READY named without the word msg is one
for a in "" "Author: c-1@box-a (claude)" "Author: c-1@box-a (claude, exits after READY)" "docs-only: post-land review of $new"; do
  brief "$new" "" "$a"; enq agy:x-post-land-reviewer
  [[ $rc == 0 && "$(grep -c . <<<"$out")" == 1 && "$out" == "INFO R7 seat agy:x-post-land-reviewer"*"names no READY msg <id>"*queued ]] \
    && pass "C. no block and no author READY ('${a:0:44}') is queued, one INFO line why" || fail "C no READY '$a': rc=$rc out=$out"
done
for a in "Author: c-1@box-a (claude), READY 207158bc-0000-4000-8000-000000000001" "Author: c-1@box-a (claude, takeover r2; READY 0fca571c)"; do
  brief "$new" "" "$a"; enq claude:c-1-x-reviewer
  [[ $rc == 1 && "$out" == *"no Author-Summary: block"* ]] \
    && pass "C. RED CONTROL: '${a#*, }' names a READY: no block is refused" || fail "C READY form '$a': rc=$rc out=$out"
done
brief "$new" "$(grep -v '^3\.' <<<"$good")" "Author: c-1@box-a (claude)"; enq claude:c-1-x-reviewer
[[ $rc == 1 && "$out" == *"3. Blast radius: (missing or empty)"* ]] \
  && pass "C. RED CONTROL: a bad block is refused with no READY named too" || fail "C bad, no READY: rc=$rc out=$out"
# a head this checkout cannot read, or none named
away=0123456789abcdef0123456789abcdef01234567
for h in "$away" "(none yet)"; do
  brief "$h" ""; [[ "$h" == "$away" ]] || sed -i '/^Head:/d' "$T/b.md"
  enq claude:c-1-x-reviewer
  [[ $rc == 0 && "$out" == *"INFO R7 seat"*"or is not in this checkout"* ]] \
    && pass "C. Head: $h, no block: queued, INFO line" || fail "C head $h none: rc=$rc out=$out"
  brief "$h" "${good/medium/severe}"; [[ "$h" == "$away" ]] || sed -i '/^Head:/d' "$T/b.md"
  enq claude:c-1-x-reviewer
  [[ $rc == 1 && "$out" == *"'severe' is not low, medium or high"* ]] \
    && pass "C. RED CONTROL: Head: $h, a bad block: refused" || fail "C head $h bad: rc=$rc out=$out"
  brief "$h" "$good"; [[ "$h" == "$away" ]] || sed -i '/^Head:/d' "$T/b.md"
  enq claude:c-1-x-reviewer
  [[ $rc == 0 && -z "$out" ]] && pass "C. Head: $h, a valid block: queued" || fail "C head $h good: rc=$rc out=$out"
done
# the tests seat of a two-seat split
brief "$new" ""; enq claude:c-1-x-tests-r7
[[ $rc == 1 && "$out" == *"R7 seat claude:c-1-x-tests-r7"*"no Author-Summary: block"* ]] \
  && pass "C. RED CONTROL: a -tests-r7 slug is an R7 seat" || fail "C tests-r7: rc=$rc out=$out"
# the block do_spl_review_ready printed for the re-review above, the tier read by the same classifier
brief "$multi_head" "$multi_block"; AUTHOR_SUMMARY_CLASSIFIER="$T/paths-classifier.sh" enq claude:c-1-multi-reviewer
[[ $rc == 0 && -z "$out" ]] && pass "C. the re-review's own block is taken by the enqueue" || fail "C multi: rc=$rc out=$out"
brief "$new" ""; enq claude:c-1-x-build
[[ $rc == 0 && -z "$out" ]] && pass "C. a non-review slug is not read" || fail "C other: rc=$rc out=$out"
SPAWN_HEADER_CHECK=off enq claude:c-1-x-reviewer
[[ $rc == 0 && -z "$out" ]] && pass "C. SPAWN_HEADER_CHECK=off (a restore) reads nothing" || fail "C off: rc=$rc out=$out"

echo
(( fails == 0 )) && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
