#!/bin/bash
#------------------------------------------------------------------------------
# @description do_spl_refactor_hold - prints `held` or `open`: whether
# @description Class: refactor work is held at RHYTHM_NOW (spec 166 row B9;
# @description owner HUM-10, t1 e4b7878a msgs 2a349537 and 7f37902a). Since
# @description row B10 (SPL-7147) the refactor rule is one row of the work
# @description window table, cnf env.rhythm.work_windows (default Mon-Fri
# @description 08:00 to 20:00 in env.rhythm.timezone): this action is
# @description `WORK_CLASS=refactor ./run -a do_spl_work_windows`, the same
# @description verdict. The placer hold and the lane close and restore:
# @description spl-work-windows.func.sh, spl-work-window-lanes.func.sh.
# @param RHYTHM_NOW (optional) - the moment to judge, any `date -d` form (2026-12-01T07:00Z); default now
# @param RHYTHM_CNF (optional) - as do_spl_rhythm_phase: env.rhythm.timezone and env.rhythm.work_windows
# @example ./run -a do_spl_refactor_hold
# @example RHYTHM_NOW=2026-12-01T07:00Z ./run -a do_spl_refactor_hold
#------------------------------------------------------------------------------
do_spl_refactor_hold() {
  declare -F do_spl_work_windows >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-work-windows.func.sh"
  WORK_CLASS=refactor do_spl_work_windows
}
