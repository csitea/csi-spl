#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_claim_reruns_check (spec 193 section 4.1 S1, row B1) on a
# fixture repo in a temp dir, never a real one.
#   1. red control: a planted claim the tree does not give (`grep -c` -> 5, the
#      file holds 2) -> DIFF, exit 3; the true claim -> MATCH, exit 0; a copy of
#      the action whose compare always says MATCH lets the planted claim
#      through (exit 0): the case sees the check, not luck
#   2. the number forms: an output of N, a first word of N (`wc -l f`), N lines;
#      `none` against an empty output; comma-separated text items
#   3. a number with a count word on a line with no claim -> UNCHECKED, exit 0
#   4. never run (SKIP, the sentinel file stays absent): an action, an env
#      prefix, a redirect, `$(...)`, `;`, sed -i, find -delete, git commit;
#      a token that is no command (`15 %`, `spec.md`) is no claim at all
#   5. the tree the line names: a backticked sha re-runs on that commit (MATCH),
#      the same claim with no sha reads the checkout (DIFF); CLAIM_TREE does
#      the same for a line that names none
#   6. diff mode: only the added lines of doc paths (`*.md`, csi-spl-doc/), a
#      stale claim already on the base and a claim in a .sh are not read
#   7. a relative file runs again from the doc's dir; a command that fails with
#      an error is a DIFF even when its count looks right; a table cell's `\|`
#   8. refusals: CLAIM_TIMEOUT not a number, a CLAIM_FILES path that is no file,
#      a CLAIM_TREE that is no commit, a CLAIM_BASE with no merge-base -> exit 1
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
F="$PROJ_ROOT/src/bash/run/spl-claim-reruns-check.func.sh"
R="$T/repo"; mkdir -p "$R/csi-spl-doc/specs/900-x"
gitc() { git -C "$R" -c user.name=t -c user.email=t@example.com "$@"; }
printf 'alpha\nbeta\nalpha\n' >"$R/a.txt"; : >"$R/empty.txt"
printf 'one\n' >"$R/csi-spl-doc/specs/900-x/spec.md"
gitc init -q && gitc add -A && gitc commit -qm base
BASE="$(git -C "$R" rev-parse HEAD)"
OLD="$(git -C "$R" rev-parse --short=9 HEAD)"
# chk [VAR=val ...]: the action on the fixture repo; out + rc
chk() { env CLAIM_REPO="$R" "$@" bash -c "source '$F'; do_spl_claim_reruns_check" 2>&1; }
doc() { printf '%s\n' "$@" >"$R/csi-spl-doc/specs/900-x/claims.md"; }
files() { chk CLAIM_FILES=csi-spl-doc/specs/900-x/claims.md "$@"; }

# 1. red control ---------------------------------------------------------------
doc '- `grep -c alpha a.txt` -> 5 hits'
out="$(files)"; rc=$?
[[ $rc -eq 3 && "$out" == *"DIFF csi-spl-doc/specs/900-x/claims.md:1 \`grep -c alpha a.txt\` -> 5 hits"* && "$out" == *"1 DIFF"* ]] \
  && pass "1. planted claim (-> 5, the tree gives 2) -> DIFF, exit 3" || fail "1. planted claim (rc $rc: $out)"
doc '- `grep -c alpha a.txt` -> 2 hits'
out="$(files)"; rc=$?
[[ $rc -eq 0 && "$out" == *"MATCH"*"-> 2 hits"* && "$out" == *"1 MATCH, 0 DIFF"* ]] \
  && pass "1. control: the true claim -> MATCH, exit 0" || fail "1. true claim (rc $rc: $out)"
NOCHK="$T/nocheck.func.sh"
sed 's/^  if (( ok )); then$/  ok=1; if (( ok )); then/' "$F" >"$NOCHK"
doc '- `grep -c alpha a.txt` -> 5 hits'
out="$(env CLAIM_REPO="$R" CLAIM_FILES=csi-spl-doc/specs/900-x/claims.md bash -c "source '$NOCHK'; do_spl_claim_reruns_check" 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"MATCH"* ]] && ! cmp -s "$F" "$NOCHK" \
  && pass "1. RED CONTROL: a copy without the compare passes the planted claim (exit 0)" || fail "1. red control copy (rc $rc: $out)"

