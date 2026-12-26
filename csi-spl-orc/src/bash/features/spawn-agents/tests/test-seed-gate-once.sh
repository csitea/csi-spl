#!/usr/bin/env bash
# Gate a change once (spec 206 row R03, F1 + F6; SPL-7832): every git lane's
# seed asks for do_spl_review_ready ONCE before the review, leaves the land
# gate to the push worker and the hook, and never asks to re-run the gate by
# hand after a rebase (the old DEPLOY-GATE (a) "AGAIN after the mandatory
# rebase" and INTEGRATION (3) "then re-run the module tests").
# A lander with an unchanged patch is not asked for the run (SPL-9498): the
# land gate runs the same parts. An author's seed keeps it.
# Renders the seed each of the five launchers writes (SPAWN_DRY_RUN=1,
# SPAWN_PLAN_DIR/prompt.txt). Control: the same launchers with the old (a)
# and (3) text put back -> the re-run is asked for and review-ready is not.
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

OLD_A="(a) 'cd csi-spl-iac \&\& .\/run -a do_check_pre_push' before EVERY push and AGAIN after the mandatory rebase;"
OLD_3="then re-run the module tests."
CTL="$T_TMP/ctl/spawn-agents"; mkdir -p "$CTL"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$CTL/"
sed -i "s/(a) Once, after your last branch push and before READY: .* after a rebase;/${OLD_A}/; s/; the module tests ran in DEPLOY-GATE (a), never again by hand\./, ${OLD_3}/" \
  "$CTL/scripts/spawn-core.inc.sh"
check "control: the old (a) text is back in the copy" grep -q 'AGAIN after the mandatory rebase' "$CTL/scripts/spawn-core.inc.sh"
check "control: the old (3) text is back in the copy" grep -q 're-run the module tests' "$CTL/scripts/spawn-core.inc.sh"

seed() {  # SCRIPTS_DIR KIND ID PLAN -> prints the rendered seed
  mkdir -p "$4"
  SPAWN_PLAN_DIR="$4" bash "$1/spawn-$2.sh" "$3" "$T_TMP/repo" "$T_TMP/brief.md" "gate once" >"$4/out" 2>&1
  cat "$4/prompt.txt" 2>/dev/null
}

for k in claude grok agy qwen mistral; do
  id="c-079"; [ "$k" = grok ] && id="g-079"; [ "$k" = agy ] && id="a-079"
  [ "$k" = qwen ] && id="q-079"; [ "$k" = mistral ] && id="m-079"
  s="$(seed "$T_SCRIPTS" "$k" "$id" "$T_TMP/plan-$k")"
  has "$k: renders a seed" "Your spool agent id is ${id}" "$s"
  has "$k: (a) runs review-ready once before READY" "(a) Once, after your last branch push and before READY: 'cd csi-spl-orc && sudo -u " "$s"
  has "$k: ... under its own id" "env AGENT_ID=${id} ./run -a do_spl_review_ready'" "$s"
  has "$k: ... its self-check line goes in the READY" "its 'self-check:' line goes in your READY." "$s"
  has "$k: ... a lander runs it only when its patch changed (SPL-9498)" "goes in your READY. A lander: only if its patch changed. The push worker" "$s"
  has "$k: the push worker runs the land gate" "The push worker runs the land gate" "$s"
  has "$k: never re-run the gate by hand after a rebase" "never re-run the gate by hand after a rebase" "$s"
  has "$k: (3) rebases before every push, no re-test by hand" "(3) Before EVERY push: FETCH then 'git rebase origin/master'; the module tests ran in DEPLOY-GATE (a), never again by hand." "$s"
  hasnt "$k: (a) no longer asks for the gate AGAIN after the rebase" "AGAIN after the mandatory rebase" "$s"
  hasnt "$k: (3) no longer asks to re-run the module tests" "re-run the module tests" "$s"
  has "$k: (b) the store / migration full tier stays" "must run on POSTGRES" "$s"
  has "$k: the lint command stays" "do_check_pre_push_lint" "$s"
  c="$(seed "$CTL/scripts" "$k" "$id" "$T_TMP/ctl-$k")"
  has "$k: control renders a seed" "Your spool agent id is ${id}" "$c"
  has "$k: control (old text): the gate is asked for AGAIN after the rebase -> FAIL" "AGAIN after the mandatory rebase" "$c"
  hasnt "$k: control (old text): no review-ready -> FAIL" "do_spl_review_ready" "$c"
done
t_done
