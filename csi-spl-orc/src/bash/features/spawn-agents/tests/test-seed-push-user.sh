#!/usr/bin/env bash
# The push user (SPL-8515): a git lane's seed names ONE user for its git, its
# push (INTEGRATION (4)), the ff-merge (5), the dev-guide ack (STEP 0) and
# review-ready (DEPLOY-GATE (a)): spool_push_user, SPOOL_PUSH_USER (environment,
# else box.env), else SPOOL_BOX_USER. On a box where only the agent user holds
# the push key, a seed that said the box user failed every first push (three
# landers on one box, 2026-12-19).
# Renders the seed each of the five launchers writes in a git repo
# (SPAWN_DRY_RUN=1, SPAWN_PLAN_DIR/prompt.txt): with SPOOL_PUSH_USER set in the
# box config to a user other than SPOOL_BOX_USER the seed names it; unset it
# names SPOOL_BOX_USER. Control: the same launchers with the parent text
# (every line 'sudo -u ${SPOOL_BOX_USER}') -> the push user is missing.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
unset SPOOL_PUSH_USER
export SPAWN_DRY_RUN=1 SPOOL_BIN=/opt/x/spool MISTRAL_BIN=/opt/x/vibe SPOOL_MISTRAL_MAX_PRICE=1
export SPAWN_GIT_IDENTITY='FirstName LastName <dev@example.com>'
echo brief >"$T_TMP/brief.md"
git init -q --bare "$T_TMP/origin.git"
git init -q "$T_TMP/repo" && git -C "$T_TMP/repo" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m init
git -C "$T_TMP/repo" branch -M master
git -C "$T_TMP/repo" remote add origin "$T_TMP/origin.git"
git -C "$T_TMP/repo" push -q origin master 2>/dev/null
mkdir -p "$T_TMP/repo/csi-spl-doc/doc/md" && echo guide >"$T_TMP/repo/csi-spl-doc/doc/md/developer-guide.md"

BU="$SPOOL_BOX_USER" PU="push-user-x"
CTL="$T_TMP/ctl/spawn-agents"; mkdir -p "$CTL"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$CTL/"
sed -i 's/; _sp_pu="\$(spool_push_user)"//; s/sudo -u \${_sp_pu}/sudo -u ${SPOOL_BOX_USER}/g' "$CTL/scripts/spawn-core.inc.sh"
check "control: the parent source has no push user" sh -c "! grep -q '_sp_pu[=}]' '$CTL/scripts/spawn-core.inc.sh'"

seed() {  # SCRIPTS_DIR KIND ID PLAN -> prints the rendered seed
  mkdir -p "$4"
  SPAWN_PLAN_DIR="$4" bash "$1/spawn-$2.sh" "$3" "$T_TMP/repo" "$T_TMP/brief.md" "push user" >"$4/out" 2>&1
  cat "$4/prompt.txt" 2>/dev/null
}
lines() {  # KIND ID USER SEED: the five git lines name USER
  local br="${2}-push-user"
  has "$1: all git as the user" "all git as 'sudo -u ${3}'." "$4"
  has "$1: (4) pushes as the user" "(4) Push only with 'cd csi-spl-orc && sudo -u ${3} env AGENT_ID=${2} PUSH_BRANCH=review/${br} ./run -a do_spl_push_master'" "$4"
  has "$1: (5) ff-merges as the user" "'sudo -u ${3} git -C ${T_TMP}/repo merge --ff-only origin/master'" "$4"
  has "$1: STEP 0 acks the guide as the user" "'cd csi-spl-orc && sudo -u ${3} env AGENT_ID=${2} DEV_GUIDE_ACK=yes ./run -a do_dev_guide_ack'" "$4"
  has "$1: (a) review-ready as the user" "'cd csi-spl-orc && sudo -u ${3} env AGENT_ID=${2} ./run -a do_spl_review_ready'" "$4"
}

for k in claude grok agy qwen mistral; do
  id="c-079"; [ "$k" = grok ] && id="g-079"; [ "$k" = agy ] && id="a-079"
  [ "$k" = qwen ] && id="q-079"; [ "$k" = mistral ] && id="m-079"
  rm -f "$SPOOL_ROOT/box.env"
  s="$(seed "$T_SCRIPTS" "$k" "$id" "$T_TMP/unset-$k")"
  has "$k: unset: renders a seed" "Your spool agent id is ${id}" "$s"
  lines "$k unset" "$id" "$BU" "$s"
  mkdir -p "$SPOOL_ROOT" && echo "SPOOL_PUSH_USER=${PU}" >"$SPOOL_ROOT/box.env"
  s="$(seed "$T_SCRIPTS" "$k" "$id" "$T_TMP/set-$k")"
  has "$k: set: renders a seed" "Your spool agent id is ${id}" "$s"
  lines "$k set" "$id" "$PU" "$s"
  hasnt "$k set: no 'all git as' the box user" "all git as 'sudo -u ${BU}'" "$s"
  hasnt "$k set: no push or ack as the box user" "sudo -u ${BU} env AGENT_ID=" "$s"
  hasnt "$k set: no ff-merge as the box user" "sudo -u ${BU} git " "$s"
  c="$(seed "$CTL/scripts" "$k" "$id" "$T_TMP/ctl-$k")"
  has "$k: control renders a seed" "Your spool agent id is ${id}" "$c"
  hasnt "$k: control (parent text): (4) names the push user -> FAIL" "sudo -u ${PU} env AGENT_ID=${id} PUSH_BRANCH=" "$c"
  has "$k: control (parent text): (4) names the box user" "sudo -u ${BU} env AGENT_ID=${id} PUSH_BRANCH=" "$c"
done
rm -f "$SPOOL_ROOT/box.env"
. "$T_FEAT/lib/spool-env.inc.sh"
eq "SPOOL_PUSH_USER is a box config key" 1 "$(printf '%s\n' $SPOOL_BOX_ENV_KEYS | grep -cx SPOOL_PUSH_USER)"
eq "spool_push_user: unset = the box user" "$BU" "$(SPOOL_PUSH_USER='' spool_push_user)"
eq "spool_push_user: the key wins" "$PU" "$(SPOOL_PUSH_USER="$PU" spool_push_user)"
t_done
