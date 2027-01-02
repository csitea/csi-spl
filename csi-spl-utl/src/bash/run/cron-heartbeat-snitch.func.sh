#!/usr/bin/env bash
# cron-heartbeat-snitch.func.sh — dead-man's snitch for the box's tagged cron
# jobs. Strictly report and alert only: it never edits a crontab and never
# starts, kills or restarts anything.
#
# Part of Reliability Round Row 11 (feat(rel-11-cron-heartbeat-snitch)).
# Tracked by SPL-2665 (Refs: SPL-2364).
#
# Two parts in this one file:
# - The beat (the shared wrapper a cron line calls): run directly, not
#   sourced, it writes `<heartbeat dir>/<tag>` when the job ends:
#     bash cron-heartbeat-snitch.func.sh --wrap <tag> -- <command> [args...]
#       runs the command, writes the beat with its exit code, exits with it.
#     bash cron-heartbeat-snitch.func.sh --beat <tag> [rc]
#       writes the beat only, for a line that ends in `; ...--beat <tag> $?`.
#   A beat is written on success and on failure: it proves the job ran.
#   It also records how long the box had been suspended so far (susp=, the
#   CLOCK_BOOTTIME - CLOCK_MONOTONIC gap) and the boot id (boot=).
# - The check, `do_cron_heartbeat_snitch`: reads the crontab (`crontab -l`),
#   takes every active line tagged `# csi-spl:<tag>`, derives the longest gap
#   between two runs from its schedule, and compares the age of its beat with
#   that gap + grace. Per line:
#     OK         beat age <= period + grace
#     SILENT     beat age >  period + grace (alerted)
#     SHED       beat age >  period + grace, but the line runs through
#                cron-no-stack.sh and its job is listed in the CPU guard's
#                shed file (cpu-guard-cron.sh writes it, cron-no-stack.sh
#                reads it, nobody edits a crontab): the job did not run
#                because it was shed (SPL-8474). Not alerted; the line names
#                the shed file and since when (its header's at=). A job shed
#                longer than the file's max_shed_s still runs once
#                (SHED-OVERDUE), so past max_shed_s + period + grace it is
#                SILENT again.
#   The time the box was suspended since the beat (the lid closed, a sleep)
#   is taken off the age first: cron fires nothing while the box sleeps, so
#   that gap is no silence (SPL-6928). It is the rise of the BOOTTIME -
#   MONOTONIC gap since the beat (BOOTTIME runs on in suspend, MONOTONIC
#   stops), only when the beat carries it and the boot id is the same; a
#   reboot or an old beat without it is judged on the plain age.
#     LOG-OK     no beat yet; the line's `>> <log>` is fresh (weak evidence)
#     LOG-STALE  no beat yet; the log is old. Not alerted: a job that logs only
#                on output (gc) has an old log while it runs fine.
#     NO-DATA    no beat and no readable log
#     BOOT       @reboot, not periodic, not checked
#     UNSCHED    a schedule this check cannot read (names, L, W, #)
#   It also checks the cron daemon is alive: the pid in /run/crond.pid names
#   a live cron process (pgrep -x cron|crond when there is no pidfile).
#
# Alert: with DRY_RUN=0, one spool note to the orchestrator per NEW silent
# set (daemon down or SILENT tags); the same set is not sent again until it
# changes or clears.
#
#   It also checks csi-spl-orc/cnf/box-crons/box-crons.manifest (SPL-7068):
#   every manifest row must have an active `# csi-spl:box-cron:<name>` line in
#   the running user's or desk user's crontab; a missing row is MISSING (alerted).
#   A row with `roles` (7th field, SPL-7525) that names none of this box's
#   BOX_CRONS_ROLES is not this box's: missing, it is SKIPPED (reason=roles),
#   never MISSING. A row whose job acts only where a run-time rule holds
#   (_chs_acts_here, SPL-8474: land-train on the fresh dispatch lease
#   holder's box, agy-cred-sync and grok-cred-sync where box.env names
#   SPOOL_LOGIN_PEERS) is,
#   missing elsewhere, SKIPPED (reason=acts:...), never MISSING.
#   A row whose line is paused by hand, `#PAUSED-<who>-<when> <line>` (leading
#   blanks allowed, SPL-8471), is PAUSED (prefix=...), never MISSING: no alert
#   and no install advice. An active line of the same tag still counts.
#
# Exit: 0 nothing silent/missing, 1 a SILENT/MISSING line or no cron daemon, 2 no crontab.
#
# Environment variables:
#   DRY_RUN: 1 (default) logs the plan only; 0 sends the note and keeps the stamp.
#   CRON_HB_CRONTAB_FILE: read this file instead of `crontab -l`.
#   CRON_HB_DESK_CRONTAB_FILE: read this file as the desk user's crontab (tests).
#   CRON_HB_MANIFEST: box-crons.manifest path to verify (default: the repo's
#     csi-spl-orc/cnf/box-crons/box-crons.manifest when CRON_HB_CRONTAB_FILE is
#     unset; "none" disables the manifest check).
#   CRON_HB_MANIFEST_SKIP: comma/space-separated manifest row names intentionally
#     not installed on this box (beats BOX_CRONS_SKIP; default BOX_CRONS_SKIP
#     from env or ${SPOOL_LIVE_ROOT:-$SPOOL_ROOT}/box.env via spl_box_key).
#   CRON_HB_BOX_ROLES: comma/space-separated roles of this box (beats
#     BOX_CRONS_ROLES; default BOX_CRONS_ROLES from env or box.env, as the skip).
#   CRON_HB_SHED_FILE: the CPU guard's shed file (default
#     CRON_NO_STACK_SHED_FILE, else $SPOOL_ROOT/.cpu-guard/shed, as cron-no-stack.sh).
#   CRON_HB_LEASE_DIR: the dispatch lease dir for land-train's rule (default
#     $SPOOL_ROOT/dispatch); LEASE_STALE (180) and LEASE_MACHINE as the lease.
#   CRON_HB_STATE_DIR: state dir (default $SPL_STATE_DIR or ~/.local/state/csi-spl).
#   CRON_HB_DIR: beat dir (default $CRON_HB_STATE_DIR/heartbeat).
#   CRON_HB_GRACE_MIN_S: smallest grace in seconds (default 300, so a 1 min job
#     is SILENT after 6 min).
#   CRON_HB_GRACE_PCT: grace as a percentage of the period, when larger
#     (default 25: hourly 15 min, daily 6 h).
#   CRON_HB_PERIOD_OVERRIDES: "tag=seconds ..." for a line whose command gates
#     itself (an hourly line that acts weekly).
#   CRON_HB_DAEMON_CHECK: 1 (default) checks the cron daemon; 0 skips it.
#   CRON_HB_PIDFILE: cron's pidfile (default /run/crond.pid).
#   CRON_HB_PROC_DIR: proc root (default /proc).
#   CRON_HB_PGREP_BIN: pgrep binary, used only without a pidfile (default pgrep).
#   CRON_HB_NOW: current epoch override (tests).
#   CRON_HB_SUSPENDED_S: seconds suspended since boot, override (tests); default
#     the CLOCK_BOOTTIME - CLOCK_MONOTONIC gap read by CRON_HB_PYTHON_BIN.
#   CRON_HB_BOOT_ID: boot id override (tests; default /proc/sys/kernel/random/boot_id).
#   CRON_HB_PYTHON_BIN: reads the two clocks (default python3; missing = no discount).
#   CRON_HB_STAMP_FILE: last alerted set (default $state_dir/cron-heartbeat-snitch.stamp).
#   CRON_HB_ALERT_TO: spool recipient (default "orchestrator").
#   CRON_HB_ALERT_FROM: spool sender (default $SPOOL_AGENT_ID or cron-heartbeat-snitch@<box>).
#   CRON_HB_ALERT_TASK: spool task id (default "cron-heartbeat-snitch").
#   CRON_HB_ALERT_SEND_BIN: spool-send.sh or a compatible tool.
#
#------------------------------------------------------------------------------
# @description Dead-man's snitch for the box's tagged cron jobs: report and alert only.
# @example ./run -a do_cron_heartbeat_snitch
# @example DRY_RUN=0 ./run -a do_cron_heartbeat_snitch
#------------------------------------------------------------------------------
type do_log &>/dev/null || do_log() { echo "$*"; }

