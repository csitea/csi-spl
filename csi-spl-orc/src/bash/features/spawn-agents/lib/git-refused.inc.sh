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

spool_git_refused() {
  local dir="$1" err top msg
  command -v git >/dev/null 2>&1 || return 0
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
