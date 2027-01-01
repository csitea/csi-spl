#!/bin/bash
#------------------------------------------------------------------------------
# @description After a sign-in or a sign-out of one agent kind for one
# @description workspace on THIS box (spec 192 row L5, section 6.2 items 3-5,
# @description owner Q-4 B): row L3's seam spl_wsr_after_switch runs it from
# @description do_spl_ws_signin_relay; an operator runs it by hand to re-set a
# @description sign-out's pause. It probes the kind's login of the workspace's
# @description OS user (the one the box binds, never one a frame names):
# @description   ok       lift this box's pause of (workspace, kind) on the hub,
# @description            then restart EVERY seat of that kind the workspace's
# @description            OS user runs on this box, stuck or working, the self-
# @description            heal's cool-down ignored: each is stopped (its pane,
# @description            then its own pid, as do_spl_agent_login_check) and
# @description            brought back by do_spl_agent_identity_restore. A
# @description            seat the restore cannot bring back (no session,
# @description            worktree, adapter or transcript) is not stopped and
# @description            is named. An agy lane a restart of the box left down
# @description            (lifetime/ws-wait) is brought back too. The lift carries the counts to the hub
# @description            (`spool fleet-load unpause <kind> <restarted> <skipped>`)
# @description   none     (signed out) pause (workspace, kind) on this box for
# @description            8 days less a minute, reason "logged out"; a run
# @description            while there is still no login re-sets it
# @description   expired  nothing: no stop, no lift (a restart would come
# @description            back dead)
# @description Seats of another kind, or of another workspace's OS user on a
# @description shared box, are never touched (R9, R10); the hub write is
# @description refused when the caller's desk serves another workspace
# @description (SPOOL_TENANT). Its last line is the report:
# @description `WS_VENDOR_RESTART login=<l> stopped=<n> restored=<n> skipped=<ids|none> pause=<p>`.
# @description Dry run unless DRY_RUN=0: the plan, no stop and no hub write.
# @param TENANT_ID (required) - the workspace slug
# @param VENDOR_KIND (optional) - the agent kind (default claude)
# @param WS_VENDOR_USER (optional) - the workspace's OS user on this box; default the relay's binding (WSR_USER), needed by hand
# @param WS_VENDOR_LOGIN (optional) - ok, expired or none: the login as probed; default the relay's own status op
# @param WS_VENDOR_STOP_WAIT (optional) - s a stopped seat gets before KILL, default 15
# @param WS_VENDOR_SEATS_CMD (optional, tests) - prints "<id> <pid> <pane> <kind> <user>" per live seat
# @param WS_VENDOR_HUB_CMD (optional, tests) - replaces `spool`: gets `fleet-load pause|unpause ...`
# @param DRY_RUN (optional) - 1 (default) or 0
# @example TENANT_ID=acme VENDOR_KIND=claude WS_VENDOR_USER=agent ./run -a do_spl_ws_vendor_restart
# @example TENANT_ID=acme WS_VENDOR_USER=agent WS_VENDOR_LOGIN=none DRY_RUN=0 ./run -a do_spl_ws_vendor_restart
#------------------------------------------------------------------------------