# spl_box_name: the box name from the config, never the hostname (SPL-4201)
declare -F spl_box_name >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc/lib/bash/funcs/spl-desk-box.func.sh"

# _chs_hb_dir: the beat dir, the same for the wrapper and the check.
_chs_hb_dir() {
  local state_dir="${CRON_HB_STATE_DIR:-${SPL_STATE_DIR:-$HOME/.local/state/csi-spl}}"
  printf '%s' "${CRON_HB_DIR:-$state_dir/heartbeat}"
}

# _chs_clock: set _CHS_SUSP to the whole seconds this box has been suspended
# since boot (CLOCK_BOOTTIME - CLOCK_MONOTONIC) and _CHS_BOOT to the boot id;
# each is empty when it cannot be read. Bash has no CLOCK_MONOTONIC (and
# /proc/timer_list is root-only), so one python call reads both clocks.
_chs_clock() {
  _CHS_BOOT="${CRON_HB_BOOT_ID:-}"
  [[ -n "$_CHS_BOOT" ]] || read -r _CHS_BOOT 2>/dev/null < /proc/sys/kernel/random/boot_id || _CHS_BOOT=""
  [[ "$_CHS_BOOT" =~ ^[A-Za-z0-9-]+$ ]] || _CHS_BOOT=""
  _CHS_SUSP="${CRON_HB_SUSPENDED_S:-}"
  [[ -n "$_CHS_SUSP" ]] || _CHS_SUSP="$("${CRON_HB_PYTHON_BIN:-python3}" -c 'import time; print(int(time.clock_gettime(time.CLOCK_BOOTTIME) - time.clock_gettime(time.CLOCK_MONOTONIC)))' 2>/dev/null)"
  [[ "$_CHS_SUSP" =~ ^[0-9]+$ ]] || _CHS_SUSP=""
  _CHS_CLOCK_READ=1
}

# _chs_beat <tag> [rc]: write the beat file for a tag ('/' becomes '_'), with
# the suspend gap and boot id when both can be read.
_chs_beat() {
  local tag="$1" rc="${2:-0}" dir extra=""
  [[ -n "$tag" ]] || return 2
  dir="$(_chs_hb_dir)"
  mkdir -p "$dir" || return 2
  _chs_clock
  [[ -n "$_CHS_SUSP" && -n "$_CHS_BOOT" ]] && extra=" susp=$_CHS_SUSP boot=$_CHS_BOOT"
  printf 'ts=%s rc=%s%s\n' "${EPOCHSECONDS:-$(date +%s)}" "$rc" "$extra" > "$dir/${tag//\//_}"
}

# _chs_slept <beat line>: set _CHS_SLEPT to the seconds the box was suspended
# since that beat, or empty when the beat has no record or the box rebooted.
# The clocks are read once per check, and only for a beat over its limit.
_chs_slept() {
  local re='susp=([0-9]+) boot=([^[:space:]]+)' bsusp bboot
  _CHS_SLEPT=""
  [[ "$1" =~ $re ]] || return 0
  bsusp="${BASH_REMATCH[1]}" bboot="${BASH_REMATCH[2]}"
  [[ -n "${_CHS_CLOCK_READ:-}" ]] || _chs_clock
  [[ -n "$_CHS_SUSP" && "$_CHS_BOOT" == "$bboot" ]] || return 0
  (( _CHS_SUSP > bsusp )) && _CHS_SLEPT=$((_CHS_SUSP - bsusp))
  return 0
}

