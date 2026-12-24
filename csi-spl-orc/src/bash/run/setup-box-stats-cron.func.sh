#!/bin/bash
#------------------------------------------------------------------------------
# @description Install (or remove, or check) the box-stats cron (rdb 0117, owner
# @description t1 8c4fcc46): ONE line in the box user's crontab running
# @description src/bash/scripts/box-stats-cron.sh, i.e. do_post_box_stats, every
# @description BOX_STATS_CRON_EVERY minutes, so the hub's box history gets one
# @description sample per box per 5 min (the lane map, the first writer, runs
# @description only on spawns and checks). Tagged `# <org>-<app>:box-stats`,
# @description matched EXACTLY at the end of the line. Idempotent: the tagged
# @description line is replaced in place, never appended; every other line is
# @description kept byte for byte. It points at the self-updating checkout the
# @description desk reconcile uses (<shared checkout>-desk-cron, DESK_CRON_SRC
# @description overrides; an agent worktree is refused), so it never runs code
# @description older than trunk. The hub and tenant are lease.conf's, read at
# @description each tick, so nothing env-specific is baked into the line.
# @description BOX_STATS_CRON_ENV=dev works on a SECOND line instead, tagged
# @description `# <org>-<app>:box-stats-dev` (SPL-9250): the same script with
# @description LANE_ENV=dev, so the box's samples reach the dev hub too. It has
# @description its own log dir, lock and CPU state (<log dir>/dev), so the
# @description default line and its cpu_pct stay as they are; neither run ever
# @description touches the other's line. The dev tick needs a pinned dev desk
# @description on the box (do_spl_desk_up), else each one ends in FATAL.
# @description Dry run unless DRY_RUN=0 (prints the crontab diff).
# @param BOX_STATS_CRON_ACTION (optional) - install (default) | remove | check
# @param BOX_STATS_CRON_ENV (optional) - dev = the second line, which posts to the dev hub; unset or prd = the default line (its hub is lease.conf's)
# @param BOX_STATS_CRON_EVERY (optional) - minutes between samples, default 5
# @param BOX_STATS_CRON_OFFSET (optional) - minute offset, default 0 (*/5)
# @param BOX_STATS_CRON_LOG_DIR (optional) - default /var/<org>/<org>-<app>/box-stats; the dev line uses its dev/ subdir
# @param DESK_CRON_SRC / DESK_CRON_SELF_UPDATE / DESK_CRON_TRUNK (optional) - as do_spl_desk_install_service
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_setup_box_stats_cron
# @example DRY_RUN=0 ./run -a do_setup_box_stats_cron
# @example BOX_STATS_CRON_ACTION=check ./run -a do_setup_box_stats_cron
# @example BOX_STATS_CRON_ENV=dev DRY_RUN=0 ./run -a do_setup_box_stats_cron
#------------------------------------------------------------------------------
declare -F spl_desk_cron_update_pre >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-desk-cron-lock.func.sh"
declare -F spl_desk_cron_render >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-desk-install-service.func.sh"
declare -F spl_desk_cron_checkout >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-desk-cron-checkout.func.sh"

