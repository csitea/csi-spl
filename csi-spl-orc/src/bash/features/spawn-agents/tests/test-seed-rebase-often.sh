#!/usr/bin/env bash
# The rebase-often rule reaches every kind's seed (owner HUM-10, t1 feb11733,
# msgs ef52136a, aa85a2c3; SPL-8224): INTEGRATION (3b) tells a lane with
# unlanded work to rebase onto origin/master every 5 min (owner msg fe763590); was hourly or at 10
# commits behind, plain (never -i), no gate, a conflict aborted and posted as BLOCKED.
# Renders the seed each of the five launchers writes in a git repo
# (SPAWN_DRY_RUN=1, SPAWN_PLAN_DIR/prompt.txt). Control: the same launchers
# with the rule's one home (REBASE_OFTEN in spawn-core.inc.sh) removed, as on
# the parent -> the rule is missing for every kind.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
export SPAWN_DRY_RUN=1 SPOOL_BIN=/opt/x/spool MISTRAL_BIN=/opt/x/vibe SPOOL_MISTRAL_MAX_PRICE=1
export SPAWN_GIT_IDENTITY='FirstName LastName <dev@example.com>'
echo brief > "$T_TMP/brief.md"
git init -q --bare "$T_TMP/origin.git"
git init -q "$T_TMP/repo" && git -C "$T_TMP/repo" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m init
git -C "$T_TMP/repo" branch -M master
git -C "$T_TMP/repo" remote add origin "$T_TMP/origin.git"
git -C "$T_TMP/repo" push -q origin master 2>/dev/null

CTL="$T_TMP/ctl/spawn-agents"; mkdir -p "$CTL"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$CTL/"
sed -i '/^  REBASE_OFTEN=/d; s/ (3b) \${REBASE_OFTEN}//' "$CTL/scripts/spawn-core.inc.sh"
check "control: the parent source has no REBASE_OFTEN" sh -c "! grep -q 'REBASE_OFTEN[=}]' '$CTL/scripts/spawn-core.inc.sh'"

seed() {  # SCRIPTS_DIR KIND ID PLAN -> prints the rendered seed
  mkdir -p "$4"
  SPAWN_PLAN_DIR="$4" bash "$1/spawn-$2.sh" "$3" "$T_TMP/repo" "$T_TMP/brief.md" "rebase often" >"$4/out" 2>&1
  cat "$4/prompt.txt" 2>/dev/null
}
for k in claude grok agy qwen mistral; do
  id='c-079'; [ "$k" = grok ] && id='g-079'; [ "$k" = agy ] && id='a-079'
  [ "$k" = qwen ] && id='q-079'; [ "$k" = mistral ] && id='m-079'
  s="$(seed "$T_SCRIPTS" "$k" "$id" "$T_TMP/plan-$k")"
  has "$k: INTEGRATION (3b) carries the rule, before (4)" "(3b) REBASE OFTEN: while this branch holds commits not on origin/master, rebase onto it every 5 min (git fetch --all -p, git pull --rebase, git rebase origin/master; identity of (6)); commit first, never stash; plain, never -i; no gate or push for it (at landing); a conflict: stop, git rebase --abort, post 'BLOCKED BY rebase conflict with <sha / lane> IN <your topic>, BECAUSE <files>', same line to the orchestrator. The pre-push hook refuses a push that does not hold origin/master (SPL-9517). (4) Push only" "$s"
  c="$(seed "$CTL/scripts" "$k" "$id" "$T_TMP/ctl-$k")"
  has "$k: control renders a seed" "Your spool agent id is ${id}" "$c"
  hasnt "$k: control (parent source): the rule is missing -> FAIL" "REBASE OFTEN" "$c"
done
t_done
