#!/usr/bin/env bash
# SPOOL_GIT_USER (SPL-8469) lands in the `sudo -u` lines of every seed, so it
# must be an OS user name (SPL-8515 W1), and the claude and grok task seeds of
# spawn-chain-core name it too (SPL-8515 N1).
#
#   1. spool_git_user: unset or empty -> SPOOL_BOX_USER; a POSIX user name ->
#      itself; 'bad;id', a space, a leading dash, blanks only -> non-zero,
#      nothing on stdout, one stderr line naming SPOOL_GIT_USER.
#   2. spawn-claude.sh (SPAWN_DRY_RUN=1) with a bad box.env value: refused,
#      no seed carries it.
#   3. spawn-{claude,grok}-task.sh (CHAIN_PRINT=1): unset -> the box user;
#      set -> the git user; bad -> refused, nothing printed carries it.
# Control: the same launchers from origin's pre-fix source take the bad
# value and print it into a `sudo -u` line.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
unset SPOOL_GIT_USER
export SPAWN_DRY_RUN=1 SPOOL_BIN=/opt/x/spool MISTRAL_BIN=/opt/x/vibe SPOOL_MISTRAL_MAX_PRICE=1
export SPAWN_GIT_IDENTITY='FirstName LastName <dev@example.com>'
export CLAUDE_BIN=claude GROK_BIN=grok SPOOL_ORCHESTRATOR_ID=c-001
printf 'env:\n  box:\n    agent_model:\n      default: { claude: "" }\n' > "$T_TMP/model-empty.yaml"
export SPOOL_AGENT_MODEL_CNF="$T_TMP/model-empty.yaml"
echo brief > "$T_TMP/brief.md"
git init -q --bare "$T_TMP/origin.git"
git init -q "$T_TMP/repo"
git -C "$T_TMP/repo" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m init
git -C "$T_TMP/repo" branch -M master
git -C "$T_TMP/repo" remote add origin "$T_TMP/origin.git"
git -C "$T_TMP/repo" push -q origin master 2>/dev/null
BAD=('bad;id' 'a b' '-x' '   ')

# --- 1. spool_git_user ------------------------------------------------------
gu() {  # VALUE|- -> stdout, then "rc=<rc> err=<stderr lines>"; - = unset
  local o e rc
  e="$T_TMP/gu.err"
  if [ "$1" = - ]; then
    o="$(bash -c '. "$1/lib/spool-env.inc.sh"; unset SPOOL_GIT_USER; spool_git_user' _ "$T_FEAT" 2>"$e")"; rc=$?
  else
    o="$(SPOOL_GIT_USER="$1" bash -c '. "$1/lib/spool-env.inc.sh"; spool_git_user' _ "$T_FEAT" 2>"$e")"; rc=$?
  fi
  printf '%s|rc=%s|err=%s' "$o" "$rc" "$(grep -c . "$e")"
  [ "$rc" = 0 ] || grep -q SPOOL_GIT_USER "$e" || printf '|no-key-named'
}
eq "1. unset -> the box user" "${SPOOL_BOX_USER}|rc=0|err=0" "$(gu -)"
eq "1. empty -> the box user" "${SPOOL_BOX_USER}|rc=0|err=0" "$(gu '')"
eq "1. a user name -> itself" "git-user-x|rc=0|err=0" "$(gu git-user-x)"
eq "1. _svc1 -> itself" "_svc1|rc=0|err=0" "$(gu _svc1)"
for v in "${BAD[@]}"; do
  eq "1. '$v' -> rc 1, nothing printed, one stderr line naming the key" "|rc=1|err=1" "$(gu "$v")"
done