do_spl_ws_vendor_restart() {
  local tenant="${TENANT_ID:-}" kind="${VENDOR_KIND:-claude}" dry="${DRY_RUN:-1}" user login
  [[ "$tenant" =~ ^[a-z0-9][a-z0-9-]{0,62}$ ]] || { do_log "FATAL TENANT_ID is no workspace slug: '$tenant'"; return 1; }
  [[ "$kind" =~ ^(claude|grok|agy|qwen|mistral|codex)$ ]] || { do_log "FATAL VENDOR_KIND is no agent kind: '$kind'"; return 1; }
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  user="${WS_VENDOR_USER:-${WSR_USER:-}}"
  [[ "$user" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { do_log "FATAL no OS user of '$tenant' on this box (WS_VENDOR_USER, or the relay's binding)"; return 1; }
  login="$(spl_wvr_login "$tenant" "$kind" "$user")"
  local WVR_STOPPED=0 WVR_RESTORED=0 WVR_PAUSE="kept"
  local -a WVR_SKIPPED=() WVR_PLAN=()
  case "$login" in
    ok)
      spl_wvr_restart "$kind" "$user" "$dry"
      spl_wvr_hub "$tenant" "$dry" unpause "$kind" "$WVR_RESTORED" "$(spl_wvr_join , "${WVR_SKIPPED[@]}")" && WVR_PAUSE="lifted" ;;
    none)
      spl_wvr_hub "$tenant" "$dry" pause "$kind" "$(date -u -d "@$(( $(date +%s) + 8 * 86400 - 60 ))" +%Y-%m-%dT%H:%M:%SZ)" "logged out" &&
        WVR_PAUSE="set" ;;
    *) do_log "INFO the $kind login of '$tenant' on this box is '$login': no seat is stopped, no pause changes" ;;
  esac
  (( dry )) && [[ "$WVR_PAUSE" != kept ]] && WVR_PAUSE="would-be-$WVR_PAUSE"
  local p skipped; for p in "${WVR_PLAN[@]}"; do echo "PLAN $p"; done
  skipped="$(spl_wvr_join , "${WVR_SKIPPED[@]}")"
  printf 'WS_VENDOR_RESTART login=%s stopped=%s restored=%s skipped=%s pause=%s\n' "$login" "$WVR_STOPPED" "$WVR_RESTORED" \
    "${skipped:-none}" "$WVR_PAUSE"
}

# spl_wvr_join <sep> <word...>: the words joined by sep.
spl_wvr_join() { local IFS="$1"; shift; printf '%s' "$*"; }

# spl_wvr_login <tenant> <kind> <user>: ok, expired, none or unknown, from
# WS_VENDOR_LOGIN, else the relay's own status op of the kind (row L3's
# spl_wsr_status for claude, row L4's spl_wsk_<kind> status for the others).
spl_wvr_login() {
  local line="" fn="spl_wsk_${2//-/_}"
  if [[ -n "${WS_VENDOR_LOGIN:-}" ]]; then
    [[ "$WS_VENDOR_LOGIN" =~ ^(ok|expired|none)$ ]] && { echo "$WS_VENDOR_LOGIN"; return; }
    echo unknown; return
  fi
  if [[ "$2" == claude ]] && declare -F spl_wsr_status >/dev/null; then line="$(spl_wsr_status 2>/dev/null | tail -n 1)"
  elif declare -F "$fn" >/dev/null; then line="$("$fn" status "$1" "$3" 0 2>/dev/null | tail -n 1)"
  fi
  case "$line" in
    *" signed_in=yes "*|*" signed_in=yes") echo ok ;;
    *" signed_in=expired"*) echo expired ;;
    *" signed_in=no"*) echo none ;;
    *) echo unknown ;;
  esac
}

# spl_wvr_seats <kind> <user>: "<id> <pid> <pane>" of every live seat of
# that kind run by that user on this box, from the identity map.
spl_wvr_seats() {
  local id pid pane k u
  while read -r id pid pane k u; do
    [[ -n "$pane" && "$k" == "$1" && "$u" == "$2" ]] && echo "$id $pid $pane"
  done < <(spl_wvr_all_seats)
}

# spl_wvr_all_seats: "<id> <pid> <pane> <kind> <user>" of every live agent.
spl_wvr_all_seats() {
  if [[ -n "${WS_VENDOR_SEATS_CMD:-}" ]]; then bash -c "$WS_VENDOR_SEATS_CMD"; return 0; fi
  local id pid pane live kind user
  live="$(ai_tmux list-panes -a -F '#{pane_id}' 2>/dev/null)"
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    kind="$(ai_field "$id" kind)"; user="$(ai_field "$id" user)"
    pid="$(ai_alive_fast "$id")" || continue
    pane="$(ai_pane_of "$id" "$live")" || continue
    echo "$id $pid $pane ${kind:-claude} ${user:-?}"
  done < <(ai_live_ids)
}

