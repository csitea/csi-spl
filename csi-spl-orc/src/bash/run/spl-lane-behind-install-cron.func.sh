#!/bin/bash
#------------------------------------------------------------------------------
# @description Install (or remove) the cron line of the rebase-often nudge
# @description (SPL-8224, do_spl_lane_behind): ONE line in the running user's
# @description crontab, every LANE_BEHIND_CRON_EVERY minutes, running
# @description lane-behind-report.sh --nudge with a fetch first, appending to
# @description $SPOOL_ROOT/.lane-behind/lane-behind.log: a lane with unlanded
# @description work 10 or more commits or 60 min behind origin/master gets one
# @description REBASE-DUE note per hour. Tagged `# csi-spl:lane-behind`,
# @description matched only as the whole END of a line; idempotent. From a
# @description linked worktree the install is refused (its path vanishes
# @description with it). Dry run unless DRY_RUN=0 (prints the crontab diff).
# @param LANE_BEHIND_CRON_ACTION (optional) - install (default) | remove
# @param LANE_BEHIND_CRON_EVERY (optional) - minutes between ticks, 1..59, default 15
# @param DRY_RUN (optional) - 1 (default) or 0
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ./run -a do_spl_lane_behind_install_cron
# @example DRY_RUN=0 ./run -a do_spl_lane_behind_install_cron
# @example DRY_RUN=0 LANE_BEHIND_CRON_ACTION=remove ./run -a do_spl_lane_behind_install_cron
#------------------------------------------------------------------------------
do_spl_lane_behind_install_cron() {
  local dry="${DRY_RUN:-1}" act="${LANE_BEHIND_CRON_ACTION:-install}" every="${LANE_BEHIND_CRON_EVERY:-15}"
  local root="${SPOOL_ROOT:-/var/spool-hub}" ct="${LANE_BEHIND_CRONTAB:-crontab}"
  local tag="csi-spl:lane-behind" script want
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  case "$act" in install|remove) ;; *) do_log "FATAL LANE_BEHIND_CRON_ACTION must be install or remove, got: '$act'"; return 1 ;; esac
  [[ "$every" =~ ^[0-9]+$ ]] && (( every >= 1 && every <= 59 )) || { do_log "FATAL LANE_BEHIND_CRON_EVERY must be 1..59 minutes, got: '$every'"; return 1; }
  script="$PROJ_PATH/src/bash/features/spawn-agents/scripts/lane-behind-report.sh"
  [[ "$act" == install ]] && { cron_refuse_linked_worktree "$dry" "${LANE_BEHIND_ALLOW_WORKTREE:-0}" || return 1; }
  want="*/$every * * * * LANE_BEHIND_FETCH=1 bash $script --nudge >> $root/.lane-behind/lane-behind.log 2>&1 # $tag"
  [[ "$act" == install ]] || want=""
  cron_drop_tagged_line "$ct" "$tag" "$dry" "$root/.lane-behind" "$want" || return $(( $? == 2 ? 0 : 1 ))
  do_log "OK the lane-behind nudge cron is $([[ "$act" == install ]] && echo "installed (every ${every}m)" || echo removed)"
}