# --- 2. a git-lane seed refuses a bad box.env value -------------------------
seed() {  # SCRIPTS_DIR PLAN -> "rc=<rc>" then the seed, if any
  mkdir -p "$2"
  SPAWN_PLAN_DIR="$2" bash "$1/spawn-claude.sh" c-079 "$T_TMP/repo" "$T_TMP/brief.md" guide >"$2/out" 2>&1
  printf 'rc=%s\n' "$?"; cat "$2/prompt.txt" 2>/dev/null
}
s="$(seed "$T_SCRIPTS" "$T_TMP/plan-ok")"
has "2. no key: the seed renders" "rc=0" "$s"
has "2. no key: the push names the box user" "sudo -u ${SPOOL_BOX_USER} env AGENT_ID=c-079 " "$s"
n=0
for v in "${BAD[@]}"; do
  n=$((n + 1)); printf 'SPOOL_GIT_USER=%s\n' "$v" >"$SPOOL_ROOT/box.env"
  s="$(seed "$T_SCRIPTS" "$T_TMP/plan-bad$n")"
  hasnt "2. box.env '$v': refused" "rc=0" "$s"
  hasnt "2. box.env '$v': no seed carries it" "sudo -u ${v}" "$s"
  has "2. box.env '$v': the refusal names the key" "SPOOL_GIT_USER" "$(cat "$T_TMP/plan-bad$n/out")"
done
rm -f "$SPOOL_ROOT/box.env"

# --- 3. spawn-chain-core task_main (claude and grok) ------------------------
task() {  # SCRIPTS_DIR KIND ID -> the printed command, then "rc=<rc>"
  bash "$1/spawn-$2-task.sh" "$3" "$T_TMP/repo" /b/t.md 2>&1; printf '\nrc=%s' "$?"
}
for k in claude grok; do
  id=c-007; [ "$k" = grok ] && id=g-008
  out="$(CHAIN_PRINT=1 task "$T_SCRIPTS" "$k" "$id")"
  has "3. $k task, no key: git as the box user" "git as the box user 'sudo -u ${SPOOL_BOX_USER}'" "$out"
  out="$(CHAIN_PRINT=1 SPOOL_GIT_USER=git-user-x task "$T_SCRIPTS" "$k" "$id")"
  has "3. $k task, SPOOL_GIT_USER set: git as that user" "'sudo -u git-user-x'" "$out"
  hasnt "3. $k task, SPOOL_GIT_USER set: not the box user" "'sudo -u ${SPOOL_BOX_USER}'" "$out"
  for v in "${BAD[@]}"; do
    out="$(CHAIN_PRINT=1 SPOOL_GIT_USER="$v" task "$T_SCRIPTS" "$k" "$id")"
    hasnt "3. $k task, '$v': refused" "rc=0" "$out"
    hasnt "3. $k task, '$v': no command carries it" "sudo -u ${v}" "$out"
  done
done

# --- control: the pre-fix source takes the bad value ------------------------
CTL="$T_TMP/ctl/spawn-agents"; mkdir -p "$CTL"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$CTL/"
sed -i 's/^  spool_git_user >\/dev\/null || exit 2$/  :/' "$CTL/scripts/spawn-core.inc.sh"
sed -i 's/^  gu="\$(spool_git_user)" || return 1$/  gu="${SPOOL_GIT_USER:-$SPOOL_BOX_USER}"/' "$CTL/scripts/spawn-core.inc.sh"
sed -i 's/^  gu="\$(spool_git_user)" || exit 2$/  gu="${SPOOL_GIT_USER:-$SPOOL_BOX_USER}"/' "$CTL/scripts/spawn-chain-core.inc.sh"
printf 'SPOOL_GIT_USER=%s\n' 'bad;id' >"$SPOOL_ROOT/box.env"
has "control: the unchecked seed takes 'bad;id' -> FAIL" "sudo -u bad;id" "$(seed "$CTL/scripts" "$T_TMP/plan-ctl")"
rm -f "$SPOOL_ROOT/box.env"
has "control: the unchecked task takes 'bad;id' -> FAIL" "sudo -u bad;id" "$(CHAIN_PRINT=1 SPOOL_GIT_USER='bad;id' task "$CTL/scripts" claude c-007)"
t_done
