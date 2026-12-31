#!/bin/bash
#------------------------------------------------------------------------------
# @description Install (or check, or remove) the box disk guard's one line in the
# @description box user's crontab, tagged `# <org>-<app>:disk-growth` at its end,
# @description so no other job is touched: this module's do_box_disk_inventory
# @description once a day in the UTC hour 03, whatever the box's zone: cron has
# @description no zone of its own, so the line ticks hourly and
# @description cron-zone-gate.sh starts the job at 23 3 * * * UTC only (spec 207
# @description rule 5, SPL-8009); the cron check reads the gate's schedule. It
# @description appends the growth record.
# @description The box-disk-sweep and disk-headroom lines are not this action's:
# @description each has its one installer in csi-spl-orc,
# @description do_box_disk_sweep_install_cron and
# @description do_check_disk_headroom_install_cron (SPL-10246).
# @description Idempotent: the tagged line is replaced in place, a missing one is
# @description appended. --check prints installed / missing / differs and exits 1
# @description unless it is installed. Dry run unless DRY_RUN=0.
# @description A crontab that cannot be read stops install, check, remove and the
# @description dry run (FATAL, nothing written); a user with none yet goes on.
# @arg --check DISK_GUARD_CHECK
# @param DISK_GUARD_ACTION (optional) - install (default) | check | remove
# @param DISK_GUARD_SRC (optional) - the main checkout, default spl_main_checkout (spl_run_paths)
# @param DISK_GUARD_DESK_SRC (optional) - the self-updating checkout, default <src>-desk-cron
# @param DISK_GUARD_VAR (optional) - the state dir, default SPL_VAR_APP_DIR (<var>/<org>/<org>-<app>, spl_run_paths)
# @param DISK_GUARD_CRONTAB (optional) - the crontab binary (tests), default crontab
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_box_disk_guard_install --check
# @example ./run -a do_box_disk_guard_install
# @example DRY_RUN=0 ./run -a do_box_disk_guard_install
# @example DISK_GUARD_ACTION=remove DRY_RUN=0 ./run -a do_box_disk_guard_install
#------------------------------------------------------------------------------
declare -F spl_cron_lines_fit >/dev/null || {
  _dg_utl="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
  source "${_dg_utl%-utl}-orc/lib/bash/funcs/spl-desk-cron-lock.func.sh"
  unset _dg_utl
}
declare -F spl_run_paths >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc/lib/bash/funcs/spl-run-paths.func.sh"

# disk_guard_compare <crontab> - prints installed / missing / differs per line;
# reads the caller's want and tags, sets its bad
disk_guard_compare() {
  local cur="$1" have i t
  bad=0
  for i in "${!want[@]}"; do
    t="${tags[$i]}"
    have="$(grep -F -- " # $t" <<<"$cur" | grep -E -- " # ${t//./\\.}\$" | head -n 1 || true)"
    if [[ -z "$have" ]]; then
      echo "missing   $t"; bad=$((bad + 1))
    elif [[ "$have" == "${want[$i]}" ]]; then
      echo "installed $t"
    else
      echo "differs   $t"; echo "  have: $have"; echo "  want: ${want[$i]}"; bad=$((bad + 1))
    fi
  done
  return 0
}

# disk_guard_next <crontab> <act> - tagged lines replaced in place, missing ones
# appended; reads the caller's want and tags, sets its next
disk_guard_next() {
  local cur="$1" act="$2" seen=() line i
  next=""
  while IFS= read -r line || [[ -n "$line" ]]; do
    for i in "${!tags[@]}"; do
      if [[ "$line" == *" # ${tags[$i]}" ]]; then
        [[ "$act" == install && -z "${seen[$i]:-}" ]] && next+="${want[$i]}"$'\n'
        seen[$i]=1; continue 2
      fi
    done
    next+="$line"$'\n'
  done <<<"$cur"
  [[ -z "$cur" ]] && next=""
  if [[ "$act" == install ]]; then
    for i in "${!want[@]}"; do [[ -n "${seen[$i]:-}" ]] || next+="${want[$i]}"$'\n'; done
  fi
  return 0
}

