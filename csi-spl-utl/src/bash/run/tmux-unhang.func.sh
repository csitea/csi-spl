#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Read a hung tmux server, and un-hang it from a hook pile-up,
# @description AS THE SOCKET OWNER (SPL-8231, owner poll 40d3da9d answer A).
# @description The box-exec rows tmux-read and tmux-unhang
# @description (cnf env.box.exec_allow) run it as the box-exec user, who does
# @description not own the fleet socket: the action then re-runs itself as the
# @description owner, sudo -n -u '#<socket uid>' (no password; none on file
# @description prints NO_SUDO and exits 2, nothing else is tried).
# @description
# @description READ (always): the probe (tmux list-sessions under a timeout,
# @description into a file, never a pipe), the server pid (the "tmux: server"
# @description process holding the socket's listening inode, from /proc), its
# @description State and wchan, every child of the server with etime and args,
# @description and the counts:
# @description   tmux-unhang probe=<OK|HUNG|DOWN|ERROR> server_pid=<n> children=<n>
# @description     hook_children=<n> tmux_sort=<n>
# @description A HOOK CHILD is a direct child of the server whose argv is the
# @description window-sort hook exactly, with the script at one of the hook
# @description paths (this checkout's tmux-sort-windows.sh and the one named in
# @description the owner's installed tmux-agent-status.conf):
# @description   sh -c 'bash <path> --hook >/dev/null 2>&1'   or   bash <path> --hook
# @description
# @description UNHANG (TMUX_UNHANG=1 only): SIGTERM to each hook child and its
# @description own descendants, by explicit pid (never a pattern kill), SIGKILL
# @description after TMUX_UNHANG_GRACE seconds to those same pids still alive
# @description (same start time: a reused pid is never hit), then probes again.
# @description It NEVER signals the server, nor a child that is not a hook child.
# @description Exit 0 the (last) probe is OK, 1 it is not, 2 usage / NO_SUDO /
# @description NOT_OWNER after the switch / no server found to read.
# @param TMUX_UNHANG (optional) - 1 stops the hook children; anything else, read only
# @param TMUX_UNHANG_SOCKET (optional) - default TMUX_HEALTH_SOCKET, SPOOL_TMUX_SOCKET,
# @param   else ${TMUX_TMPDIR:-/tmp}/tmux-<uid>/default
# @param TMUX_UNHANG_TIMEOUT (optional) - probe seconds 1..4, default 3
# @param TMUX_UNHANG_GRACE (optional) - seconds between TERM and KILL, 1..10, default 2
# @param TMUX_UNHANG_HOOK_PATHS (optional) - space-separated hook script paths (box-local);
# @param   default: this checkout's, the installed conf's and the owner's ~/.tmux.conf's
# @param TMUX_UNHANG_CONF_HOME (optional) - test seam: the home whose confs are read
# @param TMUX_UNHANG_TMUX_BIN / _PROC / _SUDO_CMD / _KILL_CMD (optional) - test seams
# @example ./run -a do_tmux_unhang
# @example TMUX_UNHANG=1 ./run -a do_tmux_unhang
#------------------------------------------------------------------------------
do_tmux_unhang() {
  local uid sock owner tmo="${TMUX_UNHANG_TIMEOUT:-3}" grace="${TMUX_UNHANG_GRACE:-2}"
  local proc="${TMUX_UNHANG_PROC:-/proc}" spid probe rc=0
  uid="$(id -u)"
  sock="${TMUX_UNHANG_SOCKET:-${TMUX_HEALTH_SOCKET:-${SPOOL_TMUX_SOCKET:-${TMUX_TMPDIR:-/tmp}/tmux-$uid/default}}}"
  [[ "$tmo" =~ ^[1-4]$ && "$grace" =~ ^([1-9]|10)$ ]] ||
    { tmux_unhang_log "FATAL TMUX_UNHANG_TIMEOUT must be 1..4 and TMUX_UNHANG_GRACE 1..10 seconds"; return 2; }

  owner="$(tmux_unhang_owner "$sock")"
  if [[ -n "$owner" && "$owner" != "$uid" ]]; then
    [[ -z "${TMUX_UNHANG_AS_OWNER:-}" ]] ||
      { tmux_unhang_log "FATAL tmux-unhang NOT_OWNER socket=$sock owner_uid=$owner my_uid=$uid after the switch"; return 2; }
    tmux_unhang_as_owner "$owner" "$sock"
    return $?
  fi

  probe="$(tmux_unhang_probe "$sock" "$tmo")"
  spid="$(tmux_unhang_server_pid "$proc" "$sock")"
  tmux_unhang_report "$proc" "$sock" "$probe" "$spid"
  if [[ "${TMUX_UNHANG:-}" == 1 ]]; then
    [[ -n "$spid" ]] || { tmux_unhang_log "FATAL tmux-unhang no server process holds $sock: nothing to un-hang"; return 2; }
    tmux_unhang_stop "$proc" "$spid" "$grace"
    probe="$(tmux_unhang_probe "$sock" "$tmo")"
    tmux_unhang_report "$proc" "$sock" "$probe" "$spid"
  elif [[ -z "$spid" && "$probe" != DOWN* ]]; then
    rc=2
  fi
  [[ "$probe" == OK* ]] || ((rc)) || rc=1
  return "$rc"
}

