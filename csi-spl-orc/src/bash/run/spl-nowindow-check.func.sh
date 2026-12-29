#!/bin/bash
#------------------------------------------------------------------------------
# @description The two-hour check of THIS box: no agent works without a tmux
# @description window (SPL-9847, slice 1 of spec 058 section 12; owner HUM-10,
# @description t1 10651d6b, msgs 39045ac3, f454ef01, afe18fa7; the rule
# @description SPL-8341: "anything which is not visible via tmux CANNOT RUN in
# @description the spool-hub"). It compares the box's agent CLI processes with
# @description its tmux panes. An agent counts as in a window when a live pane's
# @description window name carries its id, or one of its processes runs under a
# @description pane (a renamed window). Looked at twice, NOWIN_LOOK_GAP_S apart:
# @description only the same pid with no window both times is named (a start, a
# @description rotation, a vendor's own short-lived process is gone or in a
# @description window by then). Never named: the role seats 001..003, the desk
# @description services, a process with no agent id (a person's own session).
# @description Report (the default, and every dry run): one PLAN line per agent,
# @description what enforce would do; nothing is changed. Enforce
# @description (NOWIN_MODE=enforce and DRY_RUN=0): the EXISTING close,
# @description `tmux-close-window.sh --agent <id> --retire` (it proves again,
# @description stops the agent, ends its issue, retires the id). When that close
# @description refuses for unsaved work (rc 6) the work is saved with the
# @description EXISTING do_spl_lane_handover_wip (wip/handover/<id>) and the
# @description close is asked once more; still refused = KEPT, never forced.
# @description NOWIN_CMD=alert (SPL-9999, the box cron nowindow-alert, spec 058
# @description 12.8): every agent program of any vendor outside tmux, with an id
# @description or without, is ONE alert to the orchestrator, closed when it is
# @description gone; off until cnf env.box.nowindow_alert.enabled; stops nothing.
# @description NOWIN_CMD=show prints that list now, whatever the switch says.
# @description NOWIN_CMD=cron-line prints the timer line (installed by no one
# @description here). Exit 0 checked, 1 an enforce close or save failed, 2
# @description tmux or the process table could not be read (nothing decided).
# @param NOWIN_CMD (optional) - check (default) | alert | show | cron-line
# @param NOWIN_MODE (optional) - report (default) | enforce; the way back is report
# @param NOWIN_LOOK_GAP_S (optional) - seconds between the two looks, default 90
# @param DRY_RUN (optional) - 1 (default): report only, whatever NOWIN_MODE says
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param NOWIN_CNF (optional) - the cnf file with the switch, default all.env.yaml of this checkout
# @param NOWIN_SEND_CMD (optional) - replaces spool-send.sh (tests)
# @param NOWIN_CLOSE_CMD (optional) - replaces tmux-close-window.sh (tests)
# @param NOWIN_SAVE_CMD (optional) - replaces ./run -a do_spl_lane_handover_wip (tests)
# @example ./run -a do_spl_nowindow_check
# @example NOWIN_MODE=enforce DRY_RUN=0 ./run -a do_spl_nowindow_check
# @example NOWIN_CMD=show ./run -a do_spl_nowindow_check
# @example NOWIN_CMD=cron-line ./run -a do_spl_nowindow_check
#------------------------------------------------------------------------------

do_spl_nowindow_check() {
  local cmd="${NOWIN_CMD:-check}" mode="${NOWIN_MODE:-report}" dry="${DRY_RUN:-1}" gap="${NOWIN_LOOK_GAP_S:-90}"
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got '$dry'"; return 1; }
  case "$mode" in report|enforce) ;; *) do_log "FATAL NOWIN_MODE must be report or enforce, got '$mode'"; return 1 ;; esac
  [[ "$gap" =~ ^[0-9]+$ ]] || { do_log "FATAL NOWIN_LOOK_GAP_S must be whole seconds, got '$gap'"; return 1; }
  case "$cmd" in
    cron-line) nwc_cron_line; return 0 ;;
    check) ;;
    alert | show)
      nwc_libs || return 1
      # shellcheck source=/dev/null
      source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/nowindow-alert.inc.sh" || return 1
      "nwa_$cmd" "$dry" "$gap"; return ;;
    *) do_log "FATAL NOWIN_CMD must be check, alert, show or cron-line, got '$cmd'"; return 1 ;;
  esac
  nwc_libs || return 1
  [[ "$dry" == 0 && "$mode" == enforce ]] || mode=report
  local first second id pid rc=0
  first="$(nwc_look)" || { echo "SKIP tmux or the process table could not be read: nothing decided"; return 2; }
  if [[ -z "$first" ]]; then echo "OK every agent process on this box runs in a tmux window ($mode)"; return 0; fi
  sleep "$gap"  # the second look: a real wait on the box (tests set 0)
  second="$(nwc_look)" || { echo "SKIP tmux or the process table could not be read at the second look: nothing decided"; return 2; }
  while read -r id pid; do
    [[ -n "$id" ]] || continue
    if ! grep -qxF "$id $pid" <<<"$second"; then
      echo "GONE $id pid $pid: in a window or ended at the second look, ${gap}s later; nothing to do"; continue
    fi
    if [[ "$mode" == report ]]; then
      echo "PLAN $id pid $pid runs with no tmux window: enforce would close it (tmux-close-window.sh --agent $id --retire), saving unpushed work on wip/handover/$id first if the close finds any"
    else
      nwc_enforce "$id" "$pid" || rc=1
    fi
  done <<<"$first"
  return "$rc"
}