# 2. the result forms -----------------------------------------------------------
doc '`grep -c alpha a.txt` -> 2' '`wc -l a.txt` -> 3' '`grep alpha a.txt` -> 2 lines' \
  '`cat empty.txt` -> none' '`ls csi-spl-doc/specs` -> `900-x`' '`sort a.txt | uniq` -> alpha, beta, …' \
  '`git ls-files` -> a.txt, empty.txt.'
out="$(files)"; rc=$?
[[ $rc -eq 0 && "$out" == *"7 MATCH, 0 DIFF"* ]] && pass "2. N, first word N, N lines, none, items -> 7 MATCH" || fail "2. forms (rc $rc: $out)"
doc '`cat a.txt` -> none' '`sort a.txt | uniq` -> alpha, gamma' '`wc -l a.txt` -> 4'
out="$(files)"; rc=$?
[[ $rc -eq 3 && "$out" == *"0 MATCH, 3 DIFF"* ]] && pass "2. control: none on output, a missing item, a wrong count -> 3 DIFF" || fail "2. controls (rc $rc: $out)"

# 3. unchecked numbers ------------------------------------------------------------
doc 'The spec lists 12 files and 3 of 7 rows; 53.1 % failed.' 'Section 4.1 of 2026-11-25.'
out="$(files)"; rc=$?
[[ $rc -eq 0 && "$out" == *"UNCHECKED csi-spl-doc/specs/900-x/claims.md:1: '12 files'"* && "$out" == *"; 1 UNCHECKED"* ]] \
  && pass "3. a bare count -> UNCHECKED, exit 0; a section number or a date is not" || fail "3. unchecked (rc $rc: $out)"

# 4. never run ----------------------------------------------------------------------
S="$T/sentinel"
doc "\`./run -a do_x && touch $S\` -> 0" "\`X=1 touch $S\` -> 0" "\`grep a a.txt > $S\` -> 0" \
  "\`ls \$(touch $S)\` -> 0" "\`ls; touch $S\` -> 0" "\`sed -i s/a/b/ a.txt\` -> 0" "\`sed -n 'w $S' a.txt\` -> 0" \
  "\`find . -name a.txt -delete\` -> 0" "\`git commit -m x\` -> 0" "\`touch $S\` -> 0" "\`awk 'BEGIN{system(\"touch $S\")}'\` -> 0" \
  "\`awk '{print > \"$S\"}' a.txt\` -> 0" "\`git -c core.pager=x log\` -> 0" \
  '`15 %` -> 7' '`spec.md` -> 3'
out="$(files)"; rc=$?
[[ $rc -eq 0 && "$out" == *"0 MATCH, 0 DIFF, 13 SKIP"* && ! -e "$S" && "$(cat "$R/a.txt")" == $'alpha\nbeta\nalpha' ]] \
  && pass "4. 13 writers or runners -> SKIP, none ran; 2 non-commands -> no claim" || fail "4. skip (rc $rc: $out)"

# 5. the tree the line names --------------------------------------------------------
printf 'alpha\n' >"$R/a.txt"; gitc commit -qam one-alpha
doc "- on \`$OLD\`: \`grep -c alpha a.txt\` -> 2" '- `grep -c alpha a.txt` -> 2'
out="$(files)"; rc=$?
[[ $rc -eq 3 && "$out" == *"MATCH csi-spl-doc/specs/900-x/claims.md:1"* && "$out" == *"DIFF csi-spl-doc/specs/900-x/claims.md:2"* ]] \
  && pass "5. a backticked sha -> that commit's tree (MATCH); no sha -> the checkout (DIFF)" || fail "5. tree (rc $rc: $out)"
out="$(files CLAIM_TREE="$BASE")"; rc=$?
[[ $rc -eq 0 && "$out" == *"2 MATCH, 0 DIFF"* ]] && pass "5. CLAIM_TREE=<base> -> both lines on the base tree, MATCH" || fail "5. CLAIM_TREE (rc $rc: $out)"

