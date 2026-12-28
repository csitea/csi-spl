#!/usr/bin/env bash
#------------------------------------------------------------------------------
# auth-replica-member.sh - the fleet's Claude login on a MEMBER's computer that
# the owner trusts (SPL-9889, spec 058 auth-replicator.md section 3.1). Pasted
# by the computer's user in a plain terminal: no root, no agent, no Claude login
# needed. It is the Auth Replicator as it is (auth-replicator-cron.sh ->
# do_spl_auth_replicator -> do_spl_agent_cred_sync, all their guards) for a box
# joined with agent-install.sh: settings in ~/.spool/auth-replica/box.env, the
# hub reached with ~/.spool/env and the built spool.
#   (none) | setup  ask, check the trust, set a DEAD or missing login aside
#                   (*.own-<UTC>, never a live one), fetch, start the 5 min
#                   timer. Twice = the same.
#   tick            one fetch (the timer's)
#   off             stop the timer, remove the fetched login and its copies, put
#                   the login that was set aside back
#   auth-replica .. the hub command of the replicator (AUTH_REPLICA_HUB_CMD):
#                   enroll, recipients and fetch only. FETCH ONLY: publish is
#                   refused here, and no publish timer is made.
#   sync            the sync command of the replicator (AUTH_REPLICA_SYNC_CMD)
# SPOOL_LOGIN_RENEW=0: the INSTALLED login has no renewal token. The hub's copy
# does: this computer opens it with its own key, for a moment, on tmpfs, before
# the token is removed. Its administrator can keep it (3.1, "Revoke").
# Exit: 0 done or nothing to do, 1 failed, 2 refused, 3 a tool is missing.
#------------------------------------------------------------------------------
set -uo pipefail
SELF="$(readlink -f "${BASH_SOURCE[0]}")"; HERE="$(dirname "$SELF")"
SP="$HOME/.spool"; AR="$SP/auth-replica"; BIN="$HOME/.local/bin"
CRED="$HOME/.claude/.credentials.json"; CJ="$HOME/.claude.json"
export PATH="$BIN:$PATH"
# the login helper and the sync work in this HOME, as every path here does
export LOGIN_AGENT_HOME="$HOME" CRED_AGENT_HOME="$HOME"
say() { printf '%s\n' "$*"; }
die() { local rc="$1"; shift; printf 'STOP %s\n' "$*" >&2; exit "$rc"; }
# shellcheck source=auth-replica-member.inc.sh
. "$HERE/auth-replica-member.inc.sh" || die 1 "no auth-replica-member.inc.sh beside $SELF"

hub() {
  case "${2:-}" in enroll | recipients | fetch) ;; *) die 2 "refused: this computer only fetches the login, it never sends one (${2:-no op})" ;; esac
  [[ "$2" == enroll ]] || restate
  unset SPOOL_KEYS_DIR
  # shellcheck source=/dev/null
  . "$SP/env" || die 1 "no $SP/env"
  exec timeout -k 1 60 "$BIN/spool" "$@" </dev/null
}

cred() { env LOGIN_KIND=claude LOGIN_AGENT_USER="$(id -un)" SPOOL_ROOT="$AR" bash "$HERE/agent-login-cred.sh" "$@"; }

tick() {
  find "$HOME/var/log/csi-spl-orc" -name 'run.sh.*.log' -mmin +1440 -delete 2>/dev/null
  # the tools setup checked: its PATH, and its yq before any other (the cron
  # script puts /usr/bin first, where a distribution's yq may be another program)
  [[ ! -s "$AR/path" ]] || PATH="$(cat "$AR/path")"
  MEMBER_YQ="$(type -P yq)"; export MEMBER_YQ
  yq() { "$MEMBER_YQ" "$@"; }; export -f yq
  # no seat to resume on a member's computer: a claude started next reads the file
  env -u SPOOL_LOGIN_RENEW -u SPOOL_AGENT_USER SPOOL_ROOT="$AR" SPOOL_BOX_ENV="$AR/box.env" VAR_DIR="$AR/var" \
    AUTH_REPLICA_STATE_DIR="$AR" AUTH_REPLICA_HUB_CMD="$SELF" AUTH_REPLICA_SYNC_CMD="$SELF sync" AUTH_REPLICA_RESUME_CMD=true AUTH_REPLICA_CHECKER_CMD='echo RESUME-DONE 0 #' \
    bash "$HERE/auth-replicator-cron.sh" 2>&1 | grep --line-buffered -v 'checker:' | tee -a "$AR/replicator.log"
  local rc="${PIPESTATUS[0]}"
  tail -n 2000 "$AR/replicator.log" >"$AR/log.tmp" && mv -f "$AR/log.tmp" "$AR/replicator.log"
  return "$rc"
}

