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
# @description with no git repo is kept unless HOME_SCRATCH_NOGIT=1. One
# @description PLAN|REMOVE / KEEP line per dir with its reason and MB. Dry run
# @description unless DRY_RUN=0. By hand only, as the home's user: no cron and
# @description no sweep step runs it.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param HOME_SCRATCH_ROOTS (optional) - dirs scanned one level deep
# @param HOME_SCRATCH_AGE_H (optional) - idle hours, default 24
# @param HOME_SCRATCH_NOGIT (optional) - 1 also removes a dir with no git repo, default 0
# @example ./run -a do_sweep_home_review_scratch
# @example DRY_RUN=0 ./run -a do_sweep_home_review_scratch
#------------------------------------------------------------------------------
do_sweep_home_review_scratch() {
  DRY_RUN="${DRY_RUN:-1}" HOME_SCRATCH_REPO="${HOME_SCRATCH_REPO:-$PROJ_PATH}" bash "$PROJ_PATH/src/bash/scripts/home-review-scratch-sweep.sh"
}
