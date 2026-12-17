#!/usr/bin/env bash
# tmux-server-scope.inc.sh: the one way this repo starts the box's fleet tmux
# server (SPL-8342, spec 071 section 11.5). A server started from inside a
# lane stays in that lane's memory-limited scope (spl-lane-<id>-<pid>.scope,
# lane-mem-scope.sh): sudo changes the user, not the cgroup, and tmux's daemon
# fork does not leave it. Every pane of the box is then charged to one lane.
#
#   tmux_server_new_session [HOP...] -- TMUX [OPT...] -- new-session ARG...
#       HOP   the user hop to the socket owner (sudo -n -u <user>), or nothing
#       TMUX  the tmux command with its socket options, as every call uses it
#     1. a server answers (or hangs): the command runs as it is; it is only a
#        client, and starts nothing
#     2. no server: the command runs in a scope of its own,
#        spl-tmux-<n>.scope in spl-tmux.slice of the socket owner's systemd
#        manager. Only when that user lingers: without it the manager, and the
#        server with it, stops at the user's last logout
#     3. no such scope can be made: inside a lane scope REFUSED, return 75 and
#        nothing is started; elsewhere (cron, a login) the plain start, as
#        before
#     TMUX_SERVER_NOTE is set to one line for the caller's log: how the server
#     was started, or why not. Empty for 1.
#   tmux_server_start_refused [HOP...]
#       return 0, with TMUX_SERVER_NOTE, when 3 would refuse a start here: to
#       ask before a running server is stopped for a new one
#   tmux_server_lane_scope PID
#       print the cgroup of PID and return 0 when it is a lane's scope
#
# Env: TMUX_SCOPE_PROC (/proc), TMUX_SCOPE_TIMEOUT (3: seconds to ask for a
# running server). Test: tests/test-tmux-server-scope.sh

tmux_server_lane_scope() {  # PID|self
  local line
  while IFS= read -r line; do
    [[ "$line" =~ /spl-lane-[^/]+\.scope(/|$) ]] && { printf '%s\n' "${line#*::}"; return 0; }
  done 2>/dev/null < "${TMUX_SCOPE_PROC:-/proc}/$1/cgroup"
  return 1
}

# Can HOP's user hold a lasting scope? Sets TSS_RUN, the prefix; else TSS_WHY.
_tmux_server_scope_run() {  # [HOP...]
  local uid
  TSS_RUN=() TSS_WHY=""
  uid="$("$@" id -u </dev/null 2>/dev/null)"
  [[ "$uid" =~ ^[0-9]+$ ]] || { TSS_WHY="the socket owner's uid cannot be read"; return 1; }
  command -v systemd-run >/dev/null 2>&1 || { TSS_WHY="no systemd-run"; return 1; }
  [[ "$(timeout 5 loginctl show-user "$uid" --property=Linger 2>/dev/null)" == Linger=yes ]] ||
    { TSS_WHY="uid $uid does not linger (loginctl enable-linger)"; return 1; }
  TSS_RUN=("$@" env "XDG_RUNTIME_DIR=/run/user/$uid" systemd-run --user --scope --quiet --collect --slice=spl-tmux.slice)
  timeout 10 "${TSS_RUN[@]}" -- true </dev/null >/dev/null 2>&1 ||
    { TSS_WHY="systemd-run refused a probe scope for uid $uid"; return 1; }
}

_tmux_server_refuse() {  # LANE_CGROUP WHY
  TMUX_SERVER_NOTE="REFUSED: no tmux server started from inside the lane scope $1, its memory limit would hold every pane of the box ($2); start it from the box user's cron or login (SPL-8342)"
}

tmux_server_start_refused() {  # [HOP...]
  local -a TSS_RUN=()
  local lane TSS_WHY=""
  TMUX_SERVER_NOTE=""
  lane="$(tmux_server_lane_scope self)" || return 1
  ! _tmux_server_scope_run "$@" || return 1
  _tmux_server_refuse "$lane" "$TSS_WHY"
}

tmux_server_new_session() {
  local -a hop=() tm=() TSS_RUN=()
  local rc=0 lane="" unit TSS_WHY=""
  TMUX_SERVER_NOTE=""
  while (( $# )) && [[ "$1" != -- ]]; do hop+=("$1"); shift; done
  shift
  while (( $# )) && [[ "$1" != -- ]]; do tm+=("$1"); shift; done
  shift
  # a hung server gives no answer (124, 137): it exists, so this starts none
  timeout -k 1 "${TMUX_SCOPE_TIMEOUT:-3}" "${hop[@]}" "${tm[@]}" list-sessions </dev/null >/dev/null 2>&1 || rc=$?
  case "$rc" in 0|124|137) "${hop[@]}" "${tm[@]}" "$@"; return ;; esac

  if _tmux_server_scope_run "${hop[@]}"; then
    unit="spl-tmux-$$-$RANDOM"
    # shellcheck disable=SC2034 # read by the callers
    TMUX_SERVER_NOTE="tmux server started in its own scope $unit.scope"
    "${TSS_RUN[@]}" "--unit=$unit" -- "${tm[@]}" "$@"
    return
  fi
  if lane="$(tmux_server_lane_scope self)"; then
    _tmux_server_refuse "$lane" "$TSS_WHY"
    return 75
  fi
  # shellcheck disable=SC2034
  TMUX_SERVER_NOTE="WARN tmux server started in the caller's cgroup, not in its own scope: $TSS_WHY"
  "${hop[@]}" "${tm[@]}" "$@"
}
