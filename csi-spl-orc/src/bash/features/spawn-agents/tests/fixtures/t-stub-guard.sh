#!/usr/bin/env bash
# t-stub-guard.sh - keeps the stub seats of a close-window test from outliving
# it (SPL-8491; the t_tmux side is SPL-8400's fixtures/t-home-pane.sh).
#
# Why: the stub CLIs, launchers and second tmux server of
# test-tmux-close-window-{tree,windowless}.sh run in their own sessions
# (setsid), so a gate's `timeout -k` SIGKILL of the test reaches none of them,
# and its EXIT trap never runs. They lived on (`claude 601`, `claude-child
# 600`, c-346 52b7f22f, 2026-12-18), and every one of them held the test's
# open fds, so a lock the gate held on fd 9 stayed held.
#
# The test exports T_STUB_GUARD (this file) and T_STUB_OWNER="<its pid>:<its
# start ticks>"; every process it starts inherits that owner mark. --watch and
# --reap take the mark as an argument and run without it in their own
# environment (env -u T_STUB_OWNER), so they never list their own helpers.
#   . "$T_STUB_GUARD"            sourced first by a stub: closes every fd above 2
#                                of the sourcing shell (255, bash's own script
#                                fd, excepted), so the stub holds no file of the
#                                test's caller
#   t-stub-guard.sh --watch OWNER  detached at the test's start: waits while the
#                                owner pid runs with its start ticks (a zombie
#                                counts as gone), then --reap
#   t-stub-guard.sh --reap OWNER   ends every process that carries this exact owner
#                                mark in its environment, by pid, with KILL, until
#                                none is left (a launcher may start its CLI
#                                again between two kills); never the owner, never
#                                itself. A process of another test or a live seat
#                                carries no such mark and is never signalled.
if [ "${BASH_SOURCE[0]}" != "$0" ]; then
  for _tsg_f in /proc/"$BASHPID"/fd/*; do
    _tsg_f="${_tsg_f##*/}"
    [[ "$_tsg_f" =~ ^[0-9]+$ ]] && (( _tsg_f > 2 && _tsg_f != 255 )) && eval "exec $_tsg_f>&-" 2>/dev/null
  done
  unset _tsg_f
  return 0
fi
set -uo pipefail
owner="${2:-}"
[[ "$owner" =~ ^[0-9]+:[0-9]+$ ]] || { echo "usage: t-stub-guard.sh --watch|--reap PID:START (or source it)" >&2; exit 2; }
opid="${owner%%:*}"
# "<start ticks>" of a live PID; nothing for a gone pid or a zombie
start_of() {
  local s; s="$(cat "/proc/$1/stat" 2>/dev/null)" || return 1; s="${s##*) }"
  [[ "${s%% *}" != Z ]] && cut -d' ' -f20 <<<"$s"
}
# Pids that carry the owner mark, the owner and this process left out.
marked() {
  local e p
  for e in /proc/[0-9]*/environ; do
    p="${e#/proc/}"; p="${p%%/*}"
    [ "$p" = "$opid" ] || [ "$p" = "$$" ] && continue
    grep -qzxF "T_STUB_OWNER=$owner" "$e" 2>/dev/null && echo "$p"
  done
}
reap() {
  local _ p left
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    left="$(marked)"
    [ -n "$left" ] || return 0
    for p in $left; do kill -KILL "$p" 2>/dev/null; done
    sleep 0.2
  done
  echo "t-stub-guard: still marked after 10 rounds: $(marked | tr '\n' ' ')" >&2
  return 1
}
case "${1:-}" in
  --reap) reap ;;
  --watch)
    trap '' HUP TERM
    while [ "$(start_of "$opid")" = "${owner#*:}" ]; do sleep 1; done
    reap ;;
  *) echo "usage: t-stub-guard.sh --watch|--reap PID:START (or source it)" >&2; exit 2 ;;
esac
