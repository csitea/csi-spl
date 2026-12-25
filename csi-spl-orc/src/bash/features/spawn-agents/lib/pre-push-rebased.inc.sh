#!/usr/bin/env bash
# pre-push-rebased.inc.sh (SPL-9517) -- the pre-push hook's "rebased on master"
# part, sourced by hooks/pre-push from the PUSHING tree (a tree without this
# file is not asked). Owner HUM-10, t1 91e93445, msg eede29f4: "order a
# pre-push script hook to engorced rebased from master feature branch before
# even own push to own feature branch".
#
#   ppr_behind_check <remote> <log fn>     git's ref lines on stdin
#       rc 0 every pushed branch holds <remote>/master; 1 refused, the one
#       line on stderr. <log fn> gets one audit line per verdict.
#
# One fetch of <remote> master (timeout SPL_PREPUSH_BEHIND_TIMEOUT, default
# 60 s), then each ref line whose remote ref is a branch (refs/heads/*) is
# REFUSED when <remote>/master is not an ancestor of the pushed sha. Passed,
# each named in its log line:
#   delete        a push that deletes a branch (local sha all zeros)
#   tag           refs/tags/*
#   not-a-branch  refs/rdb-claims/*, refs/land-slot/*, refs/land-queue/* ...
#   wip           refs/heads/wip/*: the watchdog's backup of unfinished work
#                 (spec 102 5.4), never gated
#   on-master     the pushed sha is already on <remote>/master
#   owner-go      SPL_PREPUSH_BEHIND_GO=<owner msg id> (a uuid or 8+ hex),
#                 printed and logged; it also passes a failed fetch
# A failed fetch is REFUSED (fail closed), never read as up to date; a remote
# with no master at all (ls-remote rc 2) has nothing to be behind and passes.
# lane-rebase-tick's throwaway replay runs git with core.hooksPath=/dev/null
# and never reaches this file.

_ppr_zero() { case "$1" in *[!0]*) return 1 ;; *) return 0 ;; esac; }

# _ppr_master_sha <remote> - prints <remote>'s master sha, its objects here.
# rc 0 found; 2 the remote has no master; 1 the fetch failed.
_ppr_master_sha() {
  local remote="$1" t="${SPL_PREPUSH_BEHIND_TIMEOUT:-60}" sha rc
  if git remote get-url "$remote" >/dev/null 2>&1 \
     && timeout "$t" git fetch -q --no-write-fetch-head "$remote" master >/dev/null 2>&1 \
     && sha="$(git rev-parse -q --verify "refs/remotes/$remote/master^{commit}" 2>/dev/null)"; then
    echo "$sha"; return 0
  fi
  sha="$(timeout "$t" git ls-remote --exit-code "$remote" refs/heads/master 2>/dev/null)"; rc=$?
  (( rc == 2 )) && return 2
  sha="${sha%%[[:space:]]*}"
  [[ "$rc" == 0 && "$sha" =~ ^[0-9a-f]{40,64}$ ]] || return 1
  git cat-file -e "$sha^{commit}" 2>/dev/null \
    || timeout "$t" git fetch -q --no-write-fetch-head "$remote" master >/dev/null 2>&1
  git cat-file -e "$sha^{commit}" 2>/dev/null || return 1
  echo "$sha"
}

# _ppr_pass_go <rref> <lsha> <log fn> <why> - the owner's go passes it, said.
_ppr_pass_go() {
  echo "pre-push: PASS -- ${1#refs/heads/}: $4; pushed on the owner's go $SPL_PREPUSH_BEHIND_GO (SPL_PREPUSH_BEHIND_GO, SPL-9517)" >&2
  "$3" "OWNER-GO behind-master $1 ${2:0:12} go=$SPL_PREPUSH_BEHIND_GO -- $4"
}

ppr_behind_check() {
  local remote="${1:-origin}" log="${2:-:}" go="${SPL_PREPUSH_BEHIND_GO:-}" lref lsha rref
  local m="" mrc=-1 b n
  if [[ -n "$go" && ! "$go" =~ ^([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|[0-9a-f]{8,40})$ ]]; then
    echo "pre-push: REFUSED -- SPL_PREPUSH_BEHIND_GO='$go' is not an owner message id (a uuid or 8+ hex); unset it, or name the owner's go for this one push" >&2
    "$log" "REFUSE behind-master -- SPL_PREPUSH_BEHIND_GO is not a message id"
    return 1
  fi
  while read -r lref lsha rref _; do
    [[ -n "${lref:-}" ]] || continue
    b="${rref#refs/heads/}"
    if _ppr_zero "${lsha:-0}"; then "$log" "PASS behind-master $rref -- delete"; continue; fi
    case "${rref:-}" in
      refs/tags/*) "$log" "PASS behind-master $rref -- tag"; continue ;;
      refs/heads/wip/?*) "$log" "PASS behind-master $rref -- wip (the watchdog's backup, spec 102 5.4)"; continue ;;
      refs/heads/?*) ;;
      *) "$log" "PASS behind-master $rref -- not-a-branch"; continue ;;
    esac
    if (( mrc < 0 )); then m="$(_ppr_master_sha "$remote")"; mrc=$?; fi
    if (( mrc == 2 )); then "$log" "PASS behind-master $rref -- $remote has no master"; continue; fi
    if (( mrc != 0 )); then
      if [[ -n "$go" ]]; then _ppr_pass_go "$rref" "$lsha" "$log" "the fetch of $remote master failed"; continue; fi
      echo "pre-push: REFUSED -- behind origin/master: cannot tell, the fetch of $remote master failed (fail closed). Run: git fetch origin && git rebase origin/master, then push again (SPL-9517)" >&2
      "$log" "REFUSE behind-master $rref ${lsha:0:12} -- the fetch of $remote master failed"
      return 1
    fi
    if git merge-base --is-ancestor "$m" "$lsha" 2>/dev/null; then
      "$log" "PASS behind-master $rref ${lsha:0:12} -- holds $remote/master ${m:0:12}"; continue
    fi
    if git merge-base --is-ancestor "$lsha" "$m" 2>/dev/null; then
      "$log" "PASS behind-master $rref ${lsha:0:12} -- on-master (already on $remote/master)"; continue
    fi
    n="$(git rev-list --count "$lsha..$m" 2>/dev/null || echo '?')"
    if [[ -n "$go" ]]; then _ppr_pass_go "$rref" "$lsha" "$log" "$n commit(s) behind origin/master"; continue; fi
    echo "pre-push: REFUSED -- behind origin/master: $b (${lsha:0:12}) is $n commit(s) behind origin/master (${m:0:12}). Run: git fetch origin && git rebase origin/master, then push again; a branch already on origin that the rebase rewrote goes again with --force-with-lease=$b:<the sha origin has>, your own branch only (SPL-9517)" >&2
    "$log" "REFUSE behind-master $rref ${lsha:0:12} behind=$n master=${m:0:12}"
    return 1
  done
  return 0
}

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
    _ppr_zero "${lsha:-0}" && continue
    _ppr_zero "${rsha:-0}" && continue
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
