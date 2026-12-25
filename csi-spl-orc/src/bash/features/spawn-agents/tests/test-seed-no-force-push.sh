#!/usr/bin/env bash
# The never-force-push rule reaches every kind (owner HUM-10 2026-10-10, msgs
# 853a4084, 9c482b22, 1cdfa5ba: "change the rules for all of the other agent
# types as well"; 1ca01c83: "NOBODY PUSH FORCE'S TO THE MASTER. ONLY AFTER
# EXPLICIT APPROVAL FROM ME"). Renders the seed each of the five launchers writes for a new
# seat (SPAWN_DRY_RUN=1, SPAWN_PLAN_DIR/prompt.txt), in a git repo and in a
# plain dir, and asserts the rule is in it. Control: the same launchers with
# the rule's one home (NO_FORCE in spawn-core.inc.sh) removed, as before the
# rule -> the line is missing for every kind.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
export SPAWN_DRY_RUN=1 SPOOL_BIN=/opt/x/spool MISTRAL_BIN=/opt/x/vibe SPOOL_MISTRAL_MAX_PRICE=1
export SPAWN_GIT_IDENTITY='FirstName LastName <dev@example.com>'
RULE="NO FORCE-PUSH. No agent force-pushes master (\`--force\`, \`--force-with-lease\`, \`+ref\`) without the owner's explicit approval of that one push; even then the owner decides who does it, often by hand. Ask and wait; an approval is never permission to go ahead alone. A refused push means someone landed first: fetch, rebase onto origin/master, re-test, push again; never SPL_PREPUSH_OVERRIDE it through. Owner: \"Everyone respects the work of the others. We are team and not a bunch of selfish cawboys\" (2026-10-10). Your OWN feature branch only: --force-with-lease=<branch>:<the sha origin has> (owner msg 1e08fba6)."
echo brief > "$T_TMP/brief.md"
mkdir -p "$T_TMP/plain"
git init -q --bare "$T_TMP/origin.git"
git init -q "$T_TMP/repo" && git -C "$T_TMP/repo" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m init
git -C "$T_TMP/repo" branch -M master
git -C "$T_TMP/repo" remote add origin "$T_TMP/origin.git"
git -C "$T_TMP/repo" push -q origin master 2>/dev/null

# The control tree: this feature's scripts and lib, with the old source of
# spawn-core.inc.sh (the NO_FORCE definition and its rendering removed).
CTL="$T_TMP/ctl/spawn-agents"; mkdir -p "$CTL"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$CTL/"
sed -i '/^NO_FORCE=/d; s/ \${NO_FORCE}//' "$CTL/scripts/spawn-core.inc.sh"
check "control: the old source has no NO_FORCE definition" sh -c "! grep -qE '^NO_FORCE=|[{]NO_FORCE[}]' '$CTL/scripts/spawn-core.inc.sh'"

seed() {  # SCRIPTS_DIR KIND ID WORKDIR PLAN -> prints the rendered seed
  mkdir -p "$5"
  SPAWN_PLAN_DIR="$5" bash "$1/spawn-$2.sh" "$3" "$4" "$T_TMP/brief.md" "no force" >"$5/out" 2>&1
  cat "$5/prompt.txt" 2>/dev/null
}

for k in claude grok agy qwen mistral; do
  id=CLE-79; [ "$k" = grok ] && id=GRK-79; [ "$k" = agy ] && id=AGY-79
  [ "$k" = qwen ] && id=QWN-79; [ "$k" = mistral ] && id=m-079
  for w in repo plain; do
    s="$(seed "$T_SCRIPTS" "$k" "$id" "$T_TMP/$w" "$T_TMP/plan-$k-$w")"
    has "$k/$w: the rendered seed carries the never-force-push rule" "$RULE" "$s"
    hasnt "$k/$w: ... once, not a second copy" "$RULE"*"$RULE" "$s"
    c="$(seed "$CTL/scripts" "$k" "$id" "$T_TMP/$w" "$T_TMP/ctl-$k-$w")"
    has "$k/$w: control renders a seed" "Your spool agent id is ${id}" "$c"
    hasnt "$k/$w: control (old source): the rule is missing -> FAIL" "$RULE" "$c"
  done
  # In a repo, INTEGRATION (4) points at the rule instead of keeping a copy.
  has "$k/repo: INTEGRATION (4) points at the rule" "(rejected: 'FETCH --force', then NO FORCE-PUSH below)" "$(cat "$T_TMP/plan-$k-repo/prompt.txt")"
done

# SPL-3482: the DEPLOY-GATE offered 'emergency bypass only: SPL_PREPUSH_OVERRIDE=1
# git push …, and tell <orch>', so an orchestrator's yes read as enough (c-001
# msg 568e5cac, 2026-10-25). Fleet rule 46 (fleet-rules-index.md): the override
# only on the owner's approval of that one push. Every seed sentence naming
# the override must name the owner or forbid it. Control: the old wording.
override_ok() {  # SEED -> 0 when every sentence naming the override names the owner's go or a never
  local s; while IFS= read -r s; do
    case "$s" in *SPL_PREPUSH_OVERRIDE*) case "$s" in *"owner's"*|*"never SPL_PREPUSH_OVERRIDE"*) ;; *) return 1 ;; esac ;; esac
  done < <(printf '%s\n' "$1" | sed 's/\. /.\n/g')
}
OLD_GATE="emergency bypass only: 'SPL_PREPUSH_OVERRIDE=1 git push …', and tell \${SPOOL_ORCHESTRATOR_ID}."
NEW_GATE="SPL_PREPUSH_OVERRIDE only on the owner's go for that one push, never an agent's."
OCTL="$T_TMP/octl/spawn-agents"; mkdir -p "$OCTL"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$OCTL/"
OLD_GATE="$OLD_GATE" NEW_GATE="$NEW_GATE" python3 - "$OCTL/scripts/spawn-core.inc.sh" <<'PY'
import os, sys
p = sys.argv[1]; s = open(p, encoding="utf-8").read()
open(p, "w", encoding="utf-8").write(s.replace(os.environ["NEW_GATE"], os.environ["OLD_GATE"]))
PY
check "override control: the old source carries the emergency bypass" grep -qF "emergency bypass only" "$OCTL/scripts/spawn-core.inc.sh"
for k in claude mistral; do
  id=CLE-79; [ "$k" = mistral ] && id=m-079
  s="$(cat "$T_TMP/plan-$k-repo/prompt.txt")"
  has "$k/repo: the DEPLOY-GATE gives the override to the owner's go only" "$NEW_GATE" "$s"
  check "$k/repo: no seed sentence offers the override without the owner" override_ok "$s"
  c="$(seed "$OCTL/scripts" "$k" "$id" "$T_TMP/repo" "$T_TMP/octl-$k")"
  has "$k/repo: override control renders the old DEPLOY-GATE" "emergency bypass only" "$c"
  if override_ok "$c"; then nok "$k/repo: override control (old wording) -> FAIL"; else ok "$k/repo: override control (old wording) -> FAIL"; fi
done
t_done
