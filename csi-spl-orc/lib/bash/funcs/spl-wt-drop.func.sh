#!/bin/bash
#------------------------------------------------------------------------------
# spl_wt_drop <repo> <path>
#   Remove the caller's OWN worktree <path> of <repo>: its folder and its entry
#   in the common .git/worktrees, nothing else. Always returns 0.
#
# Never a bare prune of the whole repository (SPL-8365): git then drops every
# unlocked entry whose folder the CALLER cannot see, so one run as one OS user
# unregistered the live worktree another user kept under a 0700 folder.
# The first remove fails on a broken tree (its .git file is gone); with the
# folder deleted the second one takes the entry. -f twice: a locked one too.
#------------------------------------------------------------------------------
spl_wt_drop() {
  git -C "$1" worktree remove -f -f "$2" >/dev/null 2>&1 && return 0
  rm -rf -- "$2" || true
  git -C "$1" worktree remove -f -f "$2" >/dev/null 2>&1 || true
}
