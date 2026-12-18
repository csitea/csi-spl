#!/usr/bin/env bash
# The review scope rule is in every review seat's prompt, and in no other
# (SPL-8346; owner HUM-10, t1 feb11733, msgs 534dfb1e "reviewers must review
# the changes within the scope of the issues", 9678eb75 "this must be
# emphasized into their prompts"). Its one home is assets/seed-review-scope.txt.
#   1. the rule's words: the owner's points, one line
#   2. spool_review_brief: which briefs are a review seat's
#   3. spawn-core: the lane seed of each vendor, rendered for real
#   4. a rotation or restart: BRIEF is a seed file, lifetime/brief.md the task
#   5. spawn-chain-core: chain and task prompts (CHAIN_PRINT=1)
#   6. one seat of a two-seat review (SPL-8408, a `Review-Half:` line, written by
#      do_spl_review_split): the split rule (assets/seed-review-split.txt) with
#      its half follows the scope rule, once; a one-seat review and a coding
#      brief get none. Control: the source before SPL-8408 renders no split rule.
# The r7-request.md of a local replay: csi-spl-orc/src/bash/tests/spl-local-replay.tst.sh 5a.
# Control: the same builders with the rule's uses removed (the source before
# SPL-8346) -> no review seed carries it.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
export SPAWN_DRY_RUN=1 SPOOL_BIN=/opt/x/spool MISTRAL_BIN=/opt/x/vibe SPOOL_MISTRAL_MAX_PRICE=1
export SPAWN_GIT_IDENTITY='FirstName LastName <dev@example.com>'
TRUTH="$(cat "$T_FEAT/assets/seed-truth-rule.txt")"
RULE="$(cat "$T_FEAT/assets/seed-review-scope.txt" 2>/dev/null)"
[ -n "$RULE" ] || RULE="FIRST RULE: review only within the issue's scope"
copies() { grep -oF -- "$RULE" <<<"$1" | wc -l; }

# --- 1. the words -----------------------------------------------------------
eq "1. the rule is one line" 1 "$(wc -l <"$T_FEAT/assets/seed-review-scope.txt")"
for w in "FIRST RULE: review only within the issue's scope; a finding outside it is a NOTE routed to its own lane (spool-send.sh --to orchestrator), never a FAIL, and it never holds the GO." \
  "merge-base(origin/master, head)..head" "An out-of-scope finding is NOT a W" "for the dispatch holder, who routes it" \
  "FAIL ONLY for a defect or gap inside that scope (its code, tests, docs)" "identity, hygiene, no secret, the review line format"; do
  has "1. the rule says: ${w:0:60}" "$w" "$RULE"
done