do_setup_box_stats_cron() {
  do_require_bin crontab || return 1
  local act="${BOX_STATS_CRON_ACTION:-install}" every="${BOX_STATS_CRON_EVERY:-5}" off="${BOX_STATS_CRON_OFFSET:-0}"
  case "$act" in install|remove|check) ;; *) do_log "FATAL BOX_STATS_CRON_ACTION must be install, remove or check, got: '$act'"; return 1 ;; esac
  case "${BOX_STATS_CRON_ENV:-prd}" in dev|prd) ;; *) do_log "FATAL BOX_STATS_CRON_ENV must be dev or prd (or unset), got: '$BOX_STATS_CRON_ENV'"; return 1 ;; esac
  [[ "$every" =~ ^[0-9]+$ ]] && (( every >= 1 && every <= 59 )) || { do_log "FATAL BOX_STATS_CRON_EVERY must be 1..59 minutes, got: '$every'"; return 1; }
  [[ "$off" =~ ^[0-9]+$ ]] && (( off < every )) || { do_log "FATAL BOX_STATS_CRON_OFFSET must be 0..$((every - 1)), got: '$off'"; return 1; }
  [[ "${DRY_RUN:-1}" == 0 || "${DRY_RUN:-1}" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  SPL_ORG_APP="${SPL_ORG_APP:-$(basename "$PROJ_PATH")}"; SPL_ORG_APP="${SPL_ORG_APP%-orc}"

  local tag src script logdir line ns sched pre="" envs="" label="box-stats" trunk="${DESK_CRON_TRUNK:-master}"
  tag="$SPL_ORG_APP:box-stats"
  spl_desk_cron_src || return 1
  src="$SPL_DESK_CRON_SRC"
  script="$src/$SPL_ORG_APP-orc/src/bash/scripts/box-stats-cron.sh"
  logdir="${BOX_STATS_CRON_LOG_DIR:-}"
  if [[ -z "$logdir" ]]; then
    declare -F spl_var_app_subdir >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-run-paths.func.sh"
    spl_var_app_subdir logdir box-stats || { do_log "FATAL cannot derive the box-stats cron log dir (no tree for spl_run_paths): set BOX_STATS_CRON_LOG_DIR"; return 1; }
  fi
  if [[ "${BOX_STATS_CRON_ENV:-prd}" == dev ]]; then
    tag+="-dev" label+="-dev" logdir+="/dev"
    envs="LANE_ENV=dev BOX_STATS_CPU_STATE=$logdir/cpu-state.json "
  fi
  [[ "$trunk" =~ ^[A-Za-z0-9._/-]+$ ]] || { do_log "FATAL DESK_CRON_TRUNK is not a branch name: '$trunk'"; return 1; }
  if (( off == 0 )); then sched="*/$every"; else sched="$off-59/$every"; fi
  [[ "$SPL_DESK_CRON_SELF_UPDATE" == 1 ]] &&
    pre="$(spl_desk_cron_update_pre "$src" "$trunk")"
  ns="$(spl_cron_no_stack_pre "$src/$SPL_ORG_APP-orc" "$logdir/cron.lock")" || return 1
  line="$(printf '%s * * * * %s%s%s%s >> %s/cron.out 2>&1 # %s' "$sched" "$pre" "$envs" "$ns" "$script" "$logdir" "$tag")"
  _spl_simple_cron_apply "$act" "$tag" "$src" "$trunk" "$script" "$logdir" "$line" \
    "$label" "posts a sample every ${every}m as the box user" \
    ": the hub gets no regular samples of this box"
}

# _spl_simple_cron_apply <act> <tag> <src> <trunk> <script> <logdir> <line>
#   <label> <ok_msg> [miss_why] [noun] -> run check, dry-run, remove, or
#   install for a single-line tagged crontab action. noun defaults to " cron"
#   when unset; pass "" when <label> already names the job without "cron".
_spl_simple_cron_apply() {
  local act="$1" tag="$2" src="$3" trunk="$4" script="$5" logdir="$6" line="$7"
  local label="$8" ok_msg="$9" miss_why="${10:-}" noun="${11- cron}" current
  local subj="${label}${noun}"
  current="$(spl_desk_cron_line "$tag")"

  if [[ "$act" == check ]]; then
    if [[ -z "$current" ]]; then
      do_log "FAIL the $subj is NOT installed (no line tagged $tag)$miss_why"
      return 1
    fi
    spl_desk_cron_say "$current"
    local ran; ran="$(spl_desk_cron_script "$current")"
    [[ -n "$ran" && -x "$ran" ]] ||
      { do_log "FAIL the line names a script that is gone or not executable: ${ran:-<none>}"; return 1; }
    [[ "$current" == "$line" ]] || do_log "INFO installed with other settings than this call would write - working"
    do_log "OK the $subj is installed and its script is executable"
    return 0
  fi

  if [[ "${DRY_RUN:-1}" == 1 ]]; then
    spl_desk_cron_diff "$tag" "$([[ "$act" == install ]] && printf '%s' "$line")" || return 1
    [[ "$act" == install ]] && spl_desk_cron_checkout_dry "$src" "$trunk"
    do_log "OK DRY_RUN nothing was touched. Re-run with DRY_RUN=0."
    return 0
  fi
  if [[ "$act" == remove ]]; then
    spl_desk_cron_write "$tag" "" || return 1
    do_log "OK the $subj is out of the crontab"
    return 0
  fi
  spl_desk_cron_checkout "$src" "$trunk" || return 1
  [[ -x "$script" ]] || { do_log "FATAL $script is missing or not executable in $src (is it on trunk yet?)"; return 1; }
  mkdir -p "$logdir" 2>/dev/null || { do_log "FATAL cannot create $logdir"; return 1; }
  spl_desk_cron_write "$tag" "$line" || return 1
  current="$(spl_desk_cron_line "$tag")"
  [[ "$current" == "$line" ]] || { do_log "FATAL the crontab does not read back what was written. Got: ${current:-<nothing>}"; return 1; }
  do_log "OK the $subj $ok_msg:"
  spl_desk_cron_say "$line"
}