nwc_libs() {
  local here
  here="$(dirname "${BASH_SOURCE[0]}")"
  # shellcheck source=/dev/null
  declare -F spl_lane_live_here >/dev/null || source "$here/spl-lane-map.func.sh" || return 1
  _lane_proc_libs || return 1
  # shellcheck source=/dev/null
  declare -F wls_id_refused >/dev/null || source "$here/../features/spawn-agents/lib/windowless-seat.inc.sh" || return 1
}

# "<id> <pid>" of each agent CLI process of THIS box whose id has no window,
# sorted; 1 when the panes or the processes cannot be read.
nwc_look() {
  local root="${LANE_PROC_ROOT:-/proc}" panes procs pid id name win_ids
  local -A haswin=() atpane=() idof=()
  panes="$(nwc_panes)" || return 1
  procs="$(_lane_vendor_procs "$root")" || return 1
  win_ids="$(spl_lane_live_here)"
  [[ -n "$win_ids" && "$win_ids" != null ]] || return 1
  for id in $(jq -r '.[]' <<<"$win_ids"); do haswin[$id]=1; done
  # shellcheck disable=SC2034  # atpane is read through the nameref of nwc_under_pane
  while read -r pid _; do [[ -n "$pid" ]] && atpane[$pid]=1; done <<<"$panes"
  while read -r pid _ name; do
    [[ -n "$pid" ]] || continue
    id="${name%%@*}"
    spl_is_agent_id "$id" 2>/dev/null || id="$(spool_proc_env_get "$root" SPOOL_AGENT_ID "$pid" | awk '{ print $2 }')"
    spl_is_agent_id "$id" 2>/dev/null || continue
    idof[$pid]="$id"
    nwc_under_pane "$root" "$pid" atpane && haswin[$id]=1
  done <<<"$procs"
  for pid in "${!idof[@]}"; do
    id="${idof[$pid]}"
    [[ -z "${haswin[$id]:-}" ]] || continue
    wls_id_refused "$id" >/dev/null && continue
    printf '%s %s\n' "$id" "$pid"
  done | sort
}

# "<pane pid> <window name>" of every pane of the box's server.
nwc_panes() {
  if [[ -n "${LANE_PANE_PIDS_CMD:-}" ]]; then $LANE_PANE_PIDS_CMD 2>/dev/null; return; fi
  spl_lane_tm
  timeout 10 "${LANE_TM[@]}" list-panes -a -F '#{pane_pid} #{window_name}' 2>/dev/null
}

# 0 when PID or one of its parents is a pane's process (MAP: the name of an
# associative array keyed by pane pid).
nwc_under_pane() {  # ROOT PID MAP
  local root="$1" p="$2" n=0
  local -n _nwc_map="$3"
  while [[ -n "$p" && "$p" != 0 && "$p" != 1 ]] && (( n++ < 64 )); do
    [[ -n "${_nwc_map[$p]:-}" ]] && return 0
    p="$(awk '/^PPid:/ { print $2; exit }' "$root/$p/status" 2>/dev/null)"
  done
  return 1
}

# The close by the existing tool; unsaved work (its rc 6) saved by the existing
# handover, then the close asked once more. 1 when the agent was not closed.
nwc_enforce() {  # ID PID
  local id="$1" pid="$2" rc=0 src=0 here
  local -a close save
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  read -r -a close <<<"${NOWIN_CLOSE_CMD:-bash $here/../features/spawn-agents/scripts/tmux-close-window.sh}"
  read -r -a save <<<"${NOWIN_SAVE_CMD:-./run -a do_spl_lane_handover_wip}"
  "${close[@]}" --agent "$id" --retire </dev/null || rc=$?
  if (( rc == 0 )); then echo "CLOSED $id pid $pid: it had no tmux window"; return 0; fi
  if (( rc != 6 )); then echo "KEPT $id pid $pid: no tmux window, but the close refused (rc $rc); the dispatch holder decides"; return 1; fi
  ( cd "$here/../../.." && ID="$id" DRY_RUN=0 "${save[@]}" </dev/null ) || src=$?
  if (( src != 0 )); then echo "KEPT $id pid $pid: no tmux window and unpushed work that could not be saved (rc $src); not closed"; return 1; fi
  rc=0; "${close[@]}" --agent "$id" --retire </dev/null || rc=$?
  if (( rc == 0 )); then echo "CLOSED $id pid $pid: it had no tmux window; its work saved on wip/handover/$id first"; return 0; fi
  echo "KEPT $id pid $pid: work saved on wip/handover/$id, but the close still refused (rc $rc); not closed"
  return 1
}

# The timer line, in code; no action here installs it (spec 058 12.7).
nwc_cron_line() {
  local root="${SPOOL_ROOT:-/var/spool-hub}"
  echo "23 */2 * * * cd $PROJ_PATH && flock -n $root/.nowindow/check.lock env DRY_RUN=1 ./run -a do_spl_nowindow_check >> $root/.nowindow/check.log 2>&1 # csi-spl:nowindow-check"
}