# --- 2. the classifier ------------------------------------------------------
B="$T_TMP/briefs"; mkdir -p "$B"
brief() { printf '# Lane brief: %s\n\n%s\n' "$2" "$3" >"$B/$1"; }
R7_HEAD='R7 REVIEW (agy seat, cross-vendor) of SPL-12: a fix'
brief r7.md "$R7_HEAD" $'Issue: SPL-12\nKind: specs_and_docs\nAuthor: c-101@box-a (claude)'
brief delta.md 'DELTA R7 REVIEW of SPL-12' $'Kind: complex_coding\n**Author:** c-101'
brief kind.md 'look at SPL-12' 'Kind: code_review'
brief kindbold.md 'look at SPL-12' '**Kind:** review'
brief c003-spl12-agy-reviewer.md 'look at SPL-12' 'Kind: tests'
brief code.md 'bug - a fix' 'Kind: simple_coding'
brief about.md 'owner order - a review seat goes to the next vendor' 'Kind: complex_coding'
brief author.md 'takeover of a fix' $'Kind: simple_coding\nAuthor: c-101'
brief kindword.md 'the preview pane' $'Kind: reviewing_tool\nAuthor: c-101'
A=$'Kind: specs_and_docs\nAuthor: c-101@box-a'
brief fresh.md 'R7 REVIEW r2 (claude seat, FRESH; agy and grok out of quota) of SPL-12, a send-back fix' "$A"
brief postland.md 'POST-LAND R7 REVIEW (claude seat) of SPL-12' "$A"
brief plain.md 'REVIEW (agy) of a guide chapter' "$A"
brief aboutpanel.md 'R7 REVIEW (agy seat, cross-vendor) of SPL-12: a panel seat is logged' "$A"
# R7 of SPL-8346, W1: none of these is a review seat of a lane's change
brief panel.md 'bug round 53 (b53) plan - the PANEL seat (claude), cross-vendor doc review' "$A"
brief c001-bug-round-53-claude-panel-seat.md 'R7 REVIEW (claude) of the round 53 plan' "$A"
brief panelkind.md 'spec 173 build plan - the PANEL seat, grok' $'Kind: review\nAuthor: c-101'
brief panelrev.md 'REVIEW (grok, panel) of the spec 173 plan' "$A"
# R7 r2, W1: a panel seat whose slug ends -reviewer; and an R7 about a panel is one
brief x-panel-reviewer.md 'panel seat' 'Kind: specs_and_docs'
brief c002-refactor-round-27-agy-panel-reviewer.md 'refactor round 27 plan, agy' "$A"
brief c002-round-27-agy-reviewer.md 'refactor round 27 - the panel reviewer (agy)' "$A"
brief c003-wui-left-panel-agy-reviewer.md 'R7 REVIEW (agy seat) of SPL-12: the left panel' "$A"
brief c003-spl12-agy-reviewer-r2.md 'look at SPL-12' 'Kind: tests'
brief r3delta.md 'R7 REVIEW r3 DELTA (agy seat) of SPL-12' "$A"
brief colon.md 'R7 review: the panel seat gate' "$A"
# R7 r3, W1: the panel seat is named in a later "(...)", also without its slug
P19='R7 REVIEW (agy seat, cross-vendor) of SPL-12: refactor round 19 plan v0.1 (PANEL seat, rulebook 3.2), one more word'
brief hand-c003-r19-plan-agy-panel.md "$P19" "$A"
brief hand-c003-r19-plan-agy-reviewer.md "$P19" "$A"
brief hand-c003-r20-plan-agy-panel.md "${P19/round 19/round 20}" "$A"
brief plan19.md "$P19" "$A"
brief people.md 'R7 REVIEW (agy seat) of SPL-12: the list (People panel, left) scrolls' "$A"
brief notes.md 'SPL-7017 follow-ups - the R7 notes N1..N4 of the hold refactor' $'Kind: simple_coding\nAuthor: c-101'
brief linecheck.md 'bug - the review line check refuses a docs-only head' $'Kind: simple_coding\nAuthor: c-101 (takeover)'
brief runcheck.md "run ONE review line check on box-a for SPL-12's R7 PASS" "$A"
brief prose.md 'a fix' $'Kind: tests\nThe Kind: review rows stay.\n# R7 REVIEW in a later heading'
brief c003-reviewer-prompt-fix.md 'a fix' 'Kind: tests'
: >"$B/empty.md"
is_review() { ( . "$T_FEAT/lib/review-scope.inc.sh" && spool_review_brief "$@" ) 2>/dev/null; }
for f in r7 delta fresh postland plain aboutpanel kind kindbold c003-spl12-agy-reviewer c003-wui-left-panel-agy-reviewer c003-spl12-agy-reviewer-r2 r3delta colon people; do check "2. $f.md is a review seat's brief" is_review "$B/$f.md"; done
for f in code about author kindword prose c003-reviewer-prompt-fix empty panel c001-bug-round-53-claude-panel-seat panelkind panelrev x-panel-reviewer c002-refactor-round-27-agy-panel-reviewer c002-round-27-agy-reviewer hand-c003-r19-plan-agy-panel hand-c003-r19-plan-agy-reviewer hand-c003-r20-plan-agy-panel plan19 notes linecheck runcheck; do
  if is_review "$B/$f.md"; then nok "2. $f.md is no review seat's brief"; else ok "2. $f.md is no review seat's brief"; fi
done
check "2. a seed file, then the recorded review brief" is_review "$B/code.md" "$B/r7.md"
if is_review "" "$B/none.md"; then nok "2. no brief is no review seat"; else ok "2. no brief is no review seat"; fi

# --- the control tree: the uses removed, as before SPL-8346 ------------------
git init -q --bare "$T_TMP/origin.git"
git init -q "$T_TMP/repo" && git -C "$T_TMP/repo" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m init
git -C "$T_TMP/repo" branch -M master
git -C "$T_TMP/repo" remote add origin "$T_TMP/origin.git"
git -C "$T_TMP/repo" push -q origin master 2>/dev/null
CTL="$T_TMP/ctl/spawn-agents"; mkdir -p "$CTL"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$T_FEAT/assets" "$CTL/"
sed -i 's/\$(spool_review_scope_seed [^)]*)//' "$CTL/scripts/spawn-core.inc.sh" "$CTL/scripts/spawn-chain-core.inc.sh"
check "control: the old source has no use of the rule" sh -c "! grep -n 'spool_review_scope_seed' '$CTL'/scripts/*.sh"

