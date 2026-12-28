#!/bin/bash
#------------------------------------------------------------------------------
# @description Remove the older cron line of the rebase nudge, tagged
# @description `# csi-spl:lane-behind` (SPL-8224), from the running user's
# @description crontab. Since SPL-9915 the reminder is a line of
# @description cnf/box-crons/scheduled-prompts.list, sent by the box cron row
# @description `scheduled-prompts`, which do_install_box_crons installs; this
# @description action installs nothing. Until it is removed the older line runs
# @description the same program, under one lock and one set of stamps, so no
# @description agent is asked twice. Idempotent; the tag is matched only as the
# @description whole END of a line. Dry run unless DRY_RUN=0 (prints the diff).
# @param LANE_BEHIND_CRON_ACTION (optional) - remove (default); install is refused and names the box cron row
# @param DRY_RUN (optional) - 1 (default) or 0
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example DRY_RUN=0 ./run -a do_spl_lane_behind_install_cron
#------------------------------------------------------------------------------
do_spl_lane_behind_install_cron() {
  local dry="${DRY_RUN:-1}" act="${LANE_BEHIND_CRON_ACTION:-remove}" rc=0
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  [[ "$act" == remove ]] || { do_log "FATAL LANE_BEHIND_CRON_ACTION=$act: this line is only removed now; install the reminder with BOX_CRONS_ONLY=scheduled-prompts DRY_RUN=0 ./run -a do_install_box_crons"; return 1; }
  cron_drop_tagged_line "${LANE_BEHIND_CRONTAB:-crontab}" csi-spl:lane-behind "$dry" "${SPOOL_ROOT:-/var/spool-hub}/.lane-behind" "" || rc=$?
  (( rc == 0 )) || return $(( rc == 2 ? 0 : 1 ))
  do_log "OK the lane-behind cron line is removed"
}