# spl_wvr_restart <kind> <user> <dry>: stop and restore every seat of kind
# run by user, one at a time, the unrestorable ones left running and named.
# The stop and the restore are do_spl_agent_login_check's (_lc_stop,
# _lc_restore, _lc_restorable), with its test seams.
spl_wvr_restart() {
  local kind="$1" user="$2" dry="$3" id pid pane why seats
  spl_wvr_deps || return 0
  # shellcheck disable=SC2034  # the _lc_* helpers read and count these
  local LC_DRY="$dry" LC_RESTORED=0 LC_FAILED=0 LC_STOPPED=0 home
  # shellcheck disable=SC2034
  local -a LC_NOTE=() LC_WARN=()
  home="$(getent passwd "$user" | cut -d: -f6)"
  seats="$(spl_wvr_seats "$kind" "$user")"
  while read -r id pid pane; do
    [[ -n "$id" ]] || continue
    if ! why="$(IDENTITY_RESTORE_USER="$user" LOGIN_AGENT_HOME="${LOGIN_AGENT_HOME:-$home}" _lc_restorable "$id")"; then
      WVR_SKIPPED+=("$id"); do_log "WARN $id cannot be restored ($why): not stopped"; continue
    fi
    if (( dry )); then WVR_PLAN+=("stop $id (pane $pane, pid $pid) and restore it"); continue; fi
    if _lc_stop "$id" "$pid" "$pane" "${WS_VENDOR_STOP_WAIT:-15}"; then
      WVR_STOPPED=$((WVR_STOPPED + 1))
      # as the workspace's user, never the box's agent user (SPL-10374)
      IDENTITY_RESTORE_USER="$user" _lc_restore "$id" >&2
    else
      do_log "WARN FAILED to stop $id (pid $pid): left running"; WVR_SKIPPED+=("$id")
    fi
  done <<<"$seats"
  [[ "$kind" != agy ]] || spl_wvr_waiting "$user" "$dry"
  WVR_RESTORED="$LC_RESTORED"
  local n; for n in "${LC_NOTE[@]}"; do do_log "INFO $n"; done
}

# spl_wvr_waiting <user> <dry>: bring back each lane of that user that the boot
# restore left down (<id>/lifetime/ws-wait "<user> <session>", SPL-10383), when
# the id still has that session and does not run.
spl_wvr_waiting() {
  local f id u sid had
  for f in "${SPOOL_ROOT:-/var/spool-hub}"/*/lifetime/ws-wait; do
    { [[ -r "$f" ]] && read -r u sid <"$f" && [[ "$u" == "$1" ]]; } || continue
    id="${f%/lifetime/ws-wait}"; id="${id##*/}"
    [[ "$(ai_field "$id" session_id)" == "$sid" ]] && ! ai_alive_fast "$id" >/dev/null || continue
    if (( $2 )); then WVR_PLAN+=("restore $id, down since a restart of the box"); continue; fi
    had="$LC_RESTORED"; IDENTITY_RESTORE_USER="$1" _lc_restore "$id" </dev/null >&2
    (( LC_RESTORED > had )) || WVR_SKIPPED+=("$id")
  done
}

# spl_wvr_deps: the identity map and the login check's stop and restore.
spl_wvr_deps() {
  local run; run="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
  declare -F _lc_stop >/dev/null || source "$run/spl-agent-login-check.func.sh" || return 1
  declare -F ai_live_ids >/dev/null && return 0
  # shellcheck source=../features/spawn-agents/lib/agent-identity.inc.sh
  source "$run/../features/spawn-agents/lib/agent-identity.inc.sh"
}

# spl_wvr_hub <tenant> <dry> <pause|unpause> <kind> <args...>: the box's own
# pause of (tenant, kind) on the hub (rdb 0341), through the caller's desk;
# refused when that desk serves another workspace (R10).
spl_wvr_hub() {
  local tenant="$1" dry="$2" out; shift 2
  if [[ -n "${SPOOL_TENANT:-}" && "$SPOOL_TENANT" != "$tenant" ]]; then
    do_log "WARN this desk serves '$SPOOL_TENANT': the $1 of '$tenant' is not sent (spec 192 R10)"; return 1
  fi
  if (( dry )); then WVR_PLAN+=("spool fleet-load $*"); return 0; fi
  if out="$(${WS_VENDOR_HUB_CMD:-spool} fleet-load "$@" 2>&1)"; then
    do_log "OK the hub took fleet-load $1 $2 for '$tenant' on this box"; return 0
  fi
  do_log "WARN the hub did not take fleet-load $1 $2: $(tail -n 1 <<<"$out" | cut -c1-160)"; return 1
}
