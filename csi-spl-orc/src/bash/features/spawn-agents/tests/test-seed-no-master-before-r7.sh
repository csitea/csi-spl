#!/usr/bin/env bash
# No master before R7 (SPL-8463; owner FINAL order 67117faf, Qto item
# 43913d8e "WORKER: one change, push, READY, exit at once"): every git lane's
# seed says push your BRANCH review/<branch>, NEVER master before an R7 PASS
# on your head AND the dispatch holder's GO; then do_spl_review_ready, READY,
# exit at once. The old INTEGRATION (2) "after 20 min unpushed, land what is
# green" sent unreviewed code to master (SPL-8459 50f35de20f, SPL-8449
# 5f3ff7ff9d, 2026-12-18).
# Renders the seed each of the five launchers writes in a git repo
# (SPAWN_DRY_RUN=1, SPAWN_PLAN_DIR/prompt.txt). Control: the same launchers
# with the rule's one home (LAND_RULE in spawn-core.inc.sh) taken out and the
# old (2) sentence put back, as on the parent -> the rule is missing and
# "land what is green" is back, for every kind.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
export SPAWN_DRY_RUN=1 SPOOL_BIN=/opt/x/spool MISTRAL_BIN=/opt/x/vibe SPOOL_MISTRAL_MAX_PRICE=1
export SPAWN_GIT_IDENTITY='FirstName LastName <dev@example.com>'
echo brief >"$T_TMP/brief.md"
git init -q --bare "$T_TMP/origin.git"
git init -q "$T_TMP/repo" && git -C "$T_TMP/repo" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m init
git -C "$T_TMP/repo" branch -M master
git -C "$T_TMP/repo" remote add origin "$T_TMP/origin.git"
git -C "$T_TMP/repo" push -q origin master 2>/dev/null

OLD_2="Push CONTINUOUSLY: every commit at once, never more than ONE unpushed, after 20 min unpushed, land what is green; fast parts before slow ones; a failing item never holds back the passing ones."
CTL="$T_TMP/ctl/spawn-agents"; mkdir -p "$CTL"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$CTL/"
sed -i "/^  LAND_RULE=/d; s/ \${LAND_RULE}/ ${OLD_2}/" "$CTL/scripts/spawn-core.inc.sh"
check "control: the parent source has no LAND_RULE" sh -c "! grep -q 'LAND_RULE[=}]' '$CTL/scripts/spawn-core.inc.sh'"

seed() {  # SCRIPTS_DIR KIND ID PLAN -> prints the rendered seed
  mkdir -p "$4"
  SPAWN_PLAN_DIR="$4" bash "$1/spawn-$2.sh" "$3" "$T_TMP/repo" "$T_TMP/brief.md" "no master" >"$4/out" 2>&1
  cat "$4/prompt.txt" 2>/dev/null
}

for k in claude grok agy qwen mistral; do
  id="c-079"; [ "$k" = grok ] && id="g-079"; [ "$k" = agy ] && id="a-079"
  [ "$k" = qwen ] && id="q-079"; [ "$k" = mistral ] && id="m-079"
  br="${id}-no-master"
  s="$(seed "$T_SCRIPTS" "$k" "$id" "$T_TMP/plan-$k")"
  has "$k: renders a seed" "Your spool agent id is ${id}" "$s"
  has "$k: push your BRANCH continuously, to review/<branch>" "Push your BRANCH CONTINUOUSLY, never master: every commit at once (4)" "$s"
  has "$k: NEVER master before an R7 PASS and the holder's GO" "NEVER push master before an R7 PASS on your head AND the dispatch holder's GO." "$s"
  has "$k: (5) only the lander pushes master" "(5) The lander, after its PUSH_BRANCH=master push: landed only when 'FETCH --landed' exits 0" "$s"
  has "$k: (4) pushes the branch through the push worker" "env AGENT_ID=${id} PUSH_BRANCH=review/${br} ./run -a do_spl_push_master'" "$s"
  has "$k: then review-ready, READY, exit at once" "Done: DEPLOY-GATE (a), READY to the dispatch holder (issue, branch, head sha, tests, self-check line), then /exit-clean at once, no wait for a review, GO or ACCEPTED (owner order 67117faf)." "$s"
  has "$k: the lander lands after the PASS + GO, never the idle author" "never the author waiting idle" "$s"
  has "$k: a seat that commits nothing pushes nothing" "A seat that commits nothing (a review, a check, a role seat) pushes nothing; it sends its verdict or result." "$s"
  has "$k: (a) runs review-ready before READY" "(a) Once, after your last branch push and before READY: 'cd csi-spl-orc && sudo -u " "$s"
  has "$k: (a) a lander of an unchanged patch skips that run (SPL-9498)" "A lander: only if its patch changed." "$s"
  hasnt "$k: no 'land what is green'" "land what is green" "$s"
  hasnt "$k: no 'after 20 min unpushed'" "after 20 min unpushed" "$s"
  hasnt "$k: no 'before you ask for the review'" "before you ask for the review" "$s"
  has "$k: (3b) rebase often stays" "(3b) REBASE OFTEN" "$s"
  has "$k: (6) identity stays" "(6) LEAK-GATE" "$s"
  has "$k: no force-push stays" "NO FORCE-PUSH." "$s"
  c="$(seed "$CTL/scripts" "$k" "$id" "$T_TMP/ctl-$k")"
  has "$k: control renders a seed" "Your spool agent id is ${id}" "$c"
  has "$k: control (parent text): 'land what is green' is back -> FAIL" "land what is green" "$c"
  hasnt "$k: control (parent text): the rule is missing -> FAIL" "NEVER push master before an R7 PASS" "$c"
done
t_done
