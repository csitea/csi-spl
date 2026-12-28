#!/usr/bin/env bash
# pre-push-own-branch.inc.sh (SPL-9517) -- a lane rewrites only its OWN feature
# branch (owner HUM-10, msg 1e08fba6). Sourced from the PUSHING tree by
# hooks/pre-push (ppr_rewrite_check) and by do_spl_push_master
# (ppr_lane_id, ppr_own_branch); the hook does not ask a tree without this
# file. Its sibling pre-push-rebased.inc.sh refuses a push that is behind master.

# ppr_own_branch <branch> <id> - 0 when <branch> is <id>'s own feature branch:
# review/<id>..., wip/<id>... (then the end or one of - _ . /) or <id>-...
# The same rule as own_branch in force-push-guard.inc.sh (owner msg 1e08fba6).
ppr_own_branch() {
  local b="$1" id="$2" p
  [[ "$id" =~ ^[acgmq]-[0-9]{3}$ ]] || return 1
  [[ "$b" == "$id"-* ]] && return 0
  for p in "review/$id" "wip/$id"; do
    [[ "$b" == "$p" || "$b" == "$p"[-_./]* ]] && return 0
  done
  return 1
}

# ppr_lane_id <tree> - prints the lane id of a lane worktree (<id> or
# <id>-..., a linked worktree), nothing and rc 1 for any other tree.
ppr_lane_id() {
  local base="${1##*/}" gd cd
  [[ "$base" =~ ^([acgmq]-[0-9]{3})([._-].*)?$ ]] || return 1
  gd="$(git -C "$1" rev-parse --path-format=absolute --git-dir 2>/dev/null)" || return 1
  cd="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  [[ -n "$gd" && -n "$cd" && "$gd" != "$cd" ]] || return 1
  echo "${BASH_REMATCH[1]}"
}

# ppr_rewrite_check <remote> <log fn> <tree>   git's ref lines on stdin
#   A lane tree's push that REWRITES a branch other than master/main (the
#   remote sha is not an ancestor of the pushed sha; master has its own
#   guard in the hook) is let through only to the lane's OWN branch (owner
#   HUM-10 msg 1e08fba6, SPL-9517: "if they have to they should be able to do
#   that into their own feature branches"). The lane is read from the
#   pushing worktree's name, never from an id the pusher sets. Another
#   lane's branch, or a branch no lane owns, is REFUSED; a remote sha that
#   cannot be resolved here is REFUSED. A tree that is not a lane worktree
#   (a human's checkout) is not asked; the agents' tool guard
#   (force-push-guard.inc.sh) is what allows only the explicit lease form.
ppr_rewrite_check() {
  local remote="${1:-origin}" log="${2:-:}" tree="$3" id lref lsha rref rsha b why
  id="$(ppr_lane_id "$tree")" || return 0
  while read -r lref lsha rref rsha; do
    [[ -n "${lref:-}" ]] || continue
    case "${rref:-}" in refs/heads/master|refs/heads/main) continue ;; refs/heads/?*) ;; *) continue ;; esac
    [[ "${lsha:-0}" == *[!0]* && "${rsha:-0}" == *[!0]* ]] || continue  # a delete, or a new branch
    b="${rref#refs/heads/}" why=""
    git cat-file -e "$rsha^{commit}" 2>/dev/null || git fetch -q --no-write-fetch-head "$remote" "$rref" >/dev/null 2>&1 || true
    if ! git cat-file -e "$rsha^{commit}" 2>/dev/null; then
      why="the remote sha ${rsha:0:12} cannot be resolved here"
    elif git merge-base --is-ancestor "$rsha" "$lsha" 2>/dev/null; then
      continue
    elif ppr_own_branch "$b" "$id"; then
      "$log" "PASS rewrite $rref ${rsha:0:12}..${lsha:0:12} -- $id's own branch (owner msg 1e08fba6)"
      continue
    else
      why="$b is not $id's own branch (review/$id-..., wip/$id-... or $id-...)"
    fi
    echo "pre-push: REFUSED -- this push rewrites $b (${rsha:0:12} is not an ancestor of ${lsha:0:12}): $why. A lane rewrites only its own feature branch, with --force-with-lease=$b:<the sha origin has> (owner msg 1e08fba6, SPL-9517); SPL_PREPUSH_OVERRIDE=1 does not skip this." >&2
    "$log" "REFUSE rewrite $rref ${rsha:0:12}..${lsha:0:12} lane=$id -- $why"
    return 1
  done
  return 0
}
