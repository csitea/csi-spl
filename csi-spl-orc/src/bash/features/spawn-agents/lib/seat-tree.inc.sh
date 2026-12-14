#!/usr/bin/env bash
# seat-tree.inc.sh — end a closed seat's OWN process tree (SPL-7931).
#
# Why: `tmux kill-window` only hangs up the pane's tty. A seat whose agent
# user is not the box user runs as `sudo su --pty - <agent> -c <cli>`: su holds
# a second pty, the CLI sits on that one and never gets the hangup. Measured
# 2026-12-14 with stub seats (n=3 per form): with su --pty the CLI outlived
# its window 6 of 6 with NO signal at all; with no hop, or plain sudo, only a
# CLI that handles SIGHUP outlived it (6 of 6). Such a CLI ran until a reboot.
#
#   seat_tree_add PID...        note PID and its descendants, each with its
#                               start time. Call it BEFORE the window goes: a
#                               process whose parent died has ppid 1 and can
#                               no longer be placed. More calls add up.
#   seat_tree_holds PID         PID was noted
#   seat_tree_end LABEL         what is noted and still runs: a grace for the
#                               hangup, SIGTERM, a wait, SIGKILL. Forgets the
#                               notes. 1 when something still runs.
#   seat_window_kill PANE TMUX-ARGV...
#                               the three steps for the window of PANE: note the
#                               trees of its panes, kill the window, end them.
#                               Run directly (a detached closer, do_spl_gc):
#                               bash seat-tree.inc.sh --kill-window PANE TMUX-ARGV...
#
# A process is signalled only when it was noted under the seat's own pane or
# recorded pid AND its start time is unchanged (no reused pid): never by a
# name pattern. The caller itself and what it started are never noted. Another
# user's process is signalled as its owner (sudo -n -u), as the agent CLI is.
#
# Env: SEAT_END_GRACE_S (default 2), SEAT_END_TERM_S (10), SEAT_END_KILL_S (5).

declare -gA SEAT_TREE=()

_seat_start_of() {  # PID -> its start time; 1 when gone or a zombie
  local s
  { IFS= read -r -d '' s <"/proc/$1/stat"; } 2>/dev/null
  [ -n "${s:-}" ] || return 1
  # shellcheck disable=SC2086 # split on purpose: the fields after "(comm) "
  set -- ${s##*) }
  [ "$1" != Z ] && printf '%s' "${20}"
}

seat_tree_add() {  # PID...
  local p st
  while read -r p; do
    if [ "$p" -gt 1 ] && st="$(_seat_start_of "$p")"; then SEAT_TREE[$p]="$st"; fi
  done < <(ps -eo pid=,ppid= | awk -v roots="$*" -v self="$$" '
    { kids[$2] = kids[$2] " " $1; up[$1] = 1 }
    END {
      n = split(roots, q, " ")
      for (i = 1; i <= n; i++) {
        p = q[i]
        if (p == self || seen[p]++ || !up[p]) continue
        print p
        m = split(kids[p], k, " ")
        for (j = 1; j <= m; j++) q[++n] = k[j]
      }
    }')
  return 0
}

seat_tree_holds() { [ -n "${SEAT_TREE[$1]:-}" ]; }

_seat_tree_left() {  # the noted pids that still run, one per line
  local p
  for p in "${!SEAT_TREE[@]}"; do
    if [ "$(_seat_start_of "$p")" = "${SEAT_TREE[$p]}" ]; then printf '%s\n' "$p"; fi
  done
  return 0
}

_seat_tree_wait() {  # SECONDS -> 0 once nothing noted runs
  local n
  for ((n = $1 * 5; n > 0; n--)); do
    [ -n "$(_seat_tree_left)" ] || return 0
    sleep 0.2
  done
  [ -z "$(_seat_tree_left)" ]
}

_seat_signal() {  # SIGNAL PID: only the noted process, as its owner
  local u
  [ "$(_seat_start_of "$2")" = "${SEAT_TREE[$2]:-none}" ] || return 0
  u="$(stat -c %U "/proc/$2" 2>/dev/null)" || return 0
  if [ "$u" = "$(id -un)" ] || [ "$(id -u)" = 0 ]; then kill -s "$1" "$2" 2>/dev/null || true
  else sudo -n -u "$u" kill -s "$1" "$2" 2>/dev/null </dev/null || true; fi
  return 0
}

seat_tree_end() {  # LABEL
  local left p c n=0 rc=0 sig=TERM
  if ! _seat_tree_wait "${SEAT_END_GRACE_S:-2}"; then
    mapfile -t left < <(_seat_tree_left)
    n="${#left[@]}"
    # what they started since the last note, while they can still be placed
    seat_tree_add "${left[@]}"
    for p in $(_seat_tree_left); do
      # The wrappers leave by themselves once the CLI is gone; su would
      # SIGKILL the CLI 2 s after its own SIGTERM.
      c="$(cat "/proc/$p/comm" 2>/dev/null)"
      case "$c" in su|sudo) continue ;; esac
      _seat_signal TERM "$p"
      _seat_signal CONT "$p"   # a stopped process takes the TERM only once continued
    done
    if ! _seat_tree_wait "${SEAT_END_TERM_S:-10}"; then
      sig=TERM+KILL
      mapfile -t left < <(_seat_tree_left)
      seat_tree_add "${left[@]}"
      for p in $(_seat_tree_left); do _seat_signal KILL "$p"; done
      _seat_tree_wait "${SEAT_END_KILL_S:-5}" || rc=1
    fi
    if [ "$rc" = 0 ]; then
      echo "seat-tree: ended ${n} process(es) of ${1} that outlived the window (${sig})"
    else
      echo "seat-tree: WARN of ${1} still running: $(_seat_tree_left | tr '\n' ' ')" >&2
    fi
  fi
  SEAT_TREE=()
  return "$rc"
}

seat_window_kill() {  # PANE TMUX-ARGV...
  local pane="$1" rc=0; shift
  # tmux may resolve a target it cannot find to the current window: only a
  # pane that is listed.
  "$@" list-panes -a -F '#{pane_id}' 2>/dev/null | grep -E "^${pane}([^0-9]|\$)" >/dev/null || return 1
  # shellcheck disable=SC2046 # one pid per word
  seat_tree_add $("$@" list-panes -t "$pane" -F '#{pane_pid}' 2>/dev/null | grep -xE '[0-9]+')
  "$@" kill-window -t "$pane" 2>/dev/null || rc=1
  # A window that did not close keeps its processes.
  if [ "$rc" = 0 ]; then seat_tree_end "the window of $pane" || rc=1; else SEAT_TREE=(); fi
  return "$rc"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -uo pipefail
  [ "${1:-}" = --kill-window ] && [[ "${2:-}" =~ ^%[0-9]+$ ]] && [ "$#" -ge 3 ] ||
    { echo "usage: seat-tree.inc.sh --kill-window %PANE TMUX-ARGV..." >&2; exit 2; }
  shift
  seat_window_kill "$@"
fi