# 6. diff mode -------------------------------------------------------------------------
rm -f "$R/csi-spl-doc/specs/900-x/claims.md"
gitc branch -q base6
printf '%s\n' '- `grep -c alpha a.txt` -> 9 (stale, on the base)' >"$R/stale.md"
gitc add stale.md && gitc commit -qm stale && gitc branch -qf base6
printf '%s\n' '- `grep -c alpha a.txt` -> 1' >"$R/new.md"
printf '%s\n' '# `grep -c alpha a.txt` -> 7' >"$R/tool.sh"
printf '%s\n' 'two' '- `grep -c alpha ../../../a.txt` -> 1' >>"$R/csi-spl-doc/specs/900-x/spec.md"
gitc add new.md tool.sh csi-spl-doc && gitc commit -qm head6
out="$(chk CLAIM_BASE=base6)"; rc=$?
[[ $rc -eq 0 && "$out" == *"MATCH new.md:1"* && "$out" == *"MATCH csi-spl-doc/specs/900-x/spec.md:3"* && "$out" == *"2 MATCH, 0 DIFF"* \
  && "$out" != *stale.md* && "$out" != *tool.sh* ]] \
  && pass "6. diff mode: the 2 added doc claims (file:line of the new side) -> MATCH; the base's stale one and a .sh are not read" \
  || fail "6. diff mode (rc $rc: $out)"
printf '%s\n' '- `grep -c alpha a.txt` -> 4' >>"$R/new.md"
out="$(chk CLAIM_BASE=base6)"; rc=$?
[[ $rc -eq 3 && "$out" == *"DIFF new.md:2"* ]] && pass "6. an uncommitted doc line is read too -> DIFF, exit 3" || fail "6. working tree (rc $rc: $out)"
gitc checkout -q -- new.md

# 7. the doc's dir, a failed command, a table cell ------------------------------------
printf 'beta\nbeta\n' >"$R/csi-spl-doc/specs/900-x/notes.txt"
doc '`grep -c beta notes.txt` -> 2' "| x | \`git show $OLD:nope.md \\| grep -c a\` -> 0 |" '| y | `grep -c beta notes.txt \| wc -l` -> 1 |'
out="$(files)"; rc=$?
[[ $rc -eq 3 && "$out" == *"MATCH csi-spl-doc/specs/900-x/claims.md:1"* && "$out" == *"DIFF csi-spl-doc/specs/900-x/claims.md:2"*"the command failed"* \
  && "$out" == *"MATCH csi-spl-doc/specs/900-x/claims.md:3 \`grep -c beta notes.txt | wc -l\` -> 1"* ]] \
  && pass "7. a relative file runs from the doc's dir; a failing command -> DIFF; a cell's \\| is a pipe" || fail "7. dir/fail/cell (rc $rc: $out)"

# 8. refusals ----------------------------------------------------------------------------
bad=0
for v in "CLAIM_TIMEOUT=x" "CLAIM_FILES=no/such.md" "CLAIM_TREE=deadbeef1" "CLAIM_BASE=no-such-ref" "CLAIM_REPO=$T/none"; do
  out="$(files "$v")"; rc=$?
  [[ "$v" == CLAIM_BASE=* || "$v" == CLAIM_REPO=* ]] && { out="$(chk "$v")"; rc=$?; }
  [[ $rc -eq 1 && "$out" == FATAL* ]] || { bad=1; echo "  rc $rc: $out <- $v"; }
done
[[ $bad -eq 0 ]] && pass "8. bad timeout, file, tree, base, repo -> FATAL, exit 1" || fail "8. refusals"

# 9. the ./run loader finds it -------------------------------------------------------------
out="$(SNIPPET='declare -F do_spl_claim_reruns_check' IN_ORC_RUN=spl-claim-reruns-check in_orc 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == do_spl_claim_reruns_check ]] && pass "9. src/bash/run/spl-claim-reruns-check.func.sh defines do_spl_claim_reruns_check" || fail "9. loader (rc $rc: $out)"

echo "spl-claim-reruns-check: ${fails} failure(s)"
[ "$fails" -eq 0 ]
