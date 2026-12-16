#!/bin/bash
#------------------------------------------------------------------------------
# @description The Auth Replicator's resume step (SPL-8156, spec 058 "Auth
# @description Replicator"; owner HUM-10 t1 45c362c9 msgs ca68fe31 and
# @description 3daa84d5: after a renewal the running claude agents "restart
# @description ... with their own old state so that they can continue"). Shell
# @description only, no model decides or restarts. Which seats:
# @description   AUTH_REPLICA_CHANGED=1 (the replicator installed a login whose
# @description   bytes differ from the one before): every running claude agent
# @description   of the identity map on this box;
# @description   else: only the seats stuck on the login or the usage-limit
# @description   screen, by do_spl_agent_login_check's two signals (the pane
# @description   footer AND the transcript's last answer an API error), so an
# @description   unchanged login with healthy seats restarts nothing.
# @description Each one, one at a time: left alone while it cools down (this
# @description check or login-check restored it, or its claude started, under
# @description cnf env.box.login_check.cooldown_min ago); not stopped when the
# @description restore cannot bring it back (session, worktree, adapter,
# @description transcript); a stuck seat that recovered before the stop is
# @description left alone; else its pane and ITS OWN claude pid are stopped and
# @description do_spl_agent_identity_restore resumes ITS OWN session (--resume
# @description <sid>, its worktree, its tmux window, the launcher's flags, as
# @description the agent user). It holds login-check's tick lock (one per box):
# @description held = nothing done, exit 0, so two ticks never restart at once.
# @description Last line: "auth-replica-resume@<tag>: changed=.. seats=..
# @description stuck=.. stopped=.. restored=.. failed=..". Dry run unless DRY_RUN=0.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param AUTH_REPLICA_CHANGED (optional) - 1: the login's bytes changed, every running claude seat is restarted; default 0, the stuck ones only
# @param LOGIN_STOP_WAIT (optional) - s a stopped claude gets before KILL, default 15
# @param LOGIN_STATE_DIR (optional) - login-check's state dir (its lock and cool-down marks), default <SPL_VAR_APP_DIR>/agent-login-check
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ./run -a do_spl_auth_replica_resume
# @example AUTH_REPLICA_CHANGED=1 DRY_RUN=0 ./run -a do_spl_auth_replica_resume
#------------------------------------------------------------------------------
do_spl_auth_replica_resume() {
  local dry="${DRY_RUN:-1}" changed="${AUTH_REPLICA_CHANGED:-0}" wait="${LOGIN_STOP_WAIT:-15}" seats stuck todo
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  [[ "$changed" == 0 || "$changed" == 1 ]] || { do_log "FATAL AUTH_REPLICA_CHANGED must be 0 or 1, got: '$changed'"; return 1; }
  [[ "$wait" =~ ^[0-9]+$ ]] || { do_log "FATAL LOGIN_STOP_WAIT must be seconds"; return 1; }
  declare -F _lc_scan >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-agent-login-check.func.sh"
  declare -F do_spl_agent_identity_restore >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-agent-identity-restore.func.sh"
  _lc_deps
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  # shellcheck source=../features/spawn-agents/lib/agent-identity.inc.sh
  source "$PROJ_PATH/src/bash/features/spawn-agents/lib/agent-identity.inc.sh" || return 1
  if [[ "${SPOOL_TEST:-}" == 1 ]]; then spool_test_guard || return 96; fi
  LC_STATE="$(_lc_state_dir)" || return 1
  mkdir -p "$LC_STATE" 2>/dev/null || { do_log "FATAL cannot create $LC_STATE"; return 1; }
  exec 8>>"$LC_STATE/tick.lock" || return 1
  flock -n 8 || { echo "auth-replica-resume: another tick holds $LC_STATE/tick.lock - skipped, nothing restarted"; return 0; }
  LC_TAG="$(ai_tag)"; LC_DRY="$dry"
  LC_COOL="$(_lc_cooldown_min)" || return 1; LC_COOL=$((LC_COOL * 60))
  [[ -n "${SPOOL_AGENT_USER:-}" ]] || SPOOL_AGENT_USER="$(SPOOL_AGENT_USER=''; _spool_box_env_load; printf '%s' "${SPOOL_AGENT_USER:-}")"
  LC_NOTE=(); LC_WARN=(); LC_STOPPED=0; LC_RESTORED=0; LC_FAILED=0
  seats="$(_lc_agents)"; stuck="$(_lc_scan)"
  if [[ "$changed" == 1 ]]; then todo="$(awk 'NF >= 3 { print $1, $2, $3, "changed" }' <<<"$seats")"; else todo="$stuck"; fi
  [[ -n "$todo" ]] && _arr_each "$todo" "$wait"
  local n; for n in "${LC_NOTE[@]}" "${LC_WARN[@]}"; do echo "  $n"; done
  echo "auth-replica-resume@${LC_TAG:-box}: changed=$changed seats=$(grep -c . <<<"$seats") stuck=$(grep -c . <<<"$stuck") stopped=$LC_STOPPED restored=$LC_RESTORED failed=$LC_FAILED$([[ "$dry" == 1 ]] && echo ' (DRY_RUN)')"
  exec 8>&-
  ((LC_FAILED == 0))
}

# _arr_each <"id pid pane why" lines> <wait>: login-check's stop and restore,
# seat by seat. A stuck seat (why login|limit) is re-read right before its
# stop; a seat of a changed login is restarted whatever its pane shows.
_arr_each() {
  local id pid pane why w
  while read -r id pid pane why; do
    [[ -n "$pane" ]] || continue
    if w="$(_lc_cooling "$id" "$pid")"; then LC_NOTE+=("$id left alone: $w"); continue; fi
    if ! w="$(_lc_restorable "$id")"; then LC_WARN+=("$id ($why) cannot be restored: $w; not stopped"); continue; fi
    if [[ "$LC_DRY" == 1 ]]; then LC_NOTE+=("PLAN stop $id (pane $pane, pid $pid, $why) and resume its own session"); continue; fi
    if [[ "$why" != changed ]] && ! _lc_stuck_now "$pid" "$pane" >/dev/null; then
      if _lc_bare "$pid" "$pane"; then LC_NOTE+=("$id: its claude exited, pane $pane is a bare shell; resumed without a stop")
      else LC_NOTE+=("$id recovered before the stop; left alone"); continue; fi
    elif _lc_stop "$id" "$pid" "$pane" "$wait"; then LC_STOPPED=$((LC_STOPPED + 1))
    else LC_FAILED=$((LC_FAILED + 1)); LC_NOTE+=("FAILED to stop $id (pid $pid)"); continue; fi
    _lc_restore "$id"
    date +%s >"$LC_STATE/restored.$id" 2>/dev/null || true
  done <<<"$1"
}