# --- 3. spawn-core: every vendor --------------------------------------------
# codex renders only with its binary and a login marker (test-spawn-codex.sh).
mkdir -p "$T_TMP/cxhome/.codex" "$T_TMP/cxbin"; echo '{}' >"$T_TMP/cxhome/.codex/auth.json"
printf '#!/bin/sh\nexit 0\n' >"$T_TMP/cxbin/codex"; chmod +x "$T_TMP/cxbin/codex"
seed() {  # FEAT_DIR KIND ID BRIEF PLAN -> the rendered seed
  local e=(env); mkdir -p "$5"
  [ "$2" != codex ] || e=(env -u SPOOL_VENDOR_CLIS_CMD HOME="$T_TMP/cxhome" CODEX_BIN="$T_TMP/cxbin/codex" SPOOL_CODEX_AUTH_MARKER=.codex/auth.json)
  SPAWN_PLAN_DIR="$5" "${e[@]}" bash "$1/scripts/spawn-$2.sh" "$3" "$T_TMP/repo" "$4" "scope" >"$5/out" 2>&1
  cat "$5/prompt.txt" 2>/dev/null
}
for k in claude grok agy qwen mistral codex; do
  case "$k" in claude) id='c-079' ;; grok) id='g-079' ;; agy) id='a-079' ;; qwen) id='q-079' ;; mistral) id='m-079' ;; codex) id='o-079' ;; esac
  s="$(seed "$T_FEAT" "$k" "$id" "$B/r7.md" "$T_TMP/p-$k-r7")"
  check "3. $k: a review seed opens with the truth rule, then the scope rule" [ "${s#"$TRUTH $RULE As your VERY FIRST action"}" != "$s" ]
  eq "3. $k: ... once" 1 "$(copies "$s")"
  s="$(seed "$T_FEAT" "$k" "$id" "$B/about.md" "$T_TMP/p-$k-code")"
  has "3. $k: a coding seed is rendered" "Your spool agent id is ${id}" "$s"
  eq "3. $k: ... without the scope rule" 0 "$(copies "$s")"
  c="$(seed "$CTL" "$k" "$id" "$B/r7.md" "$T_TMP/c-$k-r7")"
  has "3. $k: control renders a review seed" "Your spool agent id is ${id}" "$c"
  eq "3. $k: control (old source): no scope rule -> FAIL" 0 "$(copies "$c")"
done

# --- 4. a rotation: the recorded brief decides ------------------------------
mkdir -p "$SPOOL_ROOT/c-078/lifetime"; cp "$B/r7.md" "$SPOOL_ROOT/c-078/lifetime/brief.md"
printf '# Brief: you are c-078@box-a again (hourly rotation r)\n' >"$T_TMP/c-078.seed.md"
s="$(seed "$T_FEAT" claude c-078 "$T_TMP/c-078.seed.md" "$T_TMP/p-rot")"
eq "4. a rotated review seat's seed carries the rule once" 1 "$(copies "$s")"
cp "$B/code.md" "$SPOOL_ROOT/c-078/lifetime/brief.md"
s="$(seed "$T_FEAT" claude c-078 "$T_TMP/c-078.seed.md" "$T_TMP/p-rot2")"
has "4. a rotated coding lane's seed is rendered" "Your spool agent id is c-078" "$s"
eq "4. ... without the rule" 0 "$(copies "$s")"