# disk_guard_read <crontab cmd> - one `-l`; sets the caller's cur, or its why and
# rc 1: a failed read is not an empty crontab, only exit 1 with "no crontab for
# <user>" is (the same rule as do_box_disk_sweep_install_cron, SPL-10245)
disk_guard_read() {
  local errf err rc=0
  errf="$(mktemp)" || { why="cannot make a temp file"; return 1; }
  cur="$("$1" -l 2>"$errf")" || rc=$?
  err="$(<"$errf")"; rm -f "$errf"
  [[ "$rc" == 0 ]] && return 0
  [[ "$rc" == 1 && -z "$cur" && "$err" =~ ^(crontab:\ )?no\ crontab\ for\ [^[:space:]]+$ ]] && return 0
  why="exit $rc: ${err//$'\n'/ }"
  return 1
}

do_box_disk_guard_install() {
  local cron="${DISK_GUARD_CRONTAB:-crontab}" act="${DISK_GUARD_ACTION:-install}"
  [[ "${DISK_GUARD_CHECK:-}" == true ]] && act=check
  case "$act" in install|check|remove) ;; *) do_log "FATAL DISK_GUARD_ACTION must be install, check or remove, got: '$act'"; return 1 ;; esac
  [[ "${DRY_RUN:-1}" == 0 || "${DRY_RUN:-1}" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  command -v "$cron" >/dev/null 2>&1 || { do_log "FATAL $cron is not on PATH"; return 1; }

  local app org src desk var
  app="$(basename "$PROJ_PATH")"; app="${app%-utl}"; org="${app%%-*}"
  src="${DISK_GUARD_SRC:-}"; [[ -n "$src" ]] || src="$(spl_main_checkout)" || { do_log "FATAL cannot derive the main checkout (spl_main_checkout): set DISK_GUARD_SRC"; return 1; }
  desk="${DISK_GUARD_DESK_SRC:-$src-desk-cron}"
  var="${DISK_GUARD_VAR:-}"; [[ -n "$var" ]] || { spl_run_paths && var="${SPL_VAR_APP_DIR:-}"; }
  [[ -n "$var" ]] || { do_log "FATAL cannot derive the var dir (spl_run_paths): set DISK_GUARD_VAR"; return 1; }

  local cur why tags=("$app:disk-growth") want gate="$desk/$app-orc/src/bash/scripts/cron-zone-gate.sh"
  want=("23 * * * * cd $desk/$app-utl && DRY_RUN=0 $gate UTC '23 3 * * *' ./run -a do_box_disk_inventory >> $var/box-disk-sweep/growth.cron.out 2>&1 # ${tags[0]}")
  disk_guard_read "$cron" || { do_log "FATAL cannot read the crontab ($why) - nothing changed"; return 1; }

  local bad
  disk_guard_compare "$cur"
  if [[ "$act" == check ]]; then
    (( bad == 0 )) && { do_log "OK the disk guard is installed: ${#want[@]} of ${#want[@]} lines"; return 0; }
    do_log "FAIL the disk guard is not fully installed: $bad of ${#want[@]} lines missing or different"
    return 1
  fi

  local next
  disk_guard_next "$cur" "$act"

  if [[ "$next" == "$cur"$'\n' || ( -z "$cur" && -z "$next" ) ]]; then
    do_log "OK nothing to change: the crontab already reads as wanted ($act)"
    return 0
  fi
  spl_cron_lines_fit <(printf '%s' "$next") || return 1
  if [[ "${DRY_RUN:-1}" == 1 ]]; then
    diff <(printf '%s\n' "$cur") <(printf '%s' "$next") || true
    do_log "OK DRY_RUN nothing was touched. Re-run with DRY_RUN=0."
    return 0
  fi
  if [[ "$act" == install ]]; then
    [[ -x "$desk/$app-utl/run" ]] || { do_log "FATAL $desk/$app-utl/run is missing: is the desk checkout ($desk) there?"; return 1; }
    [[ -x "$gate" ]] || { do_log "FATAL $gate is missing or not executable: the disk-growth line runs through it"; return 1; }
    mkdir -p "$var/box-disk-sweep" 2>/dev/null || { do_log "FATAL cannot create the log dir under $var"; return 1; }
  fi
  printf '%s' "$next" | "$cron" - || { do_log "FATAL $cron refused the new crontab"; return 1; }
  disk_guard_read "$cron" || { do_log "FATAL the new crontab is written, but it cannot be read back ($why)"; return 1; }
  if [[ "$act" == install ]]; then
    disk_guard_compare "$cur" >/dev/null
    (( bad == 0 )) || { do_log "FATAL the crontab does not read back the disk-growth line"; return 1; }
    do_log "OK the disk guard is installed"
  else
    do_log "OK the disk guard line is out of the crontab"
  fi
}