# tmux_unhang_owner <socket> - the uid that owns the socket (or its closed dir), or ""
tmux_unhang_owner() {
  local sock="$1"
  if [[ ! -e "$sock" && -d "${sock%/*}" && ! -x "${sock%/*}" ]]; then
    stat -c %u "${sock%/*}" 2>/dev/null
  elif [[ -S "$sock" ]]; then
    stat -c %u "$sock" 2>/dev/null
  fi
}

# tmux_unhang_as_owner <uid> <socket> [action] - re-run the action (default
# do_tmux_unhang) as the socket owner, with this file and tmux-restart.func.sh
# loaded and only the TMUX_UNHANG*, TMUX_RESTART* and OWNER_GO vars passed
tmux_unhang_as_owner() {
  local owner="$1" sock="$2" action="${3:-do_tmux_unhang}" v self
  local -a sudo_cmd envs=(TMUX_UNHANG_AS_OWNER=1 "TMUX_UNHANG_SOCKET=$sock")
  read -r -a sudo_cmd <<<"${TMUX_UNHANG_SUDO_CMD:-sudo}"
  for v in $(compgen -v TMUX_UNHANG_) $(compgen -v TMUX_RESTART); do
    [[ "$v" == TMUX_UNHANG_SOCKET || "$v" == TMUX_UNHANG_AS_OWNER ]] || envs+=("$v=${!v}")
  done
  [[ -n "${TMUX_UNHANG:-}" ]] && envs+=("TMUX_UNHANG=$TMUX_UNHANG")
  [[ -n "${OWNER_GO:-}" ]] && envs+=("OWNER_GO=$OWNER_GO")
  if ! "${sudo_cmd[@]}" -n -u "#$owner" -- true </dev/null >/dev/null 2>&1; then
    tmux_unhang_log "WARN tmux-unhang NO_SUDO socket=$sock owner_uid=$owner my_uid=$(id -u): this user has no password-less sudo to uid $owner; nothing was read, stopped or restarted"
    return 2
  fi
  tmux_unhang_log "INFO tmux-unhang socket=$sock is owned by uid $owner: running $action as that user"
  self="$(tmux_unhang_self)"
  # shellcheck disable=SC2016 # $1..$3 expand in the child shell, on purpose
  "${sudo_cmd[@]}" -n -u "#$owner" -- env "${envs[@]}" bash -c '. "$1" && . "$2" && "$3"' tmux-unhang \
    "$self" "${self%/*}/tmux-restart.func.sh" "$action" </dev/null
}

# tmux_unhang_probe <socket> <timeout> - "OK sessions=<n>" | "HUNG" | "DOWN (...)" | "ERROR (...)"
tmux_unhang_probe() {
  local sock="$1" tmo="$2" outf out rc n=0
  [[ -S "$sock" ]] || { echo "DOWN (no socket at $sock)"; return 0; }
  # into a file, never a pipe: a frozen server keeps a pipe open (tmux-health-guard)
  outf="$(mktemp "${TMPDIR:-/tmp}/tmux-unhang.XXXXXX")" || { echo "ERROR (mktemp failed)"; return 0; }
  timeout -k 1 "$tmo" "${TMUX_UNHANG_TMUX_BIN:-tmux}" -S "$sock" list-sessions </dev/null >"$outf" 2>&1
  rc=$?
  out="$(<"$outf")"; rm -f "$outf"
  [[ -n "$out" ]] && n="$(grep -c '' <<<"$out")"
  if ((rc == 0)); then echo "OK sessions=$n"
  elif ((rc == 124 || rc == 137)); then echo "HUNG (list-sessions gave no answer in ${tmo}s)"
  elif [[ "$out" == *"no server running"* || "$out" == *"error connecting"* || "$out" == *"Connection refused"* \
    || "$out" == *"server exited unexpectedly"* ]]; then echo "DOWN (${out//$'\n'/ })"
  else echo "ERROR (exit $rc: ${out//$'\n'/ })"
  fi
}

