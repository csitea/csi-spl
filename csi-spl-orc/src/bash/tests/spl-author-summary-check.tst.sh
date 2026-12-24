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
#   B. do_spl_review_ready refuses BEFORE READY: no summary file, or one with
#      a missing line -> rc 2, no gate call, the block to fill printed with
#      line 1 = the touched files; a valid one -> rc 0, after the self-check
#      line the 5-line block, line 1 and line 4 (the self-check) filled
#   C. the R7 enqueue check (spl_spawn_q_enqueue_author_summary):
#      a -reviewer brief with a valid block -> queued; with a bad block ->
#      refused naming the missing line; no block and a head that carries the
#      check -> refused; no block and a head made before part 9 (an old
#      READY) -> queued, INFO line; a non-review slug -> not read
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
printf '#!/usr/bin/env bash\necho call >>"$GATE_CALLS"\necho "PRE_PUSH_PLAN mode=fast tier=$PRE_PUSH_TIER parts=hygiene"\n' >"$T/gate.sh"
rr() {  # <summary file>: rc in $rc, output in $out
  : >"$T/calls"
  out="$(env -u AGENT_ID -u SPOOL_ROOT REVIEW_READY_LAST="$T/last" PROJ_PATH="$PROJ_ROOT" REVIEW_READY_TREE="$R" REVIEW_READY_BASE=master REVIEW_READY_GATE="bash $T/gate.sh" \
    REVIEW_READY_LOG="$T/rr.log" REVIEW_READY_BRIEF="$T/none.md" REVIEW_READY_SUMMARY="$1" GATE_CALLS="$T/calls" \
    AUTHOR_SUMMARY_CLASSIFIER="$T/absent.sh" bash -c 'do_log() { echo "$*"; }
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
brief() { printf '# R7\nHead: %s (branch origin/review/x)\n%s\n' "$1" "$2" >"$T/b.md"; }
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
brief "$new" ""; enq claude:c-1-x-build
[[ $rc == 0 && -z "$out" ]] && pass "C. a non-review slug is not read" || fail "C other: rc=$rc out=$out"
SPAWN_HEADER_CHECK=off enq claude:c-1-x-reviewer
[[ $rc == 0 && -z "$out" ]] && pass "C. SPAWN_HEADER_CHECK=off (a restore) reads nothing" || fail "C off: rc=$rc out=$out"

echo
(( fails == 0 )) && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