setup() {
  local box out rc yes=""
  [[ "$(uname -s)" == Linux ]] || die 3 "this works on Linux only"
  [[ -r "$SP/env" && -x "$BIN/spool" ]] || die 3 "this computer is not connected to a workspace yet: run the line of Settings -> Keys -> Connect my computer first"
  if [[ ! -e "$AR/box.env" ]]; then
    say "This signs Claude on this computer in with the Claude account of the team that runs your workspace. It is not your own account." \
      "- The team's agents on this computer work with it, and so does every claude you start here." \
      "- Everyone who can use your account on this computer, and its administrator, can read and use this sign-in." \
      "- The account's weekly limit is shared: what is used here is gone for the team too, and the other way round." \
      "- This computer looks for a newer sign-in every 5 minutes, by itself." \
      "- To undo it, at any time: bash $SELF off"
    printf 'Do you agree? Type yes: '; read -r yes
    [[ "$yes" == yes ]] || die 2 "nothing was changed"
  fi
  tools
  box="$(sed -n "s/^export SPOOL_BOX_ID='\(.*\)'\$/\1/p" "$SP/env")"
  { mkdir -p "$AR" && chmod 700 "$AR"; } || die 1 "cannot make $AR"
  out="$("$SELF" auth-replica enroll --kind claude 2>&1)"; rc=$?
  if [[ "$out" =~ refused:\ (untrusted|revoked) ]]; then
    say "This computer ($box) is not trusted with the login (${BASH_REMATCH[1]}): your sign-in was not changed. Ask the workspace owner, then paste the line again."; return 0
  fi
  ((rc == 0)) || die 1 "the hub did not answer: $(tail -n 1 <<<"$out")"
  printf 'SPOOL_BOX_TAG=%s\nSPOOL_AGENT_USER=%s\nSPOOL_LOGIN_RENEW=0\n' "$box" "$(id -un)" >"$AR/box.env"
  printf '%s\n' "$PATH" >"$AR/path"
  TS="$(date -u +%Y%m%dT%H%M%SZ)"
  aside || { back "$TS"; die 1 "the old login could not be set aside: nothing was changed"; }
  AUTH_REPLICA_FORCE=1 tick; rc=$?
  if ((rc != 0)); then
    back "$TS"
    die "$rc" "the login was not installed; the one before is in place. If you use your own Claude account here, sign out first (claude auth logout), then paste the line again."
  fi
  timer_on || die 1 "no systemd user session and no crontab: the login will not be renewed here"
  if [[ -s "$CRED" ]]; then say "DONE: the login is in place and is checked every 5 minutes. Try it: claude -p 'say ok'"
  else say "DONE: this computer is registered; the login arrives by itself within about 20 minutes."; fi
}

off() {
  local last own
  timer_off
  last="$(cut -d' ' -f2 "$AR/login.state" 2>/dev/null)"
  if [[ "$last" == acct-* ]]; then
    if [[ "$(cred acct)" == "$last" ]]; then rm -f "$CRED"; acct_set null; fi
    rm -f "$CRED".bak-cred-* "$CJ".bak-cred-*
  fi
  own="$(printf '%s\n' "$CRED".own-* "$CJ".own-* | grep -v '\*$' | sed 's/.*\.own-//' | sort | tail -n 1)"
  [[ -z "$own" || -s "$CRED" ]] || back "$own"
  rm -f "$AR"/{box.env,path,login.state,hub.gen,fetched.sha,replicator.last,resume.pending}
  say "DONE: the timer and the fleet's login are gone from this computer. The program and its log stay in $AR; no sign-in is in them. To use your own account: claude auth login"
}

case "${1:-setup}" in
  setup) setup ;;
  tick) tick ;;
  off) off ;;
  auth-replica) hub "$@" ;;
  sync) sync_login ;;
  *) die 2 "usage: auth-replica-member.sh [setup|tick|off]" ;;
esac
