#!/bin/bash
# spl-auth-replica-standin.func.sh - a stand-in renews the Claude login while
# the renewing box is away (SPL-9719; the rules, the window and every end of a
# renewal: spec 058 auth-replicator.md 2.9). It takes the lease of the hub's
# copy (spl-auth-replica-lease.func.sh), renews that copy in the one folder
# <agent home>/.cred-standin (agent-login-cred.sh standin-*), and the renewed
# login STAYS there, with its token, until the hub was read back and holds it
# and this box has it too, without the token. So a failed publish, a killed
# tick or a reboot loses nothing: the next tick of either cron goes on from it.
# Off while cnf standin.order is empty.

_ars_say() { echo "auth-replica-standin: $*"; }

# _ars_rank <skip>: this box's place in the cnf order (0 = first), box <skip>
# left out (it published the hub's copy and cannot open it); rc 1 = not in it.
_ars_rank() {
  local list me i=0 b
  me="$(spl_desk_box_default)"; list="$(spl_arl_order)"
  if [[ "$list" =~ (^|,)box-hidden- ]]; then
    declare -F _spl_auth_replica_unhide >/dev/null || source "$PROJ_PATH/src/bash/run/spl-auth-replica-trust.func.sh"
    # shellcheck source=/dev/null
    declare -F spl_private_cnf_path >/dev/null || source "$PROJ_PATH/../$(basename "$PROJ_PATH" -orc)-iac/lib/bash/funcs/spl-private-cnf.func.sh" 2>/dev/null
    list="$(_spl_auth_replica_unhide "$list" 2>/dev/null)" || return 1
  fi
  for b in ${list//,/ }; do
    [[ "$b" == "$1" ]] && continue
    [[ "$b" == "$me" ]] && { echo "$i"; return 0; }
    i=$((i + 1))
  done
  return 1
}

# _ars_tmp_parent: where spl_auth_replica_tmpdir makes its folders too.
_ars_tmp_parent() {
  if [[ -n "${AUTH_REPLICA_TMP:-}" ]]; then echo "$AUTH_REPLICA_TMP"
  elif [[ -d /dev/shm && -w /dev/shm ]]; then echo /dev/shm; else echo "${TMPDIR:-/tmp}"; fi
}

# _ars_tmpdir: ARS_TMP = a fresh 0700 folder for a copy WITH its token, under a
# name only this step uses. An EXIT trap, before any trap already set, removes
# it when the cron's time limit (TERM) ends the tick; after a KILL _ars_sweep.
_ars_tmpdir() {
  local cur; local -a old=()
  ARS_TMP="$(umask 077; mktemp -d "$(_ars_tmp_parent)/spl-auth-standin.XXXXXXXX")" || return 1
  cur="$(trap -p EXIT)"; [[ "$cur" != *ARS_TMP* ]] || return 0
  eval "old=($cur)" # trap -- <the body already set> EXIT
  # shellcheck disable=SC2064  # the old body is expanded now
  trap "rm -rf -- \"\$ARS_TMP\"${old[2]:+; ${old[2]}}" EXIT
}

# _ars_sweep: the folders of that name a killed tick left. Under the tick lock
# only: there every one of them is a leftover.
_ars_sweep() {
  local d
  for d in "$(_ars_tmp_parent)"/spl-auth-standin.????????; do
    if [[ -d "$d" && ! -L "$d" && -O "$d" ]]; then rm -rf -- "$d" && _ars_say "WARN removed the folder of a tick that was cut off"; fi
  done
  return 0
}

# spl_ars_tick: the stand-in step of a replicator tick. A box that renews
# itself (box.env login_renew key not 0) is never a stand-in.
spl_ars_tick() {
  local user x by label rank win left d f in why rc
  [[ -n "$(spl_arl_order)" && "$(spl_box_key "$(spl_auth_replica_cnf login_renew.box_env_key SPOOL_LOGIN_RENEW)")" == 0 ]] || return 0
  spl_ars_finish && return 0
  user="$(spl_auth_replica_agent_user 2>/dev/null)" || return 0
  read -r x by label < <(spl_arl_hub) || { _ars_say "WARN the hub does not answer: nothing renewed"; return 0; }
  rank="$(_ars_rank "$by")" || return 0
  win=$(($(spl_auth_replica_cnf standin.lead_min 12) - rank * $(spl_auth_replica_cnf standin.step_min 4))) left=$((x - $(date +%s)))
  ((x > 0 && left < win * 60)) || return 0
  _ars_say "the hub's login $label ends in $((left / 60)) min and nobody renewed it: this box is stand-in $((rank + 1))"
  [[ "${DRY_RUN:-1}" == 0 ]] || { _ars_say "PLAN take the lease, renew the hub's copy, publish it (DRY_RUN)"; return 0; }
  _ars_tmpdir || return 1
  d="$ARS_TMP"; f="$d/$(spl_auth_replica_files files | sed -n 1p)"
  why="$(_ar_fetch "$d")" && in="$(jq -cs '{cred: .[0], acct: .[1]}' "$f" "$d/$(spl_auth_replica_files account)" 2>/dev/null)"; rc=$?
  rm -rf -- "$d"
  ((rc == 0)) || { _ars_say "not renewed: the hub's copy cannot be opened (${why:0:120})"; return 0; }
  [[ "$(printf '%s' "$in" | jq -r '.cred.claudeAiOauth.expiresAt / 1000 | floor' 2>/dev/null)" == "$x" ]] || { _ars_say "not renewed: the hub has another copy by now"; return 0; }
  why="$(spl_arl_take "$x")" || { _ars_say "not renewed: $why"; spl_arl_tell "$x"; return 0; }
  why="$(printf '%s' "$in" | spl_auth_replica_cred "$user" standin-renew 2>&1)"; rc=$?; in=""
  case "$rc" in
    0) spl_ars_finish ;;
    3) spl_arl_back "$x" || _ars_say "WARN the lease is not given back"; _ars_say "not started ($why): the token was not used, tried again at the next tick" ;;
    *) _ars_say "FAILED the renewal ($why): its token may be used, no box tries it again"; spl_arl_tell "$x" now ;;
  esac
  return 0
}

