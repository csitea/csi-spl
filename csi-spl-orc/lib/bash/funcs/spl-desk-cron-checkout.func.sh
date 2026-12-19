#!/bin/bash
#------------------------------------------------------------------------------
# @description Create the self-updating checkout an install-cron action points
# @description its line at, when spl_desk_cron_src found none
# @description (SPL_DESK_CRON_CREATE=1): fetch <trunk> in SPL_DESK_CRON_REPO,
# @description unshallow it when it is a shallow clone (spl_git_unshallow),
# @description then add a detached worktree at <src> on origin/<trunk>.
# @description With SPL_DESK_CRON_CREATE other than 1 it calls no git, rc 0.
# @description It never exits and sets no trap; each caller keeps its rc.
# @param src (required) - the checkout path (SPL_DESK_CRON_SRC)
# @param trunk (required) - the trunk branch (DESK_CRON_TRUNK, default master)
# @return 0 created, or nothing to create; 1 FATAL (logged)
# @example spl_desk_cron_checkout "$src" "$trunk" || return 1
#------------------------------------------------------------------------------
spl_desk_cron_checkout() {
  local src="$1" trunk="$2"
  [[ "${SPL_DESK_CRON_CREATE:-0}" == 1 ]] || return 0
  git -C "$SPL_DESK_CRON_REPO" fetch -q origin "$trunk" &&
    spl_git_unshallow "$SPL_DESK_CRON_REPO" &&
    git -C "$SPL_DESK_CRON_REPO" worktree add -q --detach "$src" "origin/$trunk" ||
    { do_log "FATAL could not create the self-updating checkout $src"; return 1; }
}

#------------------------------------------------------------------------------
# @description The dry-run twin of spl_desk_cron_checkout: log the worktree add
# @description it would run when SPL_DESK_CRON_CREATE=1, else print nothing.
# @param src (required) - the checkout path (SPL_DESK_CRON_SRC)
# @param trunk (required) - the trunk branch
# @return 0 always
# @example [[ "$act" == install ]] && spl_desk_cron_checkout_dry "$src" "$trunk"
#------------------------------------------------------------------------------
spl_desk_cron_checkout_dry() {
  local src="$1" trunk="$2"
  [[ "${SPL_DESK_CRON_CREATE:-0}" == 1 ]] || return 0
  do_log "INFO DRY_RUN would: git worktree add --detach $src origin/$trunk (the self-updating checkout)"
}

#------------------------------------------------------------------------------
# @description SPL-8481: make <repo> a full clone when it is shallow. A
# @description self-updating checkout is a worktree of <repo>, so it shares its
# @description .git/shallow; on a shallow clone every `merge-base --is-ancestor`,
# @description "landed?" and `rev-list --count` read past the boundary is wrong
# @description (2026-12: a box's desk-cron tree hung off a `clone --depth 1`
# @description made by the Connect-an-agent block, 470 commits deep).
# @description A full clone: no fetch, rc 0. Shallow: `git fetch -q --unshallow
# @description origin`, then checks the repo reads full.
# @param repo (required) - the git dir's work tree (SPL_DESK_CRON_REPO)
# @return 0 full (or made full); 1 FATAL (logged): unreadable, or still shallow
# @example spl_git_unshallow "$SPL_DESK_CRON_REPO" || return 1
#------------------------------------------------------------------------------
spl_git_unshallow() {
  local repo="$1" shallow
  shallow="$(git -C "$repo" rev-parse --is-shallow-repository 2>/dev/null)" ||
    { do_log "FATAL cannot read whether $repo is a shallow clone"; return 1; }
  [[ "$shallow" == true ]] || return 0
  do_log "INFO $repo is a shallow clone: git fetch --unshallow origin (a checkout on it reads history wrong)"
  git -C "$repo" fetch -q --unshallow origin &&
    [[ "$(git -C "$repo" rev-parse --is-shallow-repository 2>/dev/null)" == false ]] ||
    { do_log "FATAL $repo is still a shallow clone: git -C $repo fetch --unshallow origin failed"; return 1; }
}
