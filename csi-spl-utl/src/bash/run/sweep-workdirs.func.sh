#!/bin/bash
#------------------------------------------------------------------------------
# @description Remove the finished lanes' working directories listed in this
# @description box's table ($SPOOL_ROOT/workdirs.tsv; the retire lists a lane's
# @description worktree, /tmp scratch and /var/tmp leftovers there instead of
# @description removing them) once their finished_at is older than cnf
# @description env.box.workdir_sweep.age_h (24) hours, or crit_age_h (6) when the
# @description disk is critical (free % <= crit_free_pct, 8), oldest first. A
# @description worktree on a disk over press_used_pct (75) % used goes after
# @description press_age_h (6) hours when its commits are all on a remote
# @description branch and no tmux window carries its id. Only
# @description an unheld directory goes (no process cwd or open fd under it); a
# @description worktree only clean and on its listed branch, through `git
# @description worktree remove`, then `git branch -d` (merged only). One KEEP
# @description line says why a row stays. Dry run unless DRY_RUN=0. The box disk
# @description sweep (csi-spl-orc do_box_disk_sweep, step workdirs) runs it from
# @description its cron line; run it by hand the same way.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param WORKDIR_SWEEP_AGE_H (optional) - default cnf env.box.workdir_sweep.age_h, else 24
# @param WORKDIR_SWEEP_CRIT_AGE_H (optional) - default cnf env.box.workdir_sweep.crit_age_h, else 6
# @param WORKDIR_SWEEP_CRIT_FREE_PCT (optional) - default cnf env.box.workdir_sweep.crit_free_pct, else 8
# @param WORKDIR_SWEEP_PRESS_USED_PCT (optional) - default cnf env.box.workdir_sweep.press_used_pct, else off
# @param WORKDIR_SWEEP_PRESS_AGE_H (optional) - default cnf env.box.workdir_sweep.press_age_h, else off
# @param WORKDIR_SWEEP_PRESS_ONLY (optional) - 1: do nothing unless a listed worktree's disk is over that used %
# @param WORKDIR_SWEEP_FREE_PCT (optional) - the measured free % (the box sweep's), default measured here
# @param WORKDIR_TABLE (optional) - default $SPOOL_ROOT/workdirs.tsv
# @param WORKDIR_SWEEP_ORPHANS (optional) - default cnf env.box.workdir_sweep.orphans, else 0: 1 also sweeps the untabled <repo>-wt/<agent id> worktrees
# @param WORKDIR_SWEEP_ROOT_RM (optional) - default cnf env.box.workdir_sweep.root_rm, else 0: 1 lets root remove a /var/tmp or scratch tree its owner's rm left
# @example ./run -a do_sweep_workdirs
# @example DRY_RUN=0 ./run -a do_sweep_workdirs
# @example WORKDIR_SWEEP_ORPHANS=1 ./run -a do_sweep_workdirs
#------------------------------------------------------------------------------
do_sweep_workdirs() {
  local oa cnf k v
  oa="$(basename "$PROJ_PATH")"; oa="${oa%-utl}"
  cnf="${WORKDIR_SWEEP_CNF:-$PROJ_PATH/../$oa-cnf/$oa/all.env.yaml}"
  for k in age_h crit_age_h crit_free_pct press_used_pct press_age_h orphans root_rm; do
    v="WORKDIR_SWEEP_${k^^}"
    [[ -n "${!v:-}" ]] && continue
    [[ -r "$cnf" ]] && command -v yq >/dev/null 2>&1 || continue
    printf -v "$v" '%s' "$(yq -r ".env.box.workdir_sweep.$k // \"\"" "$cnf" 2>/dev/null)"
    [[ -n "${!v}" ]] && export "${v?}"
  done
  DRY_RUN="${DRY_RUN:-1}" SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" bash "$PROJ_PATH/src/bash/scripts/workdir-sweep.sh"
}
