#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Restart a tmux server that do_tmux_unhang could not free, AS THE
# @description SOCKET OWNER, on the owner's go only (SPL-8231, owner poll
# @description 1627b1df answer A "Yes, restart it then"). The box-exec row
# @description tmux-restart (cnf env.box.exec_allow) runs it; it switches to the
# @description socket owner the way do_tmux_unhang does (sudo -n -u '#<uid>').
# @description
# @description REFUSED (exit 2, nothing read or signalled) unless TMUX_RESTART=1
# @description AND OWNER_GO is the uuid of the owner's go message. The go is
# @description logged (stdout and <state dir>/tmux-restart.log) before anything.
# @description   1. RECORD the panes it can still read into
# @description      <state dir>/panes-<UTC stamp>.tsv, its path printed as
# @description      "tmux-restart panes file=<path> panes=<n> source=<tmux|proc>":
# @description      from tmux list-panes -a when the server answers, else from
# @description      /proc: each child of the server that is not a window-sort
# @description      hook child is a pane (pid, cwd, TMUX_PANE from its environ,
# @description      the args of its first child, e.g. the agent). Columns:
# @description      session_window window_name pane_pid pane_id cwd args
# @description      That list is what the agent identity restore reads.
# @description   2. STOP the server pid (the "tmux: server" process holding the
# @description      socket's listening inode): SIGTERM, SIGKILL after
# @description      TMUX_RESTART_GRACE seconds if the same process still lives.
# @description      Explicit pid only, never a pattern kill. Every pane of the
# @description      server dies with it: that is the go's point.
# @description   3. START a fresh server on the same socket:
# @description      tmux -S <socket> new-session -d -s <TMUX_RESTART_SESSION>
# @description      in a scope of its own, never in a lane's (SPL-8342,
# @description      spawn-agents/lib/tmux-server-scope.inc.sh). From inside a
# @description      lane where no scope can be made it is REFUSED (exit 2)
# @description      before 1: nothing is stopped
# @description   4. PROBE it again.
# @description Exit 0 the fresh server answers, 1 it does not, 2 refused /
# @description NO_SUDO / no server process found while the socket answers.
# @param TMUX_RESTART (required) - 1, the switch
# @param OWNER_GO (required) - the owner's go message uuid
# @param TMUX_RESTART_SESSION (optional) - the fresh server's first session, default main
# @param TMUX_RESTART_GRACE (optional) - seconds between TERM and KILL, 1..30, default 5
# @param TMUX_RESTART_STATE_DIR (optional) - default <SPL_STATE_DIR or
# @param   $HOME/.local/state/csi-spl>/tmux-restart
# @param TMUX_UNHANG_SOCKET / _TIMEOUT / _TMUX_BIN / _PROC / _SUDO_CMD / _KILL_CMD
# @param   (optional) - as for do_tmux_unhang
# @example TMUX_RESTART=1 OWNER_GO=<uuid> ./run -a do_tmux_restart
#------------------------------------------------------------------------------

