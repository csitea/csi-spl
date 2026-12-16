#!/usr/bin/env bash
# main-checkout-ff-cron.sh - keep the box's MAIN checkout (the one about 25
# crontab lines run from: the box crons, the sweeps, the reaps, the login
# check) on trunk on its own timer (SPL-8010). Before it, that checkout moved
# only as a side effect of a spawn (spawn-core.inc.sh _spawn_sync_main) or a
# lane's closing step (5), so a cordoned or quiet box ran old cron code for
# hours (one box on 2026-12-14: at 04eb06272 from its 07:54Z cordon on). The
# <checkout>-desk-cron checkout already follows trunk on every line; this is
# the same for the main one, with the main one's rules: it is a branch
# checkout other tools read and lanes fast-forward, so it is only ever
# fast-forwarded, never reset, switched or checked out over.
#
# Each tick, under a non-blocking flock in the checkout's own git dir
# (<git dir>/main-checkout-ff.lock; busy -> exit 0, one SKIP line):
#   1. git fetch origin <trunk> (no prompt, bounded by MAIN_FF_FETCH_TIMEOUT)
#   2. HEAD == origin/<trunk>: nothing to do, exit 0, no line
#   3. REFUSED (exit 2, nothing touched), each reported once per state:
#        - a linked worktree (its path vanishes with its lane)
#        - not on the <trunk> branch (detached or another branch)
#        - tracked files changed (staged or not); untracked files do not
#          refuse: git itself refuses a fast-forward that would overwrite one
#        - HEAD not an ancestor of origin/<trunk> (local commits, diverged)
#   4. git merge --ff-only origin/<trunk>: "DO ... fast-forwarded" line, exit 0;
#      refused by git: FAIL, reported once, exit 1
# A report is one line in the cron log (stdout) and, the first time a state
# is seen, one spool note to the orchestrator (cpu-guard-cron.sh's sender:
# MAIN_FF_ALERT_FROM, else SPOOL_AGENT_ID, else LEASE_ORCH of
# <spool root>/dispatch/lease.conf). A clean tick forgets the states seen.
#
# Installed by do_install_box_crons as the row main-checkout-ff of
# cnf/box-crons/box-crons.manifest (`# csi-spl:box-cron:main-checkout-ff`), in
# the crontab of the user that runs the install, who must own the checkout.
#
# Env: MAIN_FF_TRUNK (default master), MAIN_FF_FETCH_TIMEOUT (s, default 120),
# MAIN_FF_STATE_DIR (the seen-state marks, default
# $HOME/.cache/<checkout basename>-main-ff), MAIN_FF_ALERT_FROM,
# MAIN_FF_ALERT_TO (default orchestrator), MAIN_FF_ALERT_SEND_BIN (default the
# checkout's spool-send.sh; `none` sends nothing), SPOOL_ROOT (default
# /var/spool-hub), MAIN_FF_ROOT (tests: the checkout, else the one this
# script sits in), MAIN_FF_ALLOW_WORKTREE=1 (tests).
#
# Exit: 0 at trunk, moved or skipped; 1 the fetch or the fast-forward failed;
# 2 refused (the states of step 3); 3 a missing tool or not a git checkout.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
# one_line TEXT: its first 300 characters on one line (no pipe: lint-sigpipe)
one_line() { local e="${1:0:300}"; printf '%s' "${e//$'\n'/ }"; }

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
# the box name comes from box.env (spl_box_name), never from the OS hostname
BOX_FUNC="$HERE/../../../lib/bash/funcs/spl-desk-box.func.sh"
# shellcheck source=/dev/null
[ -r "$BOX_FUNC" ] && . "$BOX_FUNC"
box() { if declare -F spl_box_name >/dev/null; then SPOOL_BOX_ENV="${SPOOL_BOX_ENV:-$SPOOL_ROOT/box.env}" spl_box_name; else printf box; fi; }
TRUNK="${MAIN_FF_TRUNK:-master}"
[[ "$TRUNK" =~ ^[A-Za-z0-9._/-]+$ ]] || { say "FATAL MAIN_FF_TRUNK is not a branch name: '$TRUNK'"; exit 3; }

missing=""
for t in git flock timeout; do command -v "$t" >/dev/null 2>&1 || missing="$missing $t"; done
[ -z "$missing" ] || { say "FATAL these tools are not on the PATH:$missing (PATH=$PATH)"; exit 3; }

ROOT="${MAIN_FF_ROOT:-$(git -C "$HERE" rev-parse --show-toplevel 2>/dev/null)}"
GD="$(git -C "${ROOT:-/nonexistent}" rev-parse --absolute-git-dir 2>/dev/null)"
[[ -n "$ROOT" && -n "$GD" ]] || { say "FATAL ${ROOT:-$HERE} is not a git checkout git can read (as $(id -un))"; exit 3; }
MARKS="${MAIN_FF_STATE_DIR:-$HOME/.cache/$(basename "$ROOT")-main-ff}"