# --- 5. spawn-chain-core: chain and task, claude and grok -------------------
chain() {  # FEAT_DIR SCRIPT BRIEF -> the printed command
  local a=(- "$T_TMP/repo" "$3")
  case "$2" in claude-task) a=(c-007 "$T_TMP/repo" "$3") ;; grok-task) a=(g-008 "$T_TMP/repo" "$3") ;; esac
  CHAIN_PRINT=1 CLAUDE_BIN=claude GROK_BIN=grok SPOOL_ORCHESTRATOR_ID=c-001 bash "$1/scripts/spawn-$2.sh" "${a[@]}" 2>&1
}
for v in claude-chain grok-chain claude-task grok-task; do
  has "5. $v: a review prompt opens with the truth rule, then the scope rule" "\"$TRUTH $RULE " "$(chain "$T_FEAT" "$v" "$B/r7.md")"
  out="$(chain "$T_FEAT" "$v" "$B/code.md")"
  has "5. $v: a coding prompt is rendered" "\"$TRUTH " "$out"
  eq "5. $v: ... without the scope rule" 0 "$(copies "$out")"
  out="$(chain "$CTL" "$v" "$B/r7.md")"
  has "5. $v: control renders a review prompt" "\"$TRUTH " "$out"
  eq "5. $v: control (old source): no scope rule -> FAIL" 0 "$(copies "$out")"
done

# --- 6. one seat of a two-seat review (SPL-8408) ----------------------------
SPLIT="$(cat "$T_FEAT/assets/seed-review-split.txt" 2>/dev/null)"
[ -n "$SPLIT" ] || SPLIT="TWO-SEAT REVIEW <HALF>"
eq "6. the split rule is one line" 1 "$(wc -l <"$T_FEAT/assets/seed-review-split.txt" 2>/dev/null || echo 0)"
for w in "two cross-vendor R7 seats review it at once and the work is SPLIT" "Your half is <HALF>" \
  "a FAIL from either seat sends the change back" "each red control red on origin/master and green on head" "NOT RUN <test>: TESTS half"; do
  has "6. the split rule says: ${w:0:60}" "$w" "$SPLIT"
done
printf 'Review-Half: CODE\nReview-Pair: c003-spl12-tests-r7\n' | cat "$B/r7.md" - >"$B/c003-spl12-r7.md"
printf 'Review-Half: TESTS\nReview-Pair: c003-spl12-r7\n' | cat "$B/r7.md" - >"$B/c003-spl12-tests-r7.md"
printf 'Review-Half: CODE\n' | cat "$B/about.md" - >"$B/codehalf.md"
CTL2="$T_TMP/ctl2/spawn-agents"; mkdir -p "$CTL2"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$T_FEAT/assets" "$CTL2/"
sed -i '/^  spool_review_split_seed "\$@"$/d' "$CTL2/lib/review-scope.inc.sh"
check "6. control: the old source does not render the split rule" sh -c "! grep -n '^  spool_review_split_seed' '$CTL2/lib/review-scope.inc.sh'"
splits() { grep -oF -- "TWO-SEAT REVIEW (owner HUM-10" <<<"$1" | wc -l; }
for k in claude grok agy; do
  case "$k" in claude) id='c-081' ;; grok) id='g-081' ;; agy) id='a-081' ;; esac
  for h in CODE TESTS; do
    f="$B/c003-spl12-r7.md"; [ "$h" = CODE ] || f="$B/c003-spl12-tests-r7.md"
    s="$(seed "$T_FEAT" "$k" "$id" "$f" "$T_TMP/p6-$k-$h")"
    has "6. $k $h: truth, scope rule, then the split rule with its half" "$TRUTH $RULE ${SPLIT//<HALF>/$h} As your VERY FIRST action" "$s"
    eq "6. $k $h: ... once" 1 "$(splits "$s")"
    c="$(seed "$CTL2" "$k" "$id" "$f" "$T_TMP/c6-$k-$h")"
    has "6. $k $h: control renders the review seed" "$TRUTH $RULE As your VERY FIRST action" "$c"
    eq "6. $k $h: control (old source): no split rule -> FAIL" 0 "$(splits "$c")"
  done
  eq "6. $k: a one-seat review seed has no split rule" 0 "$(splits "$(seed "$T_FEAT" "$k" "$id" "$B/r7.md" "$T_TMP/p6-$k-one")")"
  eq "6. $k: a coding brief with a Review-Half: line has none" 0 "$(splits "$(seed "$T_FEAT" "$k" "$id" "$B/codehalf.md" "$T_TMP/p6-$k-cd")")"
done
for v in claude-task grok-chain; do
  has "6. $v: the TESTS half's prompt carries the split rule" "\"$TRUTH $RULE ${SPLIT//<HALF>/TESTS} " "$(chain "$T_FEAT" "$v" "$B/c003-spl12-tests-r7.md")"
  eq "6. $v: control (old source): none -> FAIL" 0 "$(splits "$(chain "$CTL2" "$v" "$B/c003-spl12-tests-r7.md")")"
done
t_done