# spl_ars_finish: a renewed login this box keeps goes to the hub, then onto
# this box, then its folder and the lease go. rc 1 = none kept, none running.
# First, also with no order: the sweep of what a killed tick left.
spl_ars_finish() {
  local st user s new x exp by hl label d n me why
  st="$(spl_auth_replica_state_dir 2>/dev/null)" && [[ "${DRY_RUN:-1}" == 0 ]] || return 1
  [[ ! -d "$st" ]] || _ars_sweep # no state directory = no tick lock
  [[ -n "$(spl_arl_order)" || -s "$st/lease.copy" ]] || return 1
  user="$(spl_auth_replica_agent_user 2>/dev/null)" || return 1
  s="$(spl_auth_replica_cred "$user" standin-state 2>&1)"
  case "$s" in none) return 1 ;; swept) _ars_say "WARN removed the folder of a renewal that was cut off"; return 1 ;; renewed\ *) read -r _ new x <<<"$s"; x=$((x / 1000)) ;; *) _ars_say "$s"; return 0 ;; esac
  me="$(spl_desk_box_default)"
  _ars_tmpdir || return 0
  d="$ARS_TMP"
  mkdir -p "$d/.claude" && (umask 077; spl_auth_replica_cred "$user" fget .cred-standin/.credentials.json >"$d/$(spl_auth_replica_files files | sed -n 1p)" &&
    spl_auth_replica_cred "$user" facctget .cred-standin/.claude.json >"$d/$(spl_auth_replica_files account)") || { rm -rf -- "$d"; _ars_say "WARN the kept login cannot be read"; return 0; }
  label="$(spl_auth_replica_cred "$user" facct .cred-standin/.claude.json)"
  for n in 1 2 3 4; do
    read -r exp by hl < <(spl_arl_hub) || exp=""
    [[ "$exp $by $hl" == "$((new / 1000)) $me $label" ]] && break
    if [[ -n "$exp" ]] && ((exp >= new / 1000 || (exp > 0 && exp != x))); then
      rm -rf -- "$d"; spl_auth_replica_cred "$user" standin-drop; _ars_say "the hub holds a later login of $by: the one kept here is dropped"; spl_arl_settle; return 0
    fi
    ((n < 4)) || { rm -rf -- "$d"; _ars_say "WARN the renewed login is not on the hub: kept here with its token, BOX-2 stays, the next tick tries again"; spl_arl_tell "$x" now; return 0; }
    why="$(spl_auth_replica_spool publish --kind claude --dir "$d" --account "$label" --expires-at "$new" 2>&1)" || { _ars_say "WARN the publish failed (try $n): $(tail -n 1 <<<"$why")"; sleep "${AUTH_REPLICA_RETRY_S:-5}"; }
  done
  _ars_say "the hub holds the renewed login $label, ends $(date -u -d "@$exp" +%FT%TZ)"
  spl_arl_settle
  declare -F _ar_install >/dev/null || source "$PROJ_PATH/src/bash/run/spl-auth-replicator.func.sh"
  _ars_here "$user" "$new" || _ar_install "$st" "$d" "$user" "$(spl_box_key SPOOL_BOX_TAG)" 0 "$(spl_auth_replica_spool recipients --kind claude 2>/dev/null | grep '^{' | sed -n 1p)"
  rm -rf -- "$d"
  if _ars_here "$user" "$new"; then spl_auth_replica_cred "$user" standin-drop
  else _ars_say "WARN the renewed login is on the hub, not installed here: tried again at the next tick"; fi
  return 0
}

# _ars_here <user> <expiresAt ms>: 0 = the live login here ends no earlier.
_ars_here() {
  local e; read -r _ e _ < <(spl_auth_replica_cred "$1" stat 2>/dev/null)
  [[ "$e" =~ ^[0-9]+$ ]] && ((e >= $2))
}
