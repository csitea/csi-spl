#!/bin/bash
#------------------------------------------------------------------------------
# @description Take ONE workspace off THIS box for good (spec 203 2.8, row B6),
# @description the reverse of do_spl_box_workspace_setup and
# @description do_spl_fleet_ws_host. What it removes, each only when present:
# @description   1. a dedicated enrolment (spec 108): the box whose claim
# @description      <workspace_base>/claim names the workspace. Its OS user's
# @description      processes are ended (the sidecars and agents), then
# @description      <workspace_base>/<tenant> (spool/, state/), the OS user and
# @description      group, and the claim last, so a run that died half way is
# @description      recognised and finished by the next one
# @description   2. a hosted workspace (spec 159): the same under
# @description      <fleet_workspace_base>/<tenant>, with its marker
# @description   3. the shared desks: its sidecars stopped
# @description      (do_spl_desk_down DESK_ALL=1), then <state root>/desk/<tenant>
# @description      in every root of spl_desk_roots for ENV
# @description   4. with REPO_SLUG, the clones and worktrees of the workspace's
# @description      own repository, uncommitted work included
# @description Everything is checked before anything is removed. Refused, exit
# @description 3: a box claimed by another workspace, a home with no matching
# @description claim, an OS user whose home is not that dir, a home that also
# @description holds the workspace's state of another ENV (deleting dev must not
# @description erase prd). A protected workspace (t1, csitea, system, the apex)
# @description is always refused. Hub rows, pins and files are other rows of the
# @description spec. Ends with a check that nothing is left. Idempotent. Dry run
# @description unless DRY_RUN=0.
# @param ENV (required) - dev or prd: whose workspace it is
# @param TENANT_ID (required) - the workspace slug
# @param CONFIRM_TENANT_ID (optional) - the slug again; needed with DRY_RUN=0
# @param REPO_SLUG (optional) - <owner>/<repo> whose clones go too (never a protected one)
# @param SPL_WS_BASE (optional) - override cnf env.box.workspace_base
# @param SPL_FLEET_WS_BASE (optional) - override cnf env.box.fleet_workspace_base
# @param SPL_WS_USER (optional) - override the derived workspace OS user
# @param SPL_WS_USER_PREFIX (optional) - override cnf env.box.workspace_user_prefix
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev TENANT_ID=acme ./run -a do_spl_box_workspace_teardown
# @example ENV=dev TENANT_ID=acme CONFIRM_TENANT_ID=acme DRY_RUN=0 ./run -a do_spl_box_workspace_teardown
#------------------------------------------------------------------------------
do_spl_box_workspace_teardown() {
  local tenant="${TENANT_ID:-}" dry=1 homes b u kind rc
  local -a cmds=()
  spl_wdel_refuse_protected "$tenant" || return 1
  [[ "${ENV:-}" == dev || "${ENV:-}" == prd ]] || { do_log "FATAL ENV must be dev or prd, got: '${ENV:-}'"; return 1; }
  if spl_dry_run; then :; else rc=$?; [[ $rc -eq 1 ]] || return 1; dry=0; fi
  (( dry )) || [[ "${CONFIRM_TENANT_ID:-}" == "$tenant" ]] ||
    { do_log "FATAL DRY_RUN=0 needs CONFIRM_TENANT_ID, the same slug as TENANT_ID; nothing was touched"; return 1; }
  [[ -z "${REPO_SLUG:-}" ]] || spl_wdel_repo_protected "$REPO_SLUG" || return 1
  homes="$(spl_bwt_homes "$tenant")"; rc=$?
  (( rc == 0 )) || { printf '%s\n' "$homes"; return "$rc"; }
  while IFS=$'\t' read -r kind b u; do
    [[ -n "$kind" ]] || continue
    spl_bwt_home_ok "$b" "$tenant" "$u" || return 3
    mapfile -t -O "${#cmds[@]}" cmds < <(spl_bwt_cmds "$kind" "$b" "$tenant" "$u")
  done <<<"$homes"
  if (( dry )); then
    (( ${#cmds[@]} == 0 )) || { do_log "INFO DRY_RUN would run as root:"; printf '    %s\n' "${cmds[@]}"; }
    spl_wdel_desk_down "$tenant" || return 1
    [[ -z "${REPO_SLUG:-}" ]] || spl_wdel_clones_down "$REPO_SLUG" || return 1
    do_log "OK DRY_RUN nothing was touched. Re-run with CONFIRM_TENANT_ID=$tenant DRY_RUN=0 to take '$tenant' off this box."
    return 0
  fi
  (( ${#cmds[@]} == 0 )) || _spool_root_run_as_root "${cmds[@]}" || return 1
  spl_wdel_desk_down "$tenant" || return $?
  [[ -z "${REPO_SLUG:-}" ]] || spl_wdel_clones_down "$REPO_SLUG" || return $?
  while IFS=$'\t' read -r kind b u; do
    [[ -z "$kind" ]] || spl_bwt_gone "$kind" "$b" "$tenant" "$u" || return 3
  done <<<"$homes"
  do_log "OK workspace '$tenant' ($ENV) is off this box: no enrolment, no OS user, no desk dir"
}

# spl_bwt_root <cmd...>: as root, directly when we are.
spl_bwt_root() {
  if (( EUID == 0 )); then "$@"; else sudo -n "$@"; fi
}

# spl_bwt_homes <tenant> -> "<dedicated|hosted>\t<base>\t<user>" per home of
# the workspace on this box; or the refusal, rc 3 (1: a bad user name).
spl_bwt_homes() {
  local t="$1" b fb claim u
  u="$(spl_box_ws_user "$t")" || { printf '%s\n' "$u"; return 1; }
  b="$(spl_box_ws_base)"; claim="$(spl_box_ws_claim)"
  if [[ -n "$claim" && "$claim" != "$t" ]]; then
    do_log "FATAL this box belongs to workspace '$claim' ($b/claim), refusing '$t'"; return 3
  fi
  if [[ -n "$claim" ]]; then
    [[ "$b" == /* && "$b" != / ]] || { do_log "FATAL the workspace base must be an absolute path, got: '$b'"; return 1; }
    printf 'dedicated\t%s\t%s\n' "$b" "$u"
  elif [[ -n "$b" && ( -e "$b/$t" || -L "$b/$t" ) ]]; then
    do_log "FATAL $b/$t exists but $b/claim does not name '$t': not a finished enrolment, look at it by hand"; return 3
  fi
  fb="$(spl_fws_base 2>/dev/null)" || return 0
  [[ -e "$fb/$t" || -L "$fb/$t" ]] || return 0
  [[ ! -L "$fb/$t" && -e "$fb/$t/fleet-hosted" && "$(head -n 1 "$fb/$t/claim" 2>/dev/null)" == "$t" ]] ||
    { do_log "FATAL $fb/$t is no hosted workspace '$t' (claim or fleet-hosted marker missing)"; return 3; }
  printf 'hosted\t%s\t%s\n' "$fb/$t" "$u"
}

# spl_bwt_home_ok <base> <tenant> <user>: the home and the user are that
# workspace's and nobody else's; an absent one passes (a second run).
spl_bwt_home_ok() {
  local w="$1/$2" u="$3" pw envs e
  spl_fws_user_ok "$u" || return 1
  spl_bwt_root true 2>/dev/null || { do_log "FATAL taking '$2' off this box needs passwordless sudo"; return 1; }
  [[ ! -L "$w" ]] || { do_log "FATAL $w is a symlink: refusing to follow it"; return 1; }
  if pw="$(getent passwd "$u")"; then
    [[ "$(cut -d: -f6 <<<"$pw")" == "$w" && "$(cut -d: -f3 <<<"$pw")" != 0 ]] ||
      { do_log "FATAL the OS user '$u' has the home '$(cut -d: -f6 <<<"$pw")', not $w: it is not this workspace's user"; return 1; }
  fi
  [[ -e "$w" ]] || return 0
  envs="$(spl_bwt_root find "$w" -mindepth 2 -maxdepth 2 -path "$w/state/*" -printf '%f\n')" ||
    { do_log "FATAL cannot read $w/state: whose data it holds is unknown"; return 1; }
  while read -r e; do
    [[ -z "$e" || "$e" == "$ENV" ]] && continue
    do_log "FATAL $w/state also holds '$e', not only $ENV: removing it would erase '$2' of another environment"; return 1
  done <<<"$envs"
}

# spl_bwt_cmds <kind> <base> <tenant> <user>: the root commands, one a line.
# No new process of the user can start (crontab out, account expired) before
# the running ones are ended; the claim goes last.
spl_bwt_cmds() {
  local kind="$1" b="$2" w="$2/$3" u="$4"
  echo "id -u '$u' >/dev/null 2>&1 || exit 0; crontab -r -u '$u' 2>/dev/null; loginctl disable-linger '$u' 2>/dev/null; usermod --expiredate 1 '$u'"
  echo "id -u '$u' >/dev/null 2>&1 || exit 0; pkill -TERM -u '$u'; for i in 1 2 3 4 5 6 7 8 9 10; do pgrep -u '$u' >/dev/null || exit 0; sleep 0.5; done; pkill -KILL -u '$u'; true"
  echo "rm -rf --one-file-system -- '$w'"
  echo "for i in 1 2 3; do id -u '$u' >/dev/null 2>&1 || exit 0; pkill -KILL -u '$u'; userdel '$u' && exit 0; sleep 1; done; exit 1"
  echo "getent group '$u' >/dev/null || exit 0; groupdel '$u'"
  if [[ "$kind" == hosted ]]; then echo "rm -rf --one-file-system -- '$b'"; else echo "rm -f -- '$b/claim'"; fi
}

# spl_bwt_gone <kind> <base> <tenant> <user>: nothing of the home is left.
spl_bwt_gone() {
  local left=""
  spl_bwt_root test ! -e "$2/$3" || left+=" $2/$3"
  ! getent passwd "$4" >/dev/null || left+=" user:$4"
  ! getent group "$4" >/dev/null || left+=" group:$4"
  [[ ! -e "$2/claim" ]] || left+=" $2/claim"
  [[ -z "$left" ]] || { do_log "FATAL left on this box after the teardown of '$3':$left"; return 3; }
}
