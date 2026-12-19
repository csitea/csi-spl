#!/usr/bin/env bash
# tmux-server-reap.inc.sh - stop a PRIVATE tmux server (a test's own socket)
# and every process it started, by pid. Never by pattern.
#
# Why (SPL-7947): `tmux kill-server` alone leaves a pane that ignores SIGHUP,
# and a test stopped before its EXIT trap (SIGKILL) never runs it at all; the
# server has its own session, outside the gate's process group, so nothing
# else stops it. c-511's pre-push gate left one for about 2 h: a test spool
# CLE-4441 server under /tmp/ppf.*/tmp.*/tmux.sock with its
# spool-notice-pane.sh strip and that strip's `tail`.
#
# The pids are read BEFORE the kill: once the server is gone its panes are
# reparented and their tree can no longer be read from it. Each pid is kept
# once (deduplicated across the server tree and list-panes) and the TERM
# grace is bounded by wall-clock time (SPL-8607).

# _tsr_alive <pid> - the pid runs (a zombie, already dead but not yet reaped
# by whoever inherited it, does not count).
_tsr_alive() {
  local st
  st="$(ps -o stat= -p "$1" 2>/dev/null)"
  [[ -n "$st" && "$st" != Z* ]]
}

# _tsr_tree <pid> - the pid and every descendant, one per line.
_tsr_tree() {
  local c
  echo "$1"
  for c in $(ps -o pid= --ppid "$1" 2>/dev/null); do _tsr_tree "$c"; done
}

# _tsr_now_us - current wall-clock time in microseconds (written to REPLY).
_tsr_now_us() {
  if [[ -n "${EPOCHREALTIME:-}" ]]; then
    REPLY="${EPOCHREALTIME//[!0-9]/}"
  else
    REPLY=$(( SECONDS * 1000000 ))
  fi
}

# tmux_server_reap <socket>... - for each socket a live server answers on:
# deduplicates its server pid and its panes' process trees, runs kill-server,
# sends SIGTERM once to each pid, polls on wall-clock time until all exit or
# TMUX_REAP_GRACE_S (default 2) seconds elapse, then sends SIGKILL once to
# any still alive. Prints `tmux-reap: <socket> <n> pid(s)` per server it
# found. Returns 0; a socket nothing answers on is skipped. The caller's own
# process is never signalled: a pane may reap its own server (the t_tmux home
# pane of the spawn-agents tests does once its test is gone, SPL-8400).
tmux_server_reap() {
  local s p c left REPLY grace_us deadline_us me="${BASHPID:-$$}"
  local -a pids
  local -A seen
  grace_us=$(( ${TMUX_REAP_GRACE_S:-2} * 1000000 ))
  for s in "$@"; do
    [ -S "$s" ] || continue
    pids=()
    seen=()
    for p in $(tmux -S "$s" display-message -p '#{pid}' 2>/dev/null) \
             $(tmux -S "$s" list-panes -a -F '#{pane_pid}' 2>/dev/null); do
      [[ "$p" =~ ^[0-9]+$ && -z "${seen[$p]+x}" ]] || continue
      while IFS= read -r c; do
        [[ "$c" =~ ^[0-9]+$ && -z "${seen[$c]+x}" ]] || continue
        seen[$c]=1
        pids+=("$c")
      done < <(_tsr_tree "$p" | grep -vxF "$me")
    done
    (( ${#pids[@]} )) || continue
    echo "tmux-reap: $s ${#pids[@]} pid(s)"
    tmux -S "$s" kill-server 2>/dev/null
    for p in "${pids[@]}"; do kill -TERM "$p" 2>/dev/null; done
    _tsr_now_us
    deadline_us=$(( REPLY + grace_us ))
    while (( grace_us > 0 )); do
      left=0
      for p in "${pids[@]}"; do
        if _tsr_alive "$p"; then left=1; break; fi
        _tsr_now_us
        (( REPLY >= deadline_us )) && { left=1; break; }
      done
      (( left )) || break
      _tsr_now_us
      (( REPLY < deadline_us )) || break
      sleep 0.1
    done
    for p in "${pids[@]}"; do _tsr_alive "$p" && kill -KILL "$p" 2>/dev/null; done
  done
  return 0
}
