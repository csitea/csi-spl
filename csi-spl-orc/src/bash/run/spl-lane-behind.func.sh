#!/bin/bash
#------------------------------------------------------------------------------
# @description How far each live worker lane on THIS machine is behind
# @description origin/master, against the rebase-often rule (seed INTEGRATION
# @description (3b); owner HUM-10, t1 feb11733, SPL-8224): one line per lane
# @description with unlanded work, `<ID> ahead=<n> behind=<n> behind_min=<m> DUE|ok`
# @description (DUE at 10 or more behind, or behind for 5 min or more), then
# @description `lanes= due= median_behind= max_behind=`. Fetches origin master
# @description once per repository first. Dry run (report only) unless
# @description DRY_RUN=0, which runs the box's scheduled prompts now in place of
# @description the report (cnf/box-crons/scheduled-prompts.list, SPL-9915: each
# @description agent whose interval has passed; the box cron does it every
# @description minute). It never rebases a lane: the lane does. The code:
# @description features/spawn-agents/scripts/lane-behind-report.sh and
# @description scheduled-prompts.sh.
# @param DRY_RUN (optional) - 1 (default) reports only, 0 runs the scheduled prompts
# @param LANE_BEHIND_FETCH (optional) - 1 (default) fetches first, 0 uses the refs on disk
# @param LANE_BEHIND_MAX (optional) - commits behind that make a lane due, default 10
# @param LANE_BEHIND_MIN (optional) - minutes behind that make a lane due, default 5
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ./run -a do_spl_lane_behind
# @example DRY_RUN=0 ./run -a do_spl_lane_behind
#------------------------------------------------------------------------------
do_spl_lane_behind() {
  local dry="${DRY_RUN:-1}" s="$PROJ_PATH/src/bash/features/spawn-agents/scripts/lane-behind-report.sh"
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  if [[ "$dry" == 1 ]]; then
    LANE_BEHIND_FETCH="${LANE_BEHIND_FETCH:-1}" bash "$s"
  else
    bash "$s" --nudge
  fi
}
