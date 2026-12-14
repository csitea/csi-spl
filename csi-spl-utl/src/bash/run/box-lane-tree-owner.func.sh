#!/bin/bash
#------------------------------------------------------------------------------
# @description One tree, one owner (SPL-7955): give every lane worktree of this
# @description repo (<main checkout>-wt/<id>) and its gitdir
# @description (<common .git>/worktrees/<id>) the one owner, the agent user who
# @description runs it, with its sudo (owner HUM-10 msg c35f964c). Only a linked
# @description worktree whose .git file and gitdir name each other; never the
# @description main checkout, the common .git, a symlink or anything else. One
# @description OK | PLAN | FIXED | FAIL | SKIP line per tree, then a summary.
# @description A one-time repair of trees made before the spawner made them as
# @description the agent user; no cron runs it. Dry run unless DRY_RUN=0.
# @description Rule: csi-spl-doc/doc/md/one-tree-one-owner.md.
# @param DRY_RUN (optional) - 1 (default) prints the plan, 0 chowns
# @param LANE_OWNER_USER (optional) - the one owner, default the caller
# @param LANE_OWNER_WT_ROOT (optional) - the lane worktree root, default <main checkout>-wt
# @param LANE_OWNER_REPO (optional) - a checkout of the repo, default this one
# @param LANE_OWNER_SKIP (optional) - comma list of tree names left alone, default none
# @param LANE_OWNER_SUDO (optional) - the prefix for chown, default "sudo -n" ("" as root)
# @example ./run -a do_box_lane_tree_owner
# @example DRY_RUN=0 ./run -a do_box_lane_tree_owner
#------------------------------------------------------------------------------
do_box_lane_tree_owner() {
  DRY_RUN="${DRY_RUN:-1}" LANE_OWNER_REPO="${LANE_OWNER_REPO:-$PROJ_PATH}" \
    bash "$PROJ_PATH/src/bash/scripts/lane-tree-owner.sh"
}
