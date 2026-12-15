#!/usr/bin/env bash
# agent-dir.inc.sh — a session's dir when the box user may not enter it
# (sourced, not executed; needs SPOOL_AGENT_USER, read from box.env by
# spool_env_resolve).
#
# Why (SPL-7926): on a box whose box user (tmux, crons) and agent user have
# closed homes (0700), a seat's dir may lie in the agent user's home. The
# takeover of 2026-12-13T22:28Z ran `cd <that dir>` as the box user and no
# session started. So: the box user looks first, as before, and only where it
# is refused the AGENT user is asked. An open dir, or a box with one user,
# never costs a sudo. No home's mode is changed.
# Guard: tests/test-seat-start-closed-home.sh.

# spool_as_agent CMD...: run CMD as the agent user, directly when that is us.
spool_as_agent() {
  if [ -z "${SPOOL_AGENT_USER:-}" ] || [ "$(id -un)" = "$SPOOL_AGENT_USER" ]; then "$@"
  else sudo -n -H -u "$SPOOL_AGENT_USER" "$@"; fi
}

# spool_dir_open DIR: 0 when this user can enter DIR.
spool_dir_open() { [ -n "${1:-}" ] && (cd -- "$1" || exit 1) 2>/dev/null; }

# spool_agent_dir DIR: DIR's physical path when this user or else the agent
# user can enter it; 1 and nothing when neither can.
spool_agent_dir() {
  [ -n "${1:-}" ] || return 1
  (cd -- "$1" 2>/dev/null && pwd -P) && return 0
  { [ -n "${SPOOL_AGENT_USER:-}" ] && [ "$(id -un)" != "$SPOOL_AGENT_USER" ]; } || return 1
  # shellcheck disable=SC2016 # $1 expands in the inner shell
  spool_as_agent bash -c 'cd -- "$1" && pwd -P' _ "$1" 2>/dev/null
}

# spool_dir_git DIR ARGS...: git -C DIR, as the agent user where this user
# cannot enter DIR.
spool_dir_git() {
  local d="$1"; shift
  if spool_dir_open "$d" || ! spool_agent_dir "$d" >/dev/null; then git -C "$d" "$@"
  else spool_as_agent git -C "$d" "$@"; fi
}
