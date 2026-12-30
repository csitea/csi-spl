#!/bin/bash
#------------------------------------------------------------------------------
# @description Remove the review and mutation scratch dirs reviewer seats
# @description leave in a box user's home (SPL-7105, rows C1 + C2 of the box
# @description disk table): a dir directly under $HOME, ~/tmp, ~/.cache or
# @description ~/scratch whose name is review scratch (rv, rev, review, r7,
# @description mut, an agent id ...), named for no live lane, idle 24 h, held
# @description by no process, all the running user's, and every git repo in
# @description it clean with each commit on origin or a patch-id twin on
# @description origin's master; a -gocache / -gotmp dir is a cache. A dir
# @description with no git repo is kept unless HOME_SCRATCH_NOGIT=1. SPL-7248:
# @description a dir a worktree or an alternates file outside it points into
# @description is KEEP host-of (SPL-7288: found under the scan roots, /tmp,
# @description /var/tmp and the lane worktree root; a borrower outside every
# @description link root is still not seen); a kept container (rv/, rev/) is judged per
# @description child; a sub-clone of another repo is checked against its own
# @description origin; a snapshot repo or a worktree whose admin dir is gone
# @description goes only when its files equal an origin commit; deletions only
# @description count as clean. One PLAN|REMOVE / KEEP line per dir with its
# @description reason and the MB its removal frees (hard links once). Dry run
# @description unless DRY_RUN=0. It runs as the home's user: by hand, or
# @description about once a day from the box disk sweep's homescratch step
# @description (SPL-10161; off switch BOX_SWEEP_HOME_SCRATCH=0 on its cron line).
# @param DRY_RUN (optional) - 1 (default) or 0
# @param HOME_SCRATCH_ROOTS (optional) - dirs scanned one level deep
# @param HOME_SCRATCH_AGE_H (optional) - idle hours, default 24
# @param HOME_SCRATCH_NOGIT (optional) - 1 also removes a dir with no git repo, default 0
# @param HOME_SCRATCH_LINK_ROOTS (optional) - dirs searched for worktrees and alternates pointing into a candidate, default HOME_SCRATCH_ROOTS + HOME_SCRATCH_TMP_ROOTS + the lane worktree root (SPL_WT_ROOT); a missing one is skipped
# @param HOME_SCRATCH_TMP_ROOTS (optional) - the temp dirs of that default, default /tmp /var/tmp
# @example ./run -a do_sweep_home_review_scratch
# @example DRY_RUN=0 ./run -a do_sweep_home_review_scratch
#------------------------------------------------------------------------------
do_sweep_home_review_scratch() {
  DRY_RUN="${DRY_RUN:-1}" HOME_SCRATCH_REPO="${HOME_SCRATCH_REPO:-$PROJ_PATH}" bash "$PROJ_PATH/src/bash/scripts/home-review-scratch-sweep.sh"
}
