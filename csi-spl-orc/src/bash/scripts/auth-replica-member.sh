#!/usr/bin/env bash
#------------------------------------------------------------------------------
# auth-replica-member.sh - the fleet's Claude login on a MEMBER's computer that
# the owner trusts (SPL-9889, spec 058 auth-replicator.md). Its user pastes one
# line: no root, no agent, no Claude login needed. It runs the Auth Replicator and
# the login sync as they are, with all their guards:
#   setup (default)  ask, check the trust, set a dead or missing login aside
#                    (*.own-<UTC>), fetch, start the 5 min timer; twice = the same
#   tick             one fetch (the timer's)
#   auth-replica ..  the replicator's hub command: enroll, recipients and fetch;
#                    publish is refused here, before the spool program runs
#   sync             the replicator's sync command
# `off`, which the question names, is part 3: no box is trusted before it lands.
# SPOOL_LOGIN_RENEW=0: the installed login has no renewal token.
# Exit: 0 done or nothing to do, 1 failed, 2 refused, 3 a tool is missing.
#------------------------------------------------------------------------------
set -uo pipefail
SELF="$(readlink -f "${BASH_SOURCE[0]}")"; HERE="$(dirname "$SELF")"
SP="$HOME/.spool"; AR="$SP/auth-replica"; BIN="$HOME/.local/bin"
CRED="$HOME/.claude/.credentials.json"
export PATH="$BIN:$PATH" LOGIN_AGENT_HOME="$HOME" CRED_AGENT_HOME="$HOME"
say() { printf '%s\n' "$*"; }
# shellcheck source=auth-replica-member.inc.sh
. "$HERE/auth-replica-member.inc.sh" || exit 1
die() { local rc="$1"; shift; printf 'STOP %s\n' "$*" >&2; exit "$rc"; }
login_op() { env LOGIN_KIND=claude LOGIN_AGENT_USER="$(id -un)" SPOOL_ROOT="$AR" bash "$HERE/agent-login-cred.sh" "$@"; }
# installed_label: the account label of the login this script put here, or nothing
installed_label() { sed -nE '1s/^([0-9a-f]{12}|none) (acct-[0-9a-f]{8}) [0-9]+ [0-9]+ [a-z]+$/\2/p' "$AR/login.state" 2>/dev/null; }

# claude may rewrite the file of the login installed here (a refresh that failed):
# still the fleet's, its sha is recorded anew. Not within a minute: a sign-in
# writes its token first and its account after, and must not be taken for ours.
login_restate() {
  local sha was lab rest; read -r was lab rest 2>/dev/null <"$AR/login.state" || return 0
  read -r sha _ <<<"$(login_op stat)"
  [[ -n "$sha" && "$sha" != "$was" && "$(login_op acct)" == "$(installed_label)" && -z "$(find "$CRED" -mmin -1 2>/dev/null)" ]] || return 0
  printf '%s %s %s\n' "$sha" "$lab" "$rest" >"$AR/login.state.tmp" && mv -f "$AR/login.state.tmp" "$AR/login.state"
}
hub() {
  case "${2:-}" in enroll | recipients | fetch) ;; *) die 2 "refused: this computer only fetches the login, it never sends one (${2:-no op})" ;; esac
  [[ "$2" == enroll ]] || login_restate # under the tick lock only
  unset SPOOL_KEYS_DIR
  # shellcheck source=/dev/null
  . "$SP/env" || die 1 "no $SP/env"
  exec timeout -k 1 60 "$BIN/spool" "$@" </dev/null
}
# sync: do_spl_agent_cred_sync with CRED_REPLACE_ONLY, so a sign-in of the user in
# the middle of it is refused and stays. The label named is
#   the installed login's: also for a newer sign-in of the fleet with another
#     account. Only then is the list of trusted accounts ("none" here) left out;
#   the fetched one's, when no login is here: its account fields go in first.
# Any other login here: nothing is named, and the sync refuses it.
sync_login() {
  local d="${CRED_PEERS#*=}" src here last only="" seeded="" rc
  jq -e '.claudeAiOauth.expiresAt > now * 1000' "$d/.claude/.credentials.json" >/dev/null 2>&1 ||
    { say "auth-replicator: REFUSED the team's sign-in that the hub holds has expired: nothing changed"; return 2; }
  src="$(LOGIN_AGENT_HOME="$d" login_op acct)"; here="$(login_op acct)"; last="$(installed_label)"
  if [[ -n "$last" && "$here" == "$last" ]]; then
    [[ "$(login_op stat | cut -d' ' -f1)" == "$(cut -d' ' -f1 "$AR/login.state")" ]] ||
      { say "auth-replicator: REFUSED the login here changed less than a minute ago: the next tick looks again"; return 2; }
    [[ -z "${CRED_REPLACE_ACCOUNT:-}" && "$src" != "$last" ]] || { only="$last"; unset CRED_REPLACE_TRUSTED; }
  elif [[ ! -s "$CRED" && "$src" == acct-* && ( "$here" == none || "$here" == "$src" ) ]]; then
    only="$src" seeded=1; login_op acctput <"$d/.claude.json" >/dev/null || return 1
  fi
  # the go: the replicator's, else the owner's order for this script
  [[ -z "$only" ]] || export CRED_REPLACE_ONLY="$only" CRED_REPLACE_ACCOUNT="${CRED_REPLACE_ACCOUNT:-a2117861-3696-46ba-a1ee-de720da8e405}"
  (cd "$HERE/../../.." && LOGIN_CLAUDE_BIN="$AR/claude" ./run -a do_spl_agent_cred_sync); rc=$?
  [[ -z "$seeded" || $rc == 0 || -s "$CRED" || "$(login_op acct)" != "$src" ]] || acct_set '{}'
  return "$rc"
}