# tmux_unhang_server_pid <proc> <socket> - the "tmux: server" pid holding the
# socket's listening inode (from <proc>/net/unix and each server's fds), or ""
tmux_unhang_server_pid() {
  local proc="$1" sock="$2" inode d fd
  inode="$(awk -v p="$sock" '$NF == p && $6 == "01" { print $7; exit }' "$proc/net/unix" 2>/dev/null)"
  [[ -n "$inode" ]] || return 0
  for d in "$proc"/[0-9]*; do
    [[ "$(cat "$d/comm" 2>/dev/null)" == "tmux: server" ]] || continue
    for fd in "$d"/fd/*; do
      [[ "$(readlink "$fd" 2>/dev/null)" == "socket:[$inode]" ]] && { echo "${d##*/}"; return 0; }
    done
  done
}

# tmux_unhang_stat <proc> <pid> - "<ppid> <starttime>" from <proc>/<pid>/stat
tmux_unhang_stat() {
  local s
  s="$(cat "$1/$2/stat" 2>/dev/null)" || return 1
  s="${s##*) }"
  # shellcheck disable=SC2086 # split the fields on purpose
  set -- $s
  [[ "$#" -ge 20 ]] || return 1
  echo "$2 ${20}"
}

# tmux_unhang_children <proc> <pid> - the direct children of <pid>
tmux_unhang_children() {
  local d st
  for d in "$1"/[0-9]*; do
    st="$(tmux_unhang_stat "$1" "${d##*/}")" || continue
    [[ "${st%% *}" == "$2" ]] && echo "${d##*/}"
  done
}

# tmux_unhang_tree <proc> <pid> - <pid> and all its descendants, parents first
tmux_unhang_tree() {
  local -a q=("$2"); local p c
  while ((${#q[@]})); do
    p="${q[0]}"; q=("${q[@]:1}"); echo "$p"
    while IFS= read -r c; do [[ -n "$c" ]] && q+=("$c"); done < <(tmux_unhang_children "$1" "$p")
  done
}

# tmux_unhang_argv <proc> <pid> - the argv, NUL-split, one per line
tmux_unhang_argv() { tr '\0' '\n' <"$1/$2/cmdline" 2>/dev/null; }

# tmux_unhang_hook_paths - the exact hook script paths, one per line
tmux_unhang_hook_paths() {
  local home conf p
  if [[ -n "${TMUX_UNHANG_HOOK_PATHS:-}" ]]; then tr ' ' '\n' <<<"$TMUX_UNHANG_HOOK_PATHS"; return 0; fi
  p="$(tmux_unhang_self)"
  p="$(readlink -f "${p%/*}/../../../../csi-spl-orc/src/bash/features/spawn-agents/scripts/tmux-sort-windows.sh" 2>/dev/null)"
  [[ -n "$p" ]] && echo "$p"
  home="$(getent passwd "$(id -u)" | cut -d: -f6)"
  # the installed conf, and the owner's own ~/.tmux.conf: a box whose hooks
  # sit there (deb, 2026-12-17: the main checkout's script in ~/.tmux.conf, no
  # installed conf) would otherwise count 0 hook children and stop nothing
  home="${TMUX_UNHANG_CONF_HOME:-${home:-$HOME}}"
  for conf in "${SPOOL_INSTALL_PREFIX:-$home/.local}/share/spool-agent/tmux-agent-status.conf" "$home/.tmux.conf"; do
    [[ -r "$conf" ]] && sed -n 's#.*bash \(/[^ ]*/tmux-sort-windows\.sh\) --hook.*#\1#p' "$conf"
  done | sort -u
  return 0
}

# tmux_unhang_is_hook <proc> <pid> <paths> - 0 when the argv is the hook exactly
tmux_unhang_is_hook() {
  local -a a; local p a0
  mapfile -t a < <(tmux_unhang_argv "$1" "$2")
  ((${#a[@]} == 3)) || return 1
  a0="${a[0]##*/}"; a0="${a0#-}"
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    [[ "$a0" == bash && "${a[1]}" == "$p" && "${a[2]}" == --hook ]] && return 0
    [[ "$a0" =~ ^(sh|dash|bash)$ && "${a[1]}" == -c && "${a[2]}" == "bash $p --hook >/dev/null 2>&1" ]] && return 0
  done <<<"$3"
  return 1
}

# tmux_unhang_etime <proc> <starttime> - seconds since the process started
tmux_unhang_etime() {
  local up hz
  up="$(cut -d. -f1 "$1/uptime" 2>/dev/null)" hz="$(getconf CLK_TCK 2>/dev/null || echo 100)"
  if [[ "$up" =~ ^[0-9]+$ && "$2" =~ ^[0-9]+$ ]]; then echo $((up - $2 / hz)); else echo "?"; fi
}

# tmux_unhang_report <proc> <socket> <probe> <server pid> - the READ part
tmux_unhang_report() {
  local proc="$1" sock="$2" probe="$3" spid="$4" paths c st args hook n=0 hooks=0 sorts=0 state wchan
  paths="$(tmux_unhang_hook_paths)"
  tmux_unhang_log "INFO tmux-unhang probe $probe socket=$sock hook_paths=$(tr '\n' ' ' <<<"$paths")"
  if [[ -z "$spid" ]]; then
    tmux_unhang_log "INFO tmux-unhang probe=${probe%% *} server_pid=none children=0 hook_children=0 tmux_sort=0"
    return 0
  fi
  state="$(sed -n 's/^State:[[:space:]]*//p' "$proc/$spid/status" 2>/dev/null)"
  wchan="$(cat "$proc/$spid/wchan" 2>/dev/null)"
  tmux_unhang_log "INFO tmux-unhang server pid=$spid state=${state:-?} wchan=${wchan:-?}"
  while IFS= read -r c; do
    [[ -n "$c" ]] || continue
    st="$(tmux_unhang_stat "$proc" "$c")" || continue
    n=$((n + 1)) hook=no
    args="$(tmux_unhang_argv "$proc" "$c" | tr '\n' ' ')"
    [[ "$args" == *tmux-sort-windows.sh* ]] && sorts=$((sorts + 1))
    tmux_unhang_is_hook "$proc" "$c" "$paths" && hook=yes hooks=$((hooks + 1))
    tmux_unhang_log "INFO tmux-unhang child pid=$c etime=$(tmux_unhang_etime "$proc" "${st#* }")s hook=$hook args=${args% }"
  done < <(tmux_unhang_children "$proc" "$spid")
  tmux_unhang_log "INFO tmux-unhang probe=${probe%% *} server_pid=$spid children=$n hook_children=$hooks tmux_sort=$sorts"
}

# tmux_unhang_stop <proc> <server pid> <grace> - TERM then KILL each hook
# child's tree, by explicit pid; never the server, never a non-hook child
tmux_unhang_stop() {
  local proc="$1" spid="$2" grace="$3" paths c p st i
  local -a pids=() starts=() kill_cmd left=()
  read -r -a kill_cmd <<<"${TMUX_UNHANG_KILL_CMD:-kill}"
  paths="$(tmux_unhang_hook_paths)"
  while IFS= read -r c; do
    [[ -n "$c" ]] || continue
    tmux_unhang_is_hook "$proc" "$c" "$paths" || continue
    while IFS= read -r p; do
      [[ -n "$p" && "$p" != "$spid" ]] || continue
      st="$(tmux_unhang_stat "$proc" "$p")" || continue
      pids+=("$p"); starts+=("${st#* }")
    done < <(tmux_unhang_tree "$proc" "$c")
  done < <(tmux_unhang_children "$proc" "$spid")
  if ((${#pids[@]} == 0)); then tmux_unhang_log "INFO tmux-unhang no hook child to stop"; return 0; fi
  tmux_unhang_log "INFO tmux-unhang SIGTERM ${#pids[@]} pid(s): ${pids[*]}"
  "${kill_cmd[@]}" -TERM "${pids[@]}" 2>/dev/null
  for ((i = 0; i < grace * 4; i++)); do
    left=()
    for c in "${!pids[@]}"; do
      st="$(tmux_unhang_stat "$proc" "${pids[c]}")" && [[ "${st#* }" == "${starts[c]}" ]] && left+=("${pids[c]}")
    done
    ((${#left[@]})) || break
    sleep 0.25
  done
  if ((${#left[@]})); then
    tmux_unhang_log "INFO tmux-unhang SIGKILL ${#left[@]} pid(s) still alive after ${grace}s: ${left[*]}"
    "${kill_cmd[@]}" -KILL "${left[@]}" 2>/dev/null
  fi
  return 0
}

# tmux_unhang_log <line> - the module's do_log when ./run loaded it, else echo
# run.sh's do_log sets the globals type_of_msg, action, rest_of_msg and msg
# (dynamic scope): local here, so a log line never overwrites a caller's
# variable of that name (tmux_unhang_as_owner's action became "tmux-unhang",
# the second word of its own log line, and the switch ran that: exit 127 on
# the first real box, SPL-8231)
tmux_unhang_log() {
  # shellcheck disable=SC2034 # set by do_log, kept local on purpose
  local type_of_msg action rest_of_msg msg
  if declare -F do_log >/dev/null; then do_log "$*"; else echo "$*"; fi
}

# tmux_unhang_self - this file (functions only at top level: the lazy loader
# of run.sh then stubs it instead of sourcing it at every start)
tmux_unhang_self() { readlink -f "${BASH_SOURCE[0]}"; }
