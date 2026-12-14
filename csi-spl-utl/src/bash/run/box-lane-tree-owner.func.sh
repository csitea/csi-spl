#!/bin/bash
#------------------------------------------------------------------------------
# @description Lane tree owners (SPL-7955), the working box's layout (owner
# @description msg 177fbe1b; dispatch holder c-002 msg a1d3624b): every lane
# @description worktree of this repo (<main checkout>-wt/<id>) and its gitdir
# @description (<common .git>/worktrees/<id>) end group-writable (g+rwX), every
# @description dir setgid (g+s). A file owned by the main checkout's owner or by
# @description LANE_OWNER_ALSO, in the main checkout's group, keeps its owner;
# @description any other file becomes the main checkout's owner:group. The
# @description agent user is in that group. Only a linked worktree whose
# @description .git file and gitdir name each other; never the main checkout,
# @description the common .git, a symlink or anything else. A file with more
# @description than one hard link (node_modules in a shared package store) is
# @description kept. One OK | PLAN | FIXED | FAIL | SKIP line per tree, then a
# @description summary. A repair by hand, run by the agent user with its sudo;
# @description no cron runs it. Dry run unless DRY_RUN=0.
# @description Rule: csi-spl-doc/doc/md/one-tree-one-owner.md.
# @param DRY_RUN (optional) - 1 (default) prints the plan, 0 repairs
# @param LANE_OWNER_USER (optional) - the owner, default the main checkout's
# @param LANE_OWNER_GROUP (optional) - the group, default the main checkout's
# @param LANE_OWNER_ALSO (optional) - the second allowed owner, default the caller (the agent user)
# @param LANE_OWNER_WT_ROOT (optional) - the lane worktree root, default <main checkout>-wt
# @param LANE_OWNER_REPO (optional) - a checkout of the repo, default this one
# @param LANE_OWNER_SKIP (optional) - comma list of tree names left alone, default none
# @param LANE_OWNER_SUDO (optional) - the prefix for chown and chmod, default "sudo -n" ("" as root)
# @example ./run -a do_box_lane_tree_owner --lane-owner-skip c-039,c-049
# @example DRY_RUN=0 ./run -a do_box_lane_tree_owner
#------------------------------------------------------------------------------
do_box_lane_tree_owner() {
  DRY_RUN="${DRY_RUN:-1}" LANE_OWNER_REPO="${LANE_OWNER_REPO:-$PROJ_PATH}" \
    bash "$PROJ_PATH/src/bash/scripts/lane-tree-owner.sh"
}
