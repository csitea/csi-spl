#!/bin/bash
#------------------------------------------------------------------------------
# @description Install (or remove) the box disk sweep's cron line: ONE line in
# @description the running user's crontab (the box user, <DEV_USER>: its steps
# @description reach the other agent users through sudo -n), every 15 minutes
# @description from minute BOX_SWEEP_CRON_MINUTE (mod 15), running
# @description box-disk-sweep.sh with BOX_SWEEP_GATE=1 (a tick with enough free
# @description space runs only every 4 h; a low-space tick always runs, with
# @description shorter age limits), DRY_RUN=BOX_SWEEP_CRON_DRY_RUN and
# @description BOX_SWEEP_RUNLOG_APPLY=BOX_SWEEP_CRON_RUNLOG_APPLY, appending to
# @description <log dir>/box-disk-sweep.log. Tagged `# csi-spl:box-disk-sweep`,
# @description matched only as the whole END of a line, so no other job is
# @description touched; idempotent (the line is replaced in place). From a
# @description linked worktree the install is refused (its path vanishes).
# @description A BOX_SWEEP_JOURNAL_MAX already on the tagged line is kept.
# @description A crontab that cannot be read stops the install, the remove and
# @description the dry run (FATAL, nothing written); a user with none yet goes on.
# @description Dry run unless DRY_RUN=0 (prints the crontab diff).
# @param BOX_SWEEP_CRON_ACTION (optional) - install (default) | remove
# @param BOX_SWEEP_CRON_MINUTE (optional) - 0..59, default 41
# @param BOX_SWEEP_CRON_DRY_RUN (optional) - the line's DRY_RUN: 0 (default) or 1
# @param BOX_SWEEP_CRON_SEAT_SCRATCH (optional) - the line's BOX_SWEEP_SEAT_SCRATCH: 1 runs the seatscratch step (SPL-6812), 0 skips it; unset keeps the line's value; a line with none gets 1 when the step's scratch root is a dir on this box, else stays off (SPL-8954)
# @param BOX_SWEEP_CRON_SEAT_SCRATCH_ROOT (optional) - the scratch root that default checks, default /mnt/data/tmp (do_sweep_seat_scratch's own default)
# @param BOX_SWEEP_CRON_HOME_SCRATCH (optional) - the line's BOX_SWEEP_HOME_SCRATCH: 1 runs the homescratch step about once a day (SPL-10161), 0 is the off switch; unset keeps the line's value; a line with none gets 1
# @param BOX_SWEEP_CRON_RUNLOG_APPLY (optional) - the line's BOX_SWEEP_RUNLOG_APPLY: 1 (live; SPL-2804) or 0 (plan); unset keeps the line's value (0 when two tagged lines disagree); a line with none gets 1
# @param BOX_SWEEP_CRON_LOG_DIR (optional) - default /var/<org>/<app>/box-disk-sweep
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_box_disk_sweep_install_cron
# @example DRY_RUN=0 ./run -a do_box_disk_sweep_install_cron
# @example DRY_RUN=0 BOX_SWEEP_CRON_ACTION=remove ./run -a do_box_disk_sweep_install_cron
#------------------------------------------------------------------------------
do_box_disk_sweep_install_cron() {
  local dry="${DRY_RUN:-1}" act="${BOX_SWEEP_CRON_ACTION:-install}" min="${BOX_SWEEP_CRON_MINUTE:-41}"
  local live="${BOX_SWEEP_CRON_DRY_RUN:-0}" rla="${BOX_SWEEP_CRON_RUNLOG_APPLY:-}" ct="${BOX_SWEEP_CRONTAB:-crontab}"
  local logdir="${BOX_SWEEP_CRON_LOG_DIR:-}" tag="csi-spl:box-disk-sweep" script want jm="" l
  local ss="${BOX_SWEEP_CRON_SEAT_SCRATCH:-}" sl="" ssr="${BOX_SWEEP_CRON_SEAT_SCRATCH_ROOT:-/mnt/data/tmp}"
  local hs="${BOX_SWEEP_CRON_HOME_SCRATCH:-}" hl=1 rll="" why="set by BOX_SWEEP_CRON_RUNLOG_APPLY"
  local cur err errf rc=0
  if [[ -z "$logdir" ]]; then
    declare -F spl_var_app_subdir >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-run-paths.func.sh"
    spl_var_app_subdir logdir box-disk-sweep || { do_log "FATAL cannot derive the box disk sweep log dir (no tree for spl_run_paths): set BOX_SWEEP_CRON_LOG_DIR"; return 1; }
  fi
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  [[ "$live" == 0 || "$live" == 1 ]] || { do_log "FATAL BOX_SWEEP_CRON_DRY_RUN must be 0 or 1, got: '$live'"; return 1; }
  [[ -z "$rla" || "$rla" == 0 || "$rla" == 1 ]] || { do_log "FATAL BOX_SWEEP_CRON_RUNLOG_APPLY must be 0 or 1, got: '$rla'"; return 1; }
  [[ -z "$ss" || "$ss" == 0 || "$ss" == 1 ]] || { do_log "FATAL BOX_SWEEP_CRON_SEAT_SCRATCH must be 0 or 1, got: '$ss'"; return 1; }
  [[ -z "$hs" || "$hs" == 0 || "$hs" == 1 ]] || { do_log "FATAL BOX_SWEEP_CRON_HOME_SCRATCH must be 0 or 1, got: '$hs'"; return 1; }
  case "$act" in install|remove) ;; *) do_log "FATAL BOX_SWEEP_CRON_ACTION must be install or remove, got: '$act'"; return 1 ;; esac
  [[ "$min" =~ ^[0-9]+$ ]] && (( min <= 59 )) || { do_log "FATAL BOX_SWEEP_CRON_MINUTE must be 0..59, got: '$min'"; return 1; }
  script="$PROJ_PATH/src/bash/scripts/box-disk-sweep.sh"
  [[ "$act" == install ]] && { cron_refuse_linked_worktree "$dry" "${BOX_SWEEP_ALLOW_WORKTREE:-0}" || return 1; }
  # a failed read is not an empty crontab: going on would lose the line's settings and every other job
  errf="$(mktemp)" || { do_log "FATAL cannot make a temp file - nothing changed"; return 1; }
  cur="$($ct -l 2>"$errf")" || rc=$?
  err="$(<"$errf")"; rm -f "$errf"
  if [[ "$rc" != 0 ]] && ! [[ "$rc" == 1 && -z "$cur" && "$err" =~ ^(crontab:\ )?no\ crontab\ for\ [^[:space:]]+$ ]]; then
    do_log "FATAL cannot read the crontab (exit $rc: ${err//$'\n'/ }) - nothing changed"; return 1
  fi
  while IFS= read -r l; do
    [[ "$l" == *" # $tag" && "$l" =~ [[:space:]](BOX_SWEEP_JOURNAL_MAX=[0-9]+[KMGT]?)[[:space:]] ]] && jm="${BASH_REMATCH[1]} "
    [[ "$l" == *" # $tag" && "$l" =~ [[:space:]](BOX_SWEEP_SEAT_SCRATCH=[01])[[:space:]] ]] && sl="${BASH_REMATCH[1]} "
    [[ "$l" == *" # $tag" && "$l" =~ [[:space:]]BOX_SWEEP_HOME_SCRATCH=([01])[[:space:]] ]] && hl="${BASH_REMATCH[1]}"
    # box-disk-sweep.sh deletes only at 1, so any other value is a 0; one 0 wins over a second line's 1
    [[ "$l" == *" # $tag" && "$l" =~ [[:space:]]BOX_SWEEP_RUNLOG_APPLY=([^[:space:]]+)[[:space:]] && "$rll" != 0 ]] && { rll=0; [[ "${BASH_REMATCH[1]}" == 1 ]] && rll=1; }
  done <<<"$cur"
  if [[ -z "$ss" && -z "$sl" ]]; then
    # no root dir: the step would exit 2 on every tick, so it stays off
    if [[ -d "$ssr" ]]; then ss=1; else do_log "INFO seat scratch stays off: no scratch root dir $ssr on this box"; fi
  fi
  [[ -n "$ss" ]] && sl="BOX_SWEEP_SEAT_SCRATCH=$ss "
  if [[ -z "$rla" ]]; then
    rla="${rll:-1}"; why="kept from the installed line"; [[ -n "$rll" ]] || why="the default, no installed line sets it"
  fi
  [[ "$act" == install ]] && do_log "INFO runlogs apply=$rla: $why"
  want="$((min % 15))-59/15 * * * * DRY_RUN=$live BOX_SWEEP_RUNLOG_APPLY=$rla ${jm}${sl}BOX_SWEEP_GATE=1 BOX_SWEEP_LOCK=$logdir/box-disk-sweep.lock BOX_SWEEP_HOME_SCRATCH=${hs:-$hl} bash $script >> $logdir/box-disk-sweep.log 2>&1 # $tag"
  [[ "$act" == install ]] || want=""
  cron_drop_tagged_line "$ct" "$tag" "$dry" "$logdir" "$want" || return $(( $? == 2 ? 0 : 1 ))
  do_log "OK the box disk sweep cron is $([[ "$act" == install ]] && echo "installed (DRY_RUN=$live, runlogs apply=$rla, seat scratch=$(sl="${sl#*=}"; echo "${sl:-0 }" | tr -d " "), home scratch=${hs:-$hl}, every 15 min from :$((min % 15)), gated)" || echo removed)"
}