do_tmux_restart() {
  local uid sock owner tmo="${TMUX_UNHANG_TIMEOUT:-3}" grace="${TMUX_RESTART_GRACE:-5}"
  local proc="${TMUX_UNHANG_PROC:-/proc}" go="${OWNER_GO:-}" spid probe dir file
  local uuid_re='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  if [[ "${TMUX_RESTART:-}" != 1 || ! "$go" =~ $uuid_re ]]; then
    tmux_unhang_log "FATAL tmux-restart REFUSED: it needs TMUX_RESTART=1 and OWNER_GO=<the owner's go message uuid> (got TMUX_RESTART='${TMUX_RESTART:-}' OWNER_GO='$go'); nothing was done"
    return 2
  fi
  [[ "$tmo" =~ ^[1-4]$ && "$grace" =~ ^([1-9]|[12][0-9]|30)$ ]] ||
    { tmux_unhang_log "FATAL TMUX_UNHANG_TIMEOUT must be 1..4 and TMUX_RESTART_GRACE 1..30 seconds"; return 2; }
  uid="$(id -u)"
  sock="${TMUX_UNHANG_SOCKET:-${TMUX_HEALTH_SOCKET:-${SPOOL_TMUX_SOCKET:-${TMUX_TMPDIR:-/tmp}/tmux-$uid/default}}}"
  owner="$(tmux_unhang_owner "$sock")"
  if [[ -n "$owner" && "$owner" != "$uid" ]]; then
    [[ -z "${TMUX_UNHANG_AS_OWNER:-}" ]] ||
      { tmux_unhang_log "FATAL tmux-restart NOT_OWNER socket=$sock owner_uid=$owner my_uid=$uid after the switch"; return 2; }
    tmux_unhang_as_owner "$owner" "$sock" do_tmux_restart
    return $?
  fi

  tmux_restart_scope_ok || return 2
  dir="${TMUX_RESTART_STATE_DIR:-${SPL_STATE_DIR:-$HOME/.local/state/csi-spl}/tmux-restart}"
  { mkdir -p "$dir" && chmod 700 "$dir"; } || { tmux_unhang_log "FATAL tmux-restart cannot create $dir"; return 2; }
  printf '%s\tgo=%s\tsocket=%s\tuid=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$go" "$sock" "$uid" >>"$dir/tmux-restart.log"
  tmux_unhang_log "INFO tmux-restart go=$go socket=$sock (logged in $dir/tmux-restart.log)"

  probe="$(tmux_unhang_probe "$sock" "$tmo")"
  spid="$(tmux_unhang_server_pid "$proc" "$sock")"
  tmux_unhang_log "INFO tmux-restart before: probe $probe server_pid=${spid:-none}"
  if [[ -z "$spid" && "$probe" != DOWN* ]]; then
    tmux_unhang_log "FATAL tmux-restart no server process holds $sock while the probe reads ${probe%% *}: nothing was stopped"
    return 2
  fi

  file="$dir/panes-$(date -u +%Y%m%dT%H%M%SZ).tsv"
  tmux_restart_record "$proc" "$sock" "$tmo" "$probe" "$spid" "$file"

  [[ -z "$spid" ]] || tmux_restart_stop "$proc" "$spid" "$grace"
  tmux_unhang_log "INFO tmux-restart start: tmux -S $sock new-session -d -s ${TMUX_RESTART_SESSION:-main}"
  tmux_restart_start "$sock"
  probe="$(tmux_unhang_probe "$sock" "$tmo")"
  spid="$(tmux_unhang_server_pid "$proc" "$sock")"
  tmux_unhang_log "INFO tmux-restart after: probe $probe server_pid=${spid:-none} panes_file=$file"
  [[ "$probe" == OK* ]]
}

# tmux_restart_scope_ok - load the scope library; 1 when the fresh server could
# only start inside a lane's scope (asked before the old one is stopped)
tmux_restart_scope_ok() {
  local self; self="$(tmux_unhang_self)"
  # shellcheck source=../../../../csi-spl-orc/src/bash/features/spawn-agents/lib/tmux-server-scope.inc.sh
  declare -F tmux_server_new_session >/dev/null ||
    source "${self%/*}/../../../../csi-spl-orc/src/bash/features/spawn-agents/lib/tmux-server-scope.inc.sh" ||
    { tmux_unhang_log "FATAL tmux-restart cannot load tmux-server-scope.inc.sh: nothing was stopped"; return 1; }
  if tmux_server_start_refused; then
    tmux_unhang_log "FATAL tmux-restart $TMUX_SERVER_NOTE: nothing was stopped"
    return 1
  fi
}

# tmux_restart_start <socket> - the fresh server, in a scope of its own
tmux_restart_start() {
  tmux_server_new_session -- timeout -k 1 10 "${TMUX_UNHANG_TMUX_BIN:-tmux}" -S "$1" -- \
    new-session -d -s "${TMUX_RESTART_SESSION:-main}" </dev/null >/dev/null 2>&1 ||
    tmux_unhang_log "WARN tmux-restart new-session exited $?"
  [[ -z "$TMUX_SERVER_NOTE" ]] || tmux_unhang_log "INFO tmux-restart $TMUX_SERVER_NOTE"
}