# _chs_shed_read: read the CPU guard's shed file, the switch cron-no-stack.sh
# reads, once per check and only for a line over its limit (SPL-8474).
# _CHS_SHED maps each job name it lists to 1 (a whole line, as cron-no-stack.sh
# compares it); _CHS_SHED_SINCE is its header's at= (else the file's mtime),
# _CHS_SHED_MAX its header's max_shed_s= (default 3600, as cron-no-stack.sh).
# No file: an empty map, nothing is shed.
_chs_shed_read() {
  local l at_re='^#.*[[:space:]]at=([^[:space:]]+)' max_re='^#.*[[:space:]]max_shed_s=([0-9]{1,7})([[:space:]]|$)' mt
  declare -gA _CHS_SHED=()
  _CHS_SHED_FILE="${CRON_HB_SHED_FILE:-${CRON_NO_STACK_SHED_FILE:-${SPOOL_ROOT:-/var/spool-hub}/.cpu-guard/shed}}"
  _CHS_SHED_SINCE="" _CHS_SHED_MAX=3600 _CHS_SHED_READ=1
  [[ -f "$_CHS_SHED_FILE" && -r "$_CHS_SHED_FILE" ]] || return 0
  while IFS= read -r l || [[ -n "$l" ]]; do
    if [[ "$l" == '#'* ]]; then
      [[ "$l" =~ $at_re ]] && _CHS_SHED_SINCE="${BASH_REMATCH[1]}"
      [[ "$l" =~ $max_re ]] && _CHS_SHED_MAX=$((10#${BASH_REMATCH[1]}))
    elif [[ -n "$l" ]]; then
      _CHS_SHED[$l]=1
    fi
  done < "$_CHS_SHED_FILE"
  if [[ -z "$_CHS_SHED_SINCE" ]] && mt="$(stat -c %Y -- "$_CHS_SHED_FILE" 2>/dev/null)"; then
    _CHS_SHED_SINCE="$(date -u -d "@$mt" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)"
  fi
  return 0
}

# _chs_shed <job> <age s> <limit s>: true when the line's job is shed now, so
# its silence is the guard's and not the job's. A job shed longer than
# max_shed_s still runs once (cron-no-stack.sh, SHED-OVERDUE): past
# max_shed_s + its limit it is silent again (max_shed_s 0: no maximum).
_chs_shed() {
  [[ -n "$1" ]] || return 1
  [[ -n "${_CHS_SHED_READ:-}" ]] || _chs_shed_read
  [[ -n "${_CHS_SHED[$1]:-}" ]] || return 1
  (( _CHS_SHED_MAX == 0 || $2 <= _CHS_SHED_MAX + $3 ))
}

# _chs_expand <field> <min> <max>: set _CHS_SET to the sorted values of one
# cron field (*, a, a-b, */n, a-b/n, lists). Returns 1 when it cannot read it.
_chs_expand() {
  local field="$1" min="$2" max="$3" part range step lo hi v rest
  local -a seen=()
  if [[ "$field" == "*" ]]; then
    case "$min-$max" in
      0-59) _CHS_SET=({0..59}) ;;
      0-23) _CHS_SET=({0..23}) ;;
      *) _CHS_SET=({0..7}) ;;
    esac
    return 0
  fi
  _CHS_SET=()
  # split on commas by hand: word splitting would glob a `*`
  rest="$field,"
  while [[ -n "$rest" ]]; do
    part="${rest%%,*}" rest="${rest#*,}"
    range="${part%%/*}" step=1
    [[ "$part" == */* ]] && step="${part#*/}"
    [[ "$step" =~ ^[0-9]+$ && "$step" -gt 0 ]] || return 1
    if [[ "$range" == "*" ]]; then
      lo=$min hi=$max
    elif [[ "$range" =~ ^([0-9]+)-([0-9]+)$ ]]; then
      lo=$((10#${BASH_REMATCH[1]})) hi=$((10#${BASH_REMATCH[2]}))
    elif [[ "$range" =~ ^[0-9]+$ ]]; then
      lo=$((10#$range)) hi=$lo
      [[ "$part" == */* ]] && hi=$max
    else
      return 1
    fi
    (( lo >= min && hi <= max && lo <= hi )) || return 1
    for ((v = lo; v <= hi; v += step)); do seen[v]=1; done
  done
  # an indexed array lists its indices in ascending order
  _CHS_SET=("${!seen[@]}")
  (( ${#_CHS_SET[@]} ))
}

# _chs_maxgap <cycle> <sorted values...>: the longest cyclic gap between two
# consecutive values; one value gives the whole cycle.
_chs_maxgap() {
  local cycle="$1" first prev v gap max=0
  shift
  first="$1" prev="$1"
  shift
  for v in "$@"; do
    gap=$((v - prev)); (( gap > max )) && max=$gap
    prev=$v
  done
  gap=$((cycle - prev + first)); (( gap > max )) && max=$gap
  _CHS_GAP=$max
}

# _chs_period <m> <h> <dom> <mon> <dow>: set _CHS_PERIOD to the longest gap
# in seconds between two runs of a five-field schedule, or empty when it
# cannot be read. A day-of-month or month restriction is rounded up to 31 or
# 366 days: an upper bound only slows detection, it never raises a false
# SILENT.
_chs_period() {
  local m="$1" h="$2" dom="$3" mon="$4" dow="$5" mins hours x y key="$*"
  # a crontab repeats a few schedules many times: work each out once
  if [[ -n "${_CHS_PCACHE[$key]+x}" ]]; then
    _CHS_PERIOD="${_CHS_PCACHE[$key]}"
    return 0
  fi
  _chs_period_calc "$@"
  _CHS_PCACHE[$key]="$_CHS_PERIOD"
}

_chs_period_calc() {
  local m="$1" h="$2" dom="$3" mon="$4" dow="$5" mins hours x y
  _CHS_PERIOD=""
  _chs_expand "$m" 0 59 || return 0
  mins=("${_CHS_SET[@]}")
  _chs_expand "$h" 0 23 || return 0
  hours=("${_CHS_SET[@]}")
  if [[ "$dom" == "*" && "$mon" == "*" && "$dow" == "*" ]]; then
    if [[ "$m" == "*" && "$h" == "*" ]]; then
      _CHS_GAP=1
    elif (( ${#hours[@]} == 24 )); then
      _chs_maxgap 60 "${mins[@]}"
    else
      local day=()
      for x in "${hours[@]}"; do for y in "${mins[@]}"; do day+=($((x * 60 + y))); done; done
      _chs_maxgap 1440 "${day[@]}"
    fi
    _CHS_PERIOD=$((_CHS_GAP * 60))
  elif [[ "$dom" == "*" && "$mon" == "*" ]]; then
    _chs_expand "$dow" 0 7 || return 0
    local -a dset=()
    local d
    for d in "${_CHS_SET[@]}"; do dset[d % 7]=1; done
    _chs_maxgap 7 "${!dset[@]}"
    _CHS_PERIOD=$((_CHS_GAP * 86400))
  elif [[ "$mon" == "*" ]]; then
    _CHS_PERIOD=$((31 * 86400))
  else
    _CHS_PERIOD=$((366 * 86400))
  fi
}

# _chs_log_path <command>: set _CHS_LOG to the last absolute `>> path` /
# `> path` target without a variable in it, or empty.
_chs_log_path() {
  local rest="$1"
  local re=">>?[[:space:]]*'?(/[^'[:space:];&|]+)"
  _CHS_LOG=""
  while [[ "$rest" =~ $re ]]; do
    _CHS_LOG="${BASH_REMATCH[1]}"
    rest="${rest#*"${BASH_REMATCH[0]}"}"
  done
  [[ "$_CHS_LOG" == *'$'* ]] && _CHS_LOG=""
  return 0
}

# _chs_send <from> <to> <task> <body>: one spool note; 0 when delivered.
_chs_send() {
  # shellcheck source=reboot-required-check.func.sh
  declare -F _utl_send_spool_note >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/reboot-required-check.func.sh" || return 1
  _utl_send_spool_note "$1" "$2" "$3" "$4" "${CRON_HB_ALERT_SEND_BIN:-}" "the cron alert"
}

# _chs_fmt_age <seconds>: set _CHS_AGE to 42s, 7m, 3h or 2d.
_chs_fmt_age() {
  local s="$1"
  if (( s < 120 )); then _CHS_AGE="${s}s"
  elif (( s < 7200 )); then _CHS_AGE="$((s / 60))m"
  elif (( s < 172800 )); then _CHS_AGE="$((s / 3600))h"
  else _CHS_AGE="$((s / 86400))d"; fi
}

# _chs_job <command>: set _CHS_JOB to the job name cron-no-stack.sh checks
# against the CPU guard's shed file (the basename of the command it runs, or of
# the script after a bash / sh), or empty when the line does not run through
# cron-no-stack.sh (such a line is never shed).
_chs_job() {
  local q="'?" w="([^'[:space:]]+)"
  local re="cron-no-stack\.sh[[:space:]]+[^[:space:]]+[[:space:]]+$q$w$q([[:space:]]+$q$w$q)?"
  _CHS_JOB=""
  [[ "$1" =~ $re ]] || return 0
  _CHS_JOB="${BASH_REMATCH[1]##*/}"
  case "$_CHS_JOB" in bash | sh) _CHS_JOB="${BASH_REMATCH[3]:-}"; _CHS_JOB="${_CHS_JOB##*/}" ;; esac
  return 0
}

# _chs_read_lines <crontab text>: fill _CHS_TAGS, _CHS_SCHEDS, _CHS_PERIODS,
# _CHS_LOGS and _CHS_JOBS from the active lines tagged `# csi-spl:<tag>`.
_chs_read_lines() {
  local tab="$1" line tag sched cmd f1 f2 f3 f4 f5 period ov
  local tag_re='#[[:space:]]*csi-spl:([^[:space:]]+)[[:space:]]*$'
  local f='([^[:space:]]+)[[:space:]]+'
  local five_re="^[[:space:]]*$f$f$f$f$f(.*)$" at_re="^[[:space:]]*(@[^[:space:]]+)[[:space:]]+(.*)$"
  local gate_re="cron-zone-gate\.sh [^ ]+ '([^']+)' "
  local -A overrides=()
  for ov in ${CRON_HB_PERIOD_OVERRIDES:-}; do overrides[${ov%%=*}]="${ov#*=}"; done
  _CHS_TAGS=() _CHS_SCHEDS=() _CHS_PERIODS=() _CHS_LOGS=() _CHS_JOBS=()
  declare -gA _CHS_PCACHE=()
  while IFS= read -r line; do
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    [[ "$line" =~ $tag_re ]] || continue
    tag="${BASH_REMATCH[1]}"
    period="" cmd=""
    if [[ "$line" =~ $at_re ]]; then
      f1="${BASH_REMATCH[1]}" cmd="${BASH_REMATCH[2]}"
    elif [[ "$line" =~ $five_re ]]; then
      f1="${BASH_REMATCH[1]}" f2="${BASH_REMATCH[2]}" f3="${BASH_REMATCH[3]}"
      f4="${BASH_REMATCH[4]}" f5="${BASH_REMATCH[5]}" cmd="${BASH_REMATCH[6]}"
    else
      continue
    fi
    # an hourly tick through cron-zone-gate.sh runs at the gate's schedule
    [[ "$cmd" =~ $gate_re ]] && read -r f1 f2 f3 f4 f5 <<<"${BASH_REMATCH[1]}"
    case "$f1" in
      @reboot) period=boot ;;
      @hourly) period=3600 ;;
      @daily|@midnight) period=86400 ;;
      @weekly) period=604800 ;;
      @monthly) period=$((31 * 86400)) ;;
      @yearly|@annually) period=$((366 * 86400)) ;;
    esac
    if [[ "$f1" == @* ]]; then
      sched="$f1"
    else
      sched="$f1 $f2 $f3 $f4 $f5"
      _chs_period "$f1" "$f2" "$f3" "$f4" "$f5"
      period="$_CHS_PERIOD"
    fi
    [[ -n "${overrides[$tag]:-}" ]] && period="${overrides[$tag]}"
    _chs_log_path "$cmd"
    _chs_job "$cmd"
    _CHS_TAGS+=("$tag") _CHS_SCHEDS+=("$sched") _CHS_PERIODS+=("$period") _CHS_LOGS+=("$_CHS_LOG") _CHS_JOBS+=("$_CHS_JOB")
  done <<< "$tab"
}