member_tick() {
  local t rc; : >"$AR/tick.out"
  mapfile -t t 2>/dev/null <"$AR/tools"; MEMBER_YQ="${t[1]:-}"
  [[ -x "$MEMBER_YQ" && -x "${t[2]:-}" ]] || die 3 "yq or claude is not where setup found it: paste the line again"
  # a function, for the cron script puts /usr/bin first in the PATH
  yq() { "$MEMBER_YQ" "$@"; }; export MEMBER_YQ; export -f yq
  find "$HOME/var/log/csi-spl-orc" -name 'run.sh.*.log' -mmin +1440 -delete 2>/dev/null
  # no seat to resume here: a claude that starts next reads the file
  env -u SPOOL_LOGIN_RENEW -u SPOOL_AGENT_USER PATH="${t[0]}" SPOOL_ROOT="$AR" SPOOL_BOX_ENV="$AR/box.env" VAR_DIR="$AR/var" \
    AUTH_REPLICA_STATE_DIR="$AR" AUTH_REPLICA_HUB_CMD="$SELF" AUTH_REPLICA_SYNC_CMD="$SELF sync" AUTH_REPLICA_RESUME_CMD=true AUTH_REPLICA_CHECKER_CMD='echo RESUME-DONE 0 #' \
    bash "$HERE/auth-replicator-cron.sh" 2>&1 | grep --line-buffered -v 'checker:' | tee -a "$AR/replicator.log" "$AR/tick.out"
  rc="${PIPESTATUS[0]}"
  tail -n 2000 "$AR/replicator.log" >"$AR/log.tmp" && mv -f "$AR/log.tmp" "$AR/replicator.log"
  return "$rc"
}

member_setup() {
  local box out rc ts why
  [[ "$(uname -s)" == Linux ]] || die 3 "this works on Linux only"
  [[ -r "$SP/env" && -x "$BIN/spool" ]] || die 3 "this computer is not connected to a workspace yet: run the line of Settings -> Keys -> Connect my computer first"
  [[ -e "$AR/box.env" ]] || ask || die 2 "nothing was changed"
  { mkdir -p "$AR" && chmod 700 "$AR" && exec 9>"$AR/setup.lock"; } || die 1 "cannot write to $AR"
  flock -n 9 || die 1 "the line runs in another window already: wait until it ends"
  pin_tools
  box="$(sed -n "s/^export SPOOL_BOX_ID='\(.*\)'\$/\1/p" "$SP/env")"
  out="$("$SELF" auth-replica enroll --kind claude 2>&1)"; rc=$?
  if [[ "$out" =~ refused:\ (untrusted|revoked) ]]; then
    say "This computer ($box) is not trusted with the login (${BASH_REMATCH[1]}): your sign-in was not changed. Ask the workspace owner, then paste the line again."; return 0
  fi
  ((rc == 0)) || die 1 "the hub did not answer: $(tail -n 1 <<<"$out")"
  printf 'SPOOL_BOX_TAG=%s\nSPOOL_AGENT_USER=%s\nSPOOL_LOGIN_RENEW=0\n' "$box" "$(id -un)" >"$AR/box.env"
  ts="$(date -u +%Y%m%dT%H%M%SZ)"
  own_aside "$ts" || { own_back "$ts"; die 1 "the old login could not be set aside: it is in place as before"; }
  AUTH_REPLICA_FORCE=1 member_tick; rc=$?
  if [[ -s "$CRED" && "$(login_op acct)" != "$(installed_label)" ]]; then
    die 2 "a Claude login of your own is in place, and it was not changed. To use the team's here, sign out first (claude auth logout), then paste the line again."
  fi
  if ((rc != 0)); then
    why="$(grep -m 1 -E 'REFUSED|FAILED|FATAL' "$AR/tick.out")"; own_back "$ts"
    die "$rc" "the team's login was not installed; what was here before is in place. The reason: ${why:-exit $rc, see $AR/replicator.log}"
  fi
  timer_on || die 1 "no systemd user session and no crontab: the login will not be renewed here"
  if [[ -s "$CRED" ]]; then say "DONE: the login is in place and is checked every 5 minutes. Try it: claude -p 'say ok'"
  else say "DONE: this computer is registered; the login arrives by itself, usually within half an hour."; fi
}

case "${1:-setup}" in
  setup) member_setup ;;
  tick) member_tick ;;
  auth-replica) hub "$@" ;;
  sync) sync_login ;;
  *) die 2 "usage: auth-replica-member.sh [setup|tick]" ;;
esac