alert_from() {
  local id
  for id in "${MAIN_FF_ALERT_FROM:-}" "${SPOOL_AGENT_ID:-}" \
    "$(sed -n 's/^LEASE_ORCH=//p' "$SPOOL_ROOT/dispatch/lease.conf" 2>/dev/null | tail -1)"; do
    [[ "$id" =~ ^([acgmq]-[0-9]{3}|[A-Z]{2,4}-[0-9]+)$ ]] && { printf '%s' "$id"; return 0; }
  done
  return 1
}

# report KEY LINE: the line always; the note only the first time KEY is seen
report() {
  local key="$1" line="$2" send="${MAIN_FF_ALERT_SEND_BIN:-$HERE/../features/spawn-agents/scripts/spool-send.sh}" from
  say "$line"
  [ -e "$MARKS/seen.$key" ] && return 0
  mkdir -p "$MARKS" 2>/dev/null && : >"$MARKS/seen.$key"
  [ "$send" = none ] && return 0
  [ -f "$send" ] || { say "WARN no spool-send.sh at $send: note not sent"; return 0; }
  from="$(alert_from)" || { say "WARN no agent id to send the note from (MAIN_FF_ALERT_FROM, SPOOL_AGENT_ID, LEASE_ORCH): not sent"; return 0; }
  if SPOOL_ROOT="$SPOOL_ROOT" bash "$send" --from "$from" --to "${MAIN_FF_ALERT_TO:-orchestrator}" --kind note \
    --task "main-checkout-ff-$(box)" \
    --body "MAIN CHECKOUT: $line. The crons that run from $ROOT keep running this code until it is fixed by hand (this cron never resets it)." \
    >/dev/null 2>&1; then say "INFO note sent"
  else say "WARN the note failed to send via $send"; fi
}

exec 9>"$GD/main-checkout-ff.lock" || { say "FATAL cannot open the lock $GD/main-checkout-ff.lock"; exit 3; }
flock -n 9 || { say "SKIP another move of $ROOT holds $GD/main-checkout-ff.lock"; exit 0; }

common="$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
if [ "$(readlink -f "$common")" != "$(readlink -f "$GD")" ] && [ "${MAIN_FF_ALLOW_WORKTREE:-0}" != 1 ]; then
  report worktree "REFUSED $ROOT is a linked worktree, not the main checkout: install this cron from the main checkout"; exit 2
fi

if ! err="$(GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never timeout "${MAIN_FF_FETCH_TIMEOUT:-120}" \
     git -C "$ROOT" fetch -q origin "$TRUNK" 2>&1)"; then
  say "FAIL git fetch origin $TRUNK in $ROOT: $(one_line "$err")"; exit 1
fi

head_sha="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)"
trunk_sha="$(git -C "$ROOT" rev-parse -q --verify "origin/$TRUNK" 2>/dev/null)"
[ -n "$trunk_sha" ] || { say "FAIL no origin/$TRUNK in $ROOT after the fetch"; exit 1; }
if [ "$head_sha" = "$trunk_sha" ]; then
  rm -f "$MARKS"/seen.* 2>/dev/null
  exit 0
fi

state="${head_sha:0:12}.${trunk_sha:0:12}"
behind="$(git -C "$ROOT" rev-list --count "HEAD..$trunk_sha" 2>/dev/null || echo '?')"
where="HEAD ${head_sha:0:9}, origin/$TRUNK ${trunk_sha:0:9}, $behind commit(s) behind"
branch="$(git -C "$ROOT" symbolic-ref -q --short HEAD 2>/dev/null)"
if [ "$branch" != "$TRUNK" ]; then
  report "off.$state" "REFUSED $ROOT is on '${branch:-a detached HEAD}', not $TRUNK ($where): not moved"; exit 2
fi
dirty="$(git -C "$ROOT" status --porcelain --untracked-files=no 2>/dev/null | sed -n 1,5p | tr '\n' ' ')"
if [ -n "$dirty" ]; then
  report "dirty.$state" "REFUSED $ROOT has changed tracked files ($where; ${dirty% }): not moved"; exit 2
fi
if ! git -C "$ROOT" merge-base --is-ancestor HEAD "$trunk_sha" 2>/dev/null; then
  report "diverged.$state" "REFUSED $ROOT has commits that are not on origin/$TRUNK ($where): not moved"; exit 2
fi
if ! err="$(git -C "$ROOT" merge -q --ff-only "$trunk_sha" 2>&1)"; then
  report "ff.$state" "FAIL git merge --ff-only refused in $ROOT ($where): $(one_line "$err")"; exit 1
fi
rm -f "$MARKS"/seen.* 2>/dev/null
say "DO $ROOT fast-forwarded ${head_sha:0:9} -> ${trunk_sha:0:9} ($behind commit(s))"
exit 0