# tmux_restart_record <proc> <socket> <timeout> <probe> <server pid> <file> -
# the pane list, from tmux when it answers, else from /proc
tmux_restart_record() {
  local proc="$1" sock="$2" tmo="$3" probe="$4" spid="$5" file="$6" src=proc tmp c k paths pane cwd args
  : >"$file" && chmod 600 "$file"
  printf 'session_window\twindow_name\tpane_pid\tpane_id\tcwd\targs\n' >"$file"
  if [[ "$probe" == OK* ]]; then
    tmp="$(mktemp "${TMPDIR:-/tmp}/tmux-restart.XXXXXX")" || return 0
    # into a file, never a pipe (tmux-health-guard)
    if timeout -k 1 "$tmo" "${TMUX_UNHANG_TMUX_BIN:-tmux}" -S "$sock" list-panes -a \
      -F '#{session_name}:#{window_index}	#{window_name}	#{pane_pid}	#{pane_id}	#{pane_current_path}	#{pane_start_command}' \
      </dev/null >"$tmp" 2>/dev/null && [[ -s "$tmp" ]]; then
      cat "$tmp" >>"$file" && src=tmux
    fi
    rm -f "$tmp"
  fi
  if [[ "$src" == proc && -n "$spid" ]]; then
    paths="$(tmux_unhang_hook_paths)"
    while IFS= read -r c; do
      [[ -n "$c" ]] || continue
      tmux_unhang_is_hook "$proc" "$c" "$paths" && continue
      cwd="$(readlink "$proc/$c/cwd" 2>/dev/null)"
      pane="$(tr '\0' '\n' <"$proc/$c/environ" 2>/dev/null | sed -n 's/^TMUX_PANE=//p' | sed -n 1p)"
      k="$(tmux_unhang_children "$proc" "$c" | sed -n 1p)"
      args="$(tmux_unhang_argv "$proc" "${k:-$c}" | tr '\n\t' '  ')"
      printf '?\t?\t%s\t%s\t%s\t%s\n' "$c" "${pane:-?}" "${cwd:-?}" "${args% }" >>"$file"
    done < <(tmux_unhang_children "$proc" "$spid")
  fi
  tmux_unhang_log "INFO tmux-restart panes file=$file panes=$(($(wc -l <"$file") - 1)) source=$src"
}

# tmux_restart_stop <proc> <server pid> <grace> - TERM, then KILL the same
# process (same start time) if it still lives; the one explicit pid only
tmux_restart_stop() {
  local proc="$1" spid="$2" grace="$3" st0 st i
  local -a kill_cmd
  read -r -a kill_cmd <<<"${TMUX_UNHANG_KILL_CMD:-kill}"
  st0="$(tmux_unhang_stat "$proc" "$spid")" || return 0
  tmux_unhang_log "INFO tmux-restart SIGTERM server pid $spid"
  "${kill_cmd[@]}" -TERM "$spid" 2>/dev/null
  for ((i = 0; i < grace * 4; i++)); do
    st="$(tmux_unhang_stat "$proc" "$spid")" && [[ "${st#* }" == "${st0#* }" ]] || return 0
    sleep 0.25
  done
  tmux_unhang_log "INFO tmux-restart SIGKILL server pid $spid, alive after ${grace}s"
  "${kill_cmd[@]}" -KILL "$spid" 2>/dev/null
  for ((i = 0; i < 8; i++)); do
    st="$(tmux_unhang_stat "$proc" "$spid")" && [[ "${st#* }" == "${st0#* }" ]] || return 0
    sleep 0.25
  done
  tmux_unhang_log "WARN tmux-restart server pid $spid still alive after SIGKILL"
}
