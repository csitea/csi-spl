#!/bin/bash
#------------------------------------------------------------------------------
# @description Remove the Claude Code scratch dirs of DEAD sessions of the
# @description agent user (SPOOL_AGENT_USER, else the box config's, else the
# @description running user; run as another user it runs itself again as the
# @description agent user via sudo -n, SPL-4463) from the shared /tmp tmpfs
# @description (/tmp/claude-<uid>/<project>/<session-uuid>/, and since Claude
# @description Code 2.1.346 /tmp/claude-<uid>/s/<id>/, <id> a hash of the
# @description session uuid), which the CI runners share: a dir goes only when
# @description no live session claims it (a running pid in
# @description ~/.claude/sessions/*.json, or its uuid on a running command
# @description line), no process has its cwd or an open file in it, AND
# @description nothing in it changed for
# @description SCRATCH_SWEEP_AGE_H hours (2: lanes rotate hourly). Inode
# @description guard: below SCRATCH_INODE_MIN_FREE_PCT free inodes, the dead
# @description dirs idle SCRATCH_PRESSURE_AGE_M minutes go too, oldest first,
# @description until the projected free inodes reach the threshold (PRESSURE
# @description lines). A dir whose du --inodes count fails stops that pass
# @description (PRESSURE WARN); a df row with a non-numeric inode total or
# @description IFree skips the guard. One PLAN|REMOVE / KEEP line per dir.
# @description Dry run unless DRY_RUN=0. The cron line is
# @description do_tmp_scratch_sweep_install_cron.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param SPOOL_AGENT_USER (optional) - whose scratch; default as above
# @param SCRATCH_ROOT (optional) - default /tmp/claude-<agent uid>
# @param SCRATCH_SESSIONS (optional) - default <agent home>/.claude/sessions
# @param SCRATCH_SWEEP_AGE_H (optional) - idle hours before removal, default 2
# @param SCRATCH_INODE_MIN_FREE_PCT (optional) - 0..50, default 10; 0 = no inode guard
# @param SCRATCH_PRESSURE_AGE_M (optional) - idle minutes (>= 10) under inode pressure, default 30
# @param SCRATCH_DF (optional) - the df command, default df (tests)
# @example ./run -a do_tmp_scratch_sweep
# @example SCRATCH_INODE_MIN_FREE_PCT=20 ./run -a do_tmp_scratch_sweep
# @example DRY_RUN=0 ./run -a do_tmp_scratch_sweep
#------------------------------------------------------------------------------
do_tmp_scratch_sweep() {
  DRY_RUN="${DRY_RUN:-1}" bash "$PROJ_PATH/src/bash/scripts/tmp-scratch-sweep.sh"
}
