#!/usr/bin/env bash
# git-refused.inc.sh — is DIR a git checkout that git REFUSES to read?
# (sourced, not executed; by spawn-core.inc.sh and spawn-window.sh)
#
#   spool_git_refused DIR
#     rc 0  git reads DIR, or DIR is no git checkout at all (no .git at or
#           above it and git says only "not a git repository")
#     rc 3  DIR is in a git checkout git refuses to read, e.g. "fatal:
#           detected dubious ownership" (the checkout's owner is not the user
#           that runs git and it is not in that user's safe.directory). One
#           line on stdout: DIR, git's own message and the hint.
#   A DIR this user may not enter but the agent user may (a closed home,
#   SPL-7926) is judged AS the agent user, who will run the session in it. A
#   respawn (SPAWN_REUSE_ID=1) goes back to its own dir there: rc 0. A NEW
#   lane on a git checkout there is rc 3: the box user cannot make its
#   worktree, and it would start in the shared checkout.
#
# Why (SPL-7907): spawn-core read any rev-parse failure as "not a git
# checkout", so a lane spawned by a user git refused (c-006, then c-022 at
# 01:59Z 2026-12-14, n=2 on one box) started IN the shared checkout, with no
# worktree and no branch, and wrote the tree every seat reads. A refused
# checkout fails the spawn instead; a plain dir still runs in place.

# _spool_git_marker_above DIR: the first DIR or parent holding a .git (dir or
# file: a linked worktree has a .git file), empty when there is none.
_spool_git_marker_above() {
  local d
  d="$(cd "$1" 2>/dev/null && pwd -P)" || return 0
  while :; do
    [ -e "$d/.git" ] && { printf '%s\n' "$d"; return 0; }
    [ "$d" = / ] && return 0
    d="$(dirname "$d")"
  done
}

# shellcheck source=agent-dir.inc.sh
. "$(dirname "${BASH_SOURCE[0]}")/agent-dir.inc.sh"

# The verdict on a DIR only the agent user can enter.
_spool_git_refused_closed() {
  local top
  # shellcheck disable=SC2016 # $1 expands in the inner shell
  spool_as_agent bash -c "$(declare -f _spool_git_marker_above _spool_git_judge)"'; _spool_git_judge "$1"' _ "$1" || return $?
  [ "${SPAWN_REUSE_ID:-0}" != 1 ] || return 0
  top="$(spool_dir_git "$1" rev-parse --show-toplevel 2>/dev/null)" || return 0
  printf '%s is a git checkout (%s) closed to the box user %s: no worktree can be made for a new lane there -- spawn it on a checkout both users can enter; the spawn is refused, never started in the shared checkout\n' "$1" "$top" "$(id -un)"
  return 3
}

spool_git_refused() {
  command -v git >/dev/null 2>&1 || return 0
  if ! spool_dir_open "$1" && spool_agent_dir "$1" >/dev/null; then _spool_git_refused_closed "$1"; return; fi
  _spool_git_judge "$1"
}

_spool_git_judge() {
  local dir="$1" err top msg
  err="$(git -C "$dir" rev-parse --show-toplevel 2>&1 >/dev/null)" && return 0
  top="$(_spool_git_marker_above "$dir")"
  if [ -z "$top" ]; then
    # No .git anywhere above: refused only when git says something other
    # than "not a git repository" (a plain dir keeps running in place).
    grep -q '^fatal:' <<<"$err" || return 0
    grep -q '^fatal: not a git repository' <<<"$err" && return 0
  fi
  [ "$top" != "$(cd "$dir" 2>/dev/null && pwd -P)" ] || top=""
  msg="$(printf '%s\n' "$err" | tr '\t' ' ' | sed -E 's/^ +//; /^$/d' | paste -sd ' ' -)"
  printf '%s is a git checkout%s that git refuses to read as %s: %s -- fix its owner, or add it to that user'"'"'s safe.directory (the git config command above); the spawn is refused, never started in the shared checkout\n' \
    "$dir" "${top:+ ($top)}" "$(id -un)" "${msg:-git rev-parse failed with no message}"
  return 3
}