# The four steps of do_cron_heartbeat_snitch below share its state by bash's
# dynamic scope: the action declares the `local`s (hb_dir, now, mtime,
# daemon, count, silent, ...) and calls each helper plainly, never inside
# $(...), so the helper reads and fills the caller's variables.

# _chs_mtimes: fill the caller's `mtime` map with every beat and log mtime
# of the _CHS_* lines, in one stat call.
_chs_mtimes() {
  local paths=() i p mt
  for i in "${!_CHS_TAGS[@]}"; do
    p="$hb_dir/${_CHS_TAGS[$i]//\//_}"
    [[ -f "$p" ]] && paths+=("$p")
    [[ -n "${_CHS_LOGS[$i]}" && -f "${_CHS_LOGS[$i]}" ]] && paths+=("${_CHS_LOGS[$i]}")
  done
  if (( ${#paths[@]} )); then
    while read -r mt p; do mtime[$p]=$mt; done < <(stat -c '%Y %n' -- "${paths[@]}" 2>/dev/null)
  fi
  return 0
}

# _chs_daemon: set the caller's `daemon` to up, down or unchecked. The
# pidfile and /proc, no process scan (pgrep reads every /proc entry, ~80 ms
# on a busy box); pgrep only without a pidfile.
_chs_daemon() {
  daemon=unchecked
  [[ "${CRON_HB_DAEMON_CHECK:-1}" == "1" ]] || return 0
  local pidfile="${CRON_HB_PIDFILE:-/run/crond.pid}" proc="${CRON_HB_PROC_DIR:-/proc}" pid="" comm=""
  daemon=down
  if [[ -r "$pidfile" ]]; then
    read -r pid < "$pidfile"
    [[ "$pid" =~ ^[0-9]+$ && -r "$proc/$pid/comm" ]] && read -r comm < "$proc/$pid/comm"
    [[ "$comm" == cron || "$comm" == crond ]] && daemon=up
  else
    local pg="${CRON_HB_PGREP_BIN:-pgrep}"
    { "$pg" -x cron || "$pg" -x crond; } >/dev/null 2>&1 && daemon=up
  fi
  return 0
}

# _chs_verdicts: print one verdict line per tagged line and fill the
# caller's `count` map and its `silent` / `silent_lines` arrays.
_chs_verdicts() {
  local i st tag period age grace src last rc hbf hbline limit log slept shed
  for i in "${!_CHS_TAGS[@]}"; do
    tag="${_CHS_TAGS[$i]}" period="${_CHS_PERIODS[$i]}" log="${_CHS_LOGS[$i]}"
    hbf="$hb_dir/${tag//\//_}"
    src="-" age="-" grace="-" rc="-" last="never" slept="" shed=""
    if [[ "$period" == "boot" ]]; then
      st=BOOT
    elif [[ -z "$period" ]]; then
      st=UNSCHED
    else
      grace=$((period * grace_pct / 100)); (( grace < grace_min )) && grace=$grace_min
      limit=$((period + grace))
      if [[ -n "${mtime[$hbf]:-}" ]]; then
        src=hb age=$((now - mtime[$hbf]))
        hbline=""
        read -r hbline < "$hbf" 2>/dev/null
        [[ "$hbline" =~ rc=([0-9]+) ]] && rc="${BASH_REMATCH[1]}"
        if (( age > limit )); then _chs_slept "$hbline"; slept="$_CHS_SLEPT"; fi
        if (( age - ${slept:-0} <= limit )); then
          st=OK
        elif _chs_shed "${_CHS_JOBS[$i]}" "$((age - ${slept:-0}))" "$limit"; then
          st=SHED shed=" shed=$_CHS_SHED_FILE since=${_CHS_SHED_SINCE:-?}"
        else
          st=SILENT
        fi
      elif [[ -n "$log" && -n "${mtime[$log]:-}" ]]; then
        src=log age=$((now - mtime[$log]))
        if (( age > limit )); then st=LOG-STALE; else st=LOG-OK; fi
      else
        st=NO-DATA
      fi
      if [[ "$age" != "-" ]]; then
        (( age < 0 )) && age=0
        _chs_fmt_age "$age"
        last="$_CHS_AGE ago" age="${age}s"
      fi
      period="${period}s" grace="${grace}s"
    fi
    count[$st]=$(( ${count[$st]:-0} + 1 ))
    printf '%-9s %-40s sched="%s" period=%s grace=%s source=%s age=%s rc=%s%s%s\n' \
      "$st" "$tag" "${_CHS_SCHEDS[$i]}" "$period" "$grace" "$src" "$age" "$rc" "${slept:+ suspended=${slept}s}" "$shed"
    if [[ "$st" == "SILENT" ]]; then
      silent+=("$tag")
      silent_lines+=("  - $tag: schedule \"${_CHS_SCHEDS[$i]}\", last beat $last${slept:+ (${slept}s of it suspended)}, limit $period + $grace")
    fi
  done
  return 0
}

# _chs_desk_tab: the desk user's crontab text (when CRON_HB_DESK_CRONTAB_FILE
# is set, or SPOOL_DESK_USER differs from us), else nothing.
_chs_desk_tab() {
  local dtab="" du="" benv="${SPOOL_ROOT:-/var/spool-hub}/box.env"
  if [[ -n "${CRON_HB_DESK_CRONTAB_FILE:-}" ]]; then
    [[ -r "$CRON_HB_DESK_CRONTAB_FILE" ]] && dtab="$(< "$CRON_HB_DESK_CRONTAB_FILE")"
  elif [[ -z "${CRON_HB_CRONTAB_FILE:-}" ]]; then
    du="${SPOOL_DESK_USER:-}"
    [[ -n "$du" || ! -r "$benv" ]] || du="$(sed -n 's/^SPOOL_DESK_USER=\([A-Za-z0-9._-]*\)$/\1/p' "$benv" | tail -1)"
    [[ -n "$du" && "$du" != "$(id -un)" ]] && dtab="$(sudo -n crontab -u "$du" -l 2>/dev/null || true)"
  fi
  printf '%s\n' "$dtab"
}

# _chs_active_tags <crontab text>: its active `# csi-spl:<tag>` names.
_chs_active_tags() {
  local line tag_re='#[[:space:]]*csi-spl:([^[:space:]]+)[[:space:]]*$'
  while IFS= read -r line; do
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    [[ "$line" =~ $tag_re ]] && printf '%s\n' "${BASH_REMATCH[1]}"
  done <<< "$1"
}

# _chs_paused_rows <crontab text>: add each box cron line paused by hand to the
# caller's paused (row name -> its prefixes, comma-joined). The same form as
# box_crons_paused of do_install_box_crons, which keeps such a line (SPL-8471).
_chs_paused_rows() {
  local line re='^[[:space:]]*(#PAUSED-[^[:space:]]*)[[:space:]].* # csi-spl:box-cron:([a-z0-9-]+)$'
  while IFS= read -r line; do
    [[ "$line" =~ $re ]] && paused[${BASH_REMATCH[2]}]+="${paused[${BASH_REMATCH[2]}]:+,}${BASH_REMATCH[1]}"
  done <<< "$1"
}

# _chs_manifest_skip: comma/space-separated row names opted out for this box
# (CRON_HB_MANIFEST_SKIP, else BOX_CRONS_SKIP env, else BOX_CRONS_SKIP in
# box.env via spl_box_key).
_chs_manifest_skip() {
  if [[ -n "${CRON_HB_MANIFEST_SKIP+x}" ]]; then
    printf '%s' "$CRON_HB_MANIFEST_SKIP"
  elif [[ -n "${BOX_CRONS_SKIP+x}" ]]; then
    printf '%s' "$BOX_CRONS_SKIP"
  elif [[ -n "${SPOOL_BOX_ENV:-}" || -z "${CRON_HB_CRONTAB_FILE:-}" ]]; then
    local cnf_lib
    cnf_lib="$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc/lib/bash/funcs/spl-cloud-cnf.func.sh"
    # shellcheck disable=SC1090
    declare -F spl_box_key >/dev/null || { [[ -r "$cnf_lib" ]] && source "$cnf_lib"; } || return 0
    SPOOL_LIVE_ROOT="${SPOOL_LIVE_ROOT:-${SPOOL_ROOT:-/var/spool-hub}}" spl_box_key BOX_CRONS_SKIP
  fi
}

# _chs_box_roles: this box's roles for the manifest's `roles` field:
# CRON_HB_BOX_ROLES, else spl_box_roles (csi-spl-orc spl-box-config.func.sh:
# BOX_CRONS_ROLES, plus the roles the cnf gives this box), so the snitch and
# the install cannot disagree on which rows a box needs.
_chs_box_roles() {
  if [[ -n "${CRON_HB_BOX_ROLES+x}" ]]; then
    printf '%s' "$CRON_HB_BOX_ROLES"
  elif [[ -n "${BOX_CRONS_ROLES+x}" ]]; then
    printf '%s' "$BOX_CRONS_ROLES"
  elif [[ -n "${SPOOL_BOX_ENV:-}" || -z "${CRON_HB_CRONTAB_FILE:-}" ]]; then
    _chs_box_config || return 0
    spl_box_roles | paste -sd, -
  fi
}

# _chs_box_config: load the box config readers; false when they are not there
_chs_box_config() {
  local lib
  lib="$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc/lib/bash/funcs/spl-box-config.func.sh"
  # shellcheck disable=SC1090
  declare -F spl_box_roles >/dev/null || { [[ -r "$lib" ]] && source "$lib"; }
}

# _chs_not_this_box <roles field> <" box roles ">: true when the row names
# roles and none of them is this box's
_chs_not_this_box() {
  local rl="${1//[[:space:]]/}" r
  [[ -n "$rl" ]] || return 1
  for r in ${rl//,/ }; do [[ "$2" == *" $r "* ]] && return 1; done
  return 0
}

# _chs_lease_here: true when this box holds the fresh dispatch lease, the land
# train's own gate (do_spl_land_train: spl_lease_remote, LEASE_STALE): the
# lease file names a holder written at most LEASE_STALE (180) s before the
# caller's `now`, bare (one machine) or as <id>@<this box> (LEASE_MACHINE of
# lease.conf, else the desk box id). Else false, the reason in _CHS_ACTS.
_chs_lease_here() {
  local dir="${CRON_HB_LEASE_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch}" lh=none lt=0 here
  local stale="${LEASE_STALE:-180}"
  [[ "$stale" =~ ^[1-9][0-9]{0,6}$ ]] || stale=180
  [[ -s "$dir/lease" ]] && read -r lh lt < "$dir/lease"
  [[ "$lt" =~ ^[0-9]{1,12}$ ]] || lt=0
  if [[ -z "$lh" || "$lh" == none* || "$lt" == 0 ]] || (( now - lt > stale )); then
    _CHS_ACTS="lease-holder:no-fresh-lease"; return 1
  fi
  [[ "$lh" == *@* ]] || return 0
  here="${LEASE_MACHINE:-$(sed -n 's/^LEASE_MACHINE=\([a-z0-9][a-z0-9-]*\)$/\1/p' "$dir/lease.conf" 2>/dev/null | tail -1)}"
  [[ -n "$here" ]] || ! declare -F spl_desk_box_default >/dev/null || here="$(spl_desk_box_default)"
  [[ -n "$here" && "${lh##*@}" == "$here" ]] && return 0
  _CHS_ACTS="lease-holder:held-on-${lh##*@}"
  return 1
}

# _chs_login_peers: this box's login peers (spl_login_peers), the same
# lookup and the same test isolation as _chs_box_roles.
_chs_login_peers() {
  if [[ -n "${SPOOL_LOGIN_PEERS+x}" ]]; then printf '%s' "$SPOOL_LOGIN_PEERS"
  elif [[ -n "${SPOOL_BOX_ENV:-}" || -z "${CRON_HB_CRONTAB_FILE:-}" ]]; then
    _chs_box_config && spl_login_peers
  fi
}

# _chs_acts_here <row name>: false, the reason in _CHS_ACTS, when the row's job
# cannot act on this box by a rule the job itself reads at run time (SPL-8474);
# such a row, missing, is SKIPPED (reason=acts:...), never MISSING. Not a
# `roles` value: the install still puts these rows on every box (the dispatch
# holder moves; a box may gain login peers), only the check reads the rule.
#   land-train    - acts only on the fresh dispatch lease holder's box
#                   (land-train-cron.sh -> do_spl_land_train)
#   agy-cred-sync - acts only on a box with login peers (spl_login_peers), the
#                   refresher box (agy-cred-sync-cron.sh)
#   grok-cred-sync - the same peer rule (grok-cred-sync-cron.sh)
# A row not named here acts on every box its roles allow.
_chs_acts_here() {
  _CHS_ACTS=""
  case "$1" in
    land-train) _chs_lease_here ;;
    agy-cred-sync | grok-cred-sync)
      [[ -n "$(_chs_login_peers)" ]] || { _CHS_ACTS="login-peers:none"; return 1; } ;;
    *) return 0 ;;
  esac
}

# _chs_missing_manifest: check box-crons.manifest rows against the installed
# crontabs (running user's `tab` + desk user's), honoring per-box BOX_CRONS_SKIP.
# Fills caller's count[MISSING], count[PAUSED], missing and missing_lines (SPL-7068).
_chs_missing_manifest() {
  local man="${CRON_HB_MANIFEST:-}" line name t raw_skip rl box_roles dtab
  if [[ -z "$man" && -z "${CRON_HB_CRONTAB_FILE:-}" ]]; then
    man="$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc/cnf/box-crons/box-crons.manifest"
  fi
  [[ -n "$man" && "$man" != none && -r "$man" ]] || return 0
  local -A have=() skip=() paused=()
  for t in "${_CHS_TAGS[@]}"; do have[$t]=1; done
  dtab="$(_chs_desk_tab)"
  while IFS= read -r t; do [[ -n "$t" ]] && have[$t]=1; done < <(_chs_active_tags "$dtab")
  _chs_paused_rows "${tab:-}"; _chs_paused_rows "$dtab"
  raw_skip="$(_chs_manifest_skip)"
  for t in ${raw_skip//,/ }; do [[ -n "$t" ]] && skip[$t]=1; done
  box_roles="$(_chs_box_roles)"; box_roles=" ${box_roles//,/ } "
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    name="${line%%|*}"
    name="${name#"${name%%[![:space:]]*}"}"; name="${name%"${name##*[![:space:]]}"}"
    [[ -n "$name" ]] || continue
    if [[ -n "${paused[$name]:-}" ]]; then
      count[PAUSED]=$(( ${count[PAUSED]:-0} + 1 ))
      printf '%-9s %-40s prefix=%s%s\n' "PAUSED" "box-cron:$name" "${paused[$name]}" "${have[box-cron:$name]:+ (an active line is there too: it counts)}"
      continue
    fi
    [[ -n "${have[box-cron:$name]:-}" ]] && continue
    if [[ -n "${skip[$name]:-}" ]]; then
      printf '%-9s %-40s reason=BOX_CRONS_SKIP\n' "SKIPPED" "box-cron:$name"
      continue
    fi
    IFS='|' read -r _ _ _ _ _ _ rl _ <<<"$line"
    if _chs_not_this_box "$rl" "$box_roles"; then
      printf '%-9s %-40s reason=roles:%s\n' "SKIPPED" "box-cron:$name" "${rl//[[:space:]]/}"
      continue
    fi
    if ! _chs_acts_here "$name"; then
      printf '%-9s %-40s reason=acts:%s\n' "SKIPPED" "box-cron:$name" "$_CHS_ACTS"
      continue
    fi
    count[MISSING]=$(( ${count[MISSING]:-0} + 1 ))
    printf '%-9s %-40s manifest=%s\n' "MISSING" "box-cron:$name" "$man"
    missing+=("box-cron:$name")
    missing_lines+=("  - box-cron:$name: in box-crons.manifest, no active crontab line")
  done < "$man"
  return 0
}

# _chs_alert: clear the stamp on a clean run (return 0), else print the CRON
# SILENT/MISSING body and send it once per new set (DRY_RUN=0); return 1.
_chs_alert() {
  if [[ "$daemon" != "down" && ${#silent[@]} -eq 0 && ${#missing[@]} -eq 0 ]]; then
    [[ "$dry" == "0" && -f "$stamp_file" ]] && rm -f "$stamp_file"
    return 0
  fi

  local state="daemon=$daemon silent=${silent[*]} missing=${missing[*]}"
  local body sl="" ml="" advice="read the job log and the crontab on the box; this check restarts nothing."
  (( ${#silent_lines[@]} )) && sl="$(printf '%s\n' "${silent_lines[@]}")"$'\n'
  (( ${#missing_lines[@]} )) && { ml="$(printf 'Missing manifest crons: %d\n' "${#missing[@]}")$(printf '%s\n' "${missing_lines[@]}")"$'\n'; advice="run do_install_box_crons (DRY_RUN=0) for missing manifest rows and check silent job logs; this check changes nothing."; }
  # beside a paused row the advised run names the missing rows only: it never touches the pause
  (( ${#missing[@]} && ${count[PAUSED]:-0} )) && { advice="${missing[*]#box-cron:}"; advice="run do_install_box_crons (BOX_CRONS_ONLY=${advice// /,} DRY_RUN=0) for missing manifest rows only, a paused row stays paused; check silent job logs; this check changes nothing."; }
  body=$(printf 'CRON SILENT (no action taken)\nBox: %s\nCron daemon: %s\nSilent jobs: %d\n%s%sAdvice: %s\n' \
    "$box_name" "$daemon" "${#silent[@]}" "$sl" "$ml" "$advice")
  do_log "WARN cron health: daemon=$daemon silent=${#silent[@]} missing=${#missing[@]}"
  printf '%s\n' "$body"

  local prev=""
  [[ -f "$stamp_file" ]] && prev="$(sed -n 's/^STATE=//p' "$stamp_file")"
  if [[ "$prev" == "$state" ]]; then
    do_log "INFO alert already sent for this set ($stamp_file)"
    return 1
  fi
  if [[ "$dry" == "1" ]]; then
    do_log "INFO PLAN note to $to (DRY_RUN=1, not sent)"
    return 1
  fi
  if _chs_send "$from" "$to" "$task" "$body"; then
    mkdir -p "$(dirname "$stamp_file")"
    printf 'TIMESTAMP=%s\nSTATE=%s\n' "$now" "$state" > "$stamp_file"
    do_log "INFO alert sent to $to"
  fi
  return 1
}

do_cron_heartbeat_snitch() {
  local t0="${EPOCHREALTIME/[.,]/}"
  local dry="${DRY_RUN:-1}"
  local state_dir="${CRON_HB_STATE_DIR:-${SPL_STATE_DIR:-$HOME/.local/state/csi-spl}}"
  local hb_dir
  hb_dir="$(_chs_hb_dir)"
  local stamp_file="${CRON_HB_STAMP_FILE:-$state_dir/cron-heartbeat-snitch.stamp}"
  local grace_min="${CRON_HB_GRACE_MIN_S:-300}" grace_pct="${CRON_HB_GRACE_PCT:-25}"
  local now="${CRON_HB_NOW:-${EPOCHSECONDS:-$(date +%s)}}"
  local box_name="${DEV_BOX:-$(spl_box_name)}"
  local to="${CRON_HB_ALERT_TO:-orchestrator}"
  local from="${CRON_HB_ALERT_FROM:-${SPOOL_AGENT_ID:-cron-heartbeat-snitch@$box_name}}"
  local task="${CRON_HB_ALERT_TASK:-cron-heartbeat-snitch}"
  _CHS_CLOCK_READ="" _CHS_SHED_READ=""

  # 1. The crontab, read once, and its tagged active lines.
  local tab
  if [[ -n "${CRON_HB_CRONTAB_FILE:-}" ]]; then
    tab="$(< "$CRON_HB_CRONTAB_FILE")" || { do_log "WARN cannot read $CRON_HB_CRONTAB_FILE"; return 2; }
  else
    tab="$(crontab -l 2>/dev/null)" || { do_log "WARN no crontab for ${USER:-this user}"; return 2; }
  fi
  _chs_read_lines "$tab"

  # 2. Every beat and log mtime in one stat call. 3. The cron daemon.
  local -A mtime=() count=()
  local daemon silent=() silent_lines=() missing=() missing_lines=()
  _chs_mtimes
  _chs_daemon

  # 4. One verdict per line, manifest parity, summary, then alert and stamp.
  _chs_verdicts
  _chs_missing_manifest
  local ms=$(( (${EPOCHREALTIME/[.,]/} - t0) / 1000 ))
  do_log "INFO cron-heartbeat-snitch: lines=${#_CHS_TAGS[@]} ok=${count[OK]:-0} silent=${count[SILENT]:-0} shed=${count[SHED]:-0} log_ok=${count[LOG-OK]:-0} log_stale=${count[LOG-STALE]:-0} no_data=${count[NO-DATA]:-0} boot=${count[BOOT]:-0} unsched=${count[UNSCHED]:-0} missing=${count[MISSING]:-0} paused=${count[PAUSED]:-0} daemon=$daemon hb_dir=$hb_dir elapsed_ms=$ms"
  _chs_alert
}

# Run directly: the beat wrapper.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  case "${1:-}" in
    --wrap)
      tag="${2:-}"
      [[ -n "$tag" && "${3:-}" == "--" && $# -ge 4 ]] || { echo "usage: $0 --wrap <tag> -- <command> [args...]" >&2; exit 2; }
      shift 3
      "$@"
      rc=$?
      _chs_beat "$tag" "$rc" || echo "WARN cron-heartbeat-snitch: cannot write the beat for $tag" >&2
      exit "$rc"
      ;;
    --beat)
      [[ -n "${2:-}" ]] || { echo "usage: $0 --beat <tag> [rc]" >&2; exit 2; }
      _chs_beat "$2" "${3:-0}"
      exit $?
      ;;
    *)
      echo "usage: $0 --wrap <tag> -- <command> [args...] | --beat <tag> [rc]" >&2
      exit 2
      ;;
  esac
fi

# Auto-register with run.sh's function map when sourced
if declare -p _func_to_file &>/dev/null; then
  _func_to_file["do_cron_heartbeat_snitch"]="${BASH_SOURCE[0]}"
fi
