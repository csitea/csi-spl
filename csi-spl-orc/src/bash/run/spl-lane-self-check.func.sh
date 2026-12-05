#!/bin/bash
#------------------------------------------------------------------------------
# @description The 2-minute lane self-check of every agent on THIS box (spec
# @description 179 lane-self-check.md, SPL-7331; owner HUM-10: "Whenever it
# @description doesn't have a lane, it should just wrap up and commit and try
# @description to stay still. Then, within the next 5 minutes, the
# @description orchestrator should simply Ctrl+Z it."). No model in the path:
# @description one hub read (do_spl_lane_have's), then for each agent with a
# @description live window here (spl_lane_live_here) the same verdict
# @description (spl_lane_have_eval). no (its lane row is done): ONE WRAP-UP note
# @description from the orch seat, its vendor CLI pid (the pid whose environ
# @description carries SPOOL_AGENT_ID=<id>, never a pattern) and that pid's
# @description start time recorded in <spool root>/<id>/lifetime/lane-self-check.
# @description Still no LANE_SELF_CHECK_FREEZE_AFTER (300) s after that first no:
# @description SIGTSTP to the RECORDED pid (Ctrl+Z), then SIGSTOP when it does
# @description not stop; never a pid whose start time changed, never while its
# @description push or pre-push runs. The freeze is off (a WOULD FREEZE line,
# @description once) unless LANE_SELF_CHECK_FREEZE=1: the owner's go enables it.
# @description yes again: the record is cleared, a frozen agent gets SIGCONT.
# @description paused: the pause path (3.3.2 step 0, do_spl_paused_sigstop) owns
# @description it, nothing here. unknown (hub down, no row, another box): nothing.
# @description Exempt seats (role seats, lease.conf ids, desk and standing
# @description seats) read yes. Standing run: lane-self-check-cron.sh, every 2 min.
# @param DRY_RUN (optional) - 1 (default): print the plan, send and signal nothing, write no record; 0 act
# @param LANE_SELF_CHECK_FREEZE (optional) - 0 (default): never signal, log WOULD FREEZE once; 1: freeze (the owner's go)
# @param LANE_SELF_CHECK_FREEZE_AFTER (optional) - seconds from the first no to the freeze, default 300 (60..3600)
# @param LANE_SELF_CHECK_STOP_WAIT (optional) - seconds to wait for the stopped state after each signal, default 3 (0..10)
# @param LANE_SELF_CHECK_FROM (optional) - the WRAP-UP note's sender, default the orch role seat (spl_role_seat 1)
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param LANE_FLEET / LANE_BOX / LANE_ENV / LANE_TENANT / LANE_DESK_BOX (optional) - as do_spl_lane_map
# @param LANE_HUB_CMD / LANE_PANES_CMD / ARCHIVED_SEATS_DESKS_CMD / PAUSED_SEATS_BUSY_CMD (optional, tests) - as do_spl_paused_sigstop
# @param LANE_SELF_CHECK_NOW (optional, tests) - the clock, epoch seconds
# @param LANE_SELF_CHECK_SEND (optional, tests) - the sender script, default spool-send.sh
# @param LANE_SELF_CHECK_KILL_CMD (optional, tests) - replaces the signal: gets `<TSTP|STOP|CONT> <pid>`
# @param PAUSED_SIGSTOP_PIDS_CMD / LEASE_PROC_ROOT (optional, tests) - the pid lookup and the /proc to read, as do_spl_paused_sigstop
# @example ./run -a do_spl_lane_self_check
# @example DRY_RUN=0 ./run -a do_spl_lane_self_check
#------------------------------------------------------------------------------
do_spl_lane_self_check() {
  local root="${SPOOL_ROOT:-/var/spool-hub}" dry=1 live id
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  spl_lane_self_check_args || return 1
  spl_lane_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "INFO no fleet (LEASE_FLEET unset): no lane table, nothing checked"; return 0; }
  live="$(spl_lane_live_here)"
  [[ "$live" != null ]] || { do_log "WARN tmux unreadable on $LANE_BOX: no agent checked"; return 0; }
  if ! spl_lane_have_read; then
    do_log "WARN the hub did not answer the lane read of $LANE_BOX (${LANE_HUB_WHY:-no lanes array}): could not tell, nothing done"
    return 1
  fi
  while IFS= read -r id; do
    [[ "$id" =~ ^[a-z]-[0-9]{3}$ ]] || continue
    spl_lane_self_check_one "$root" "$id" "$dry"
  done < <(jq -r '.[]' <<<"$live")
}

# spl_lane_self_check_args: the switches in range, or FATAL and rc 1.
spl_lane_self_check_args() {
  local fz="${LANE_SELF_CHECK_FREEZE:-0}" after="${LANE_SELF_CHECK_FREEZE_AFTER:-300}" w="${LANE_SELF_CHECK_STOP_WAIT:-3}"
  [[ "$fz" =~ ^[01]$ ]] || { do_log "FATAL LANE_SELF_CHECK_FREEZE must be 0 or 1, got $fz"; return 1; }
  [[ "$after" =~ ^[1-9][0-9]{1,3}$ ]] && (( after >= 60 && after <= 3600 )) ||
    { do_log "FATAL LANE_SELF_CHECK_FREEZE_AFTER must be 60..3600 seconds, got $after"; return 1; }
  [[ "$w" =~ ^([0-9]|10)$ ]] || { do_log "FATAL LANE_SELF_CHECK_STOP_WAIT must be 0..10 seconds, got $w"; return 1; }
}

# spl_lane_self_check_one ROOT ID DRY: one agent's verdict, acted on.
spl_lane_self_check_one() {
  local root="$1" id="$2" dry="$3" line rc=0 st
  line="$(spl_lane_have_eval "$root" "$id" "$LANE_HUB_JSON")" || rc=$?
  read -r _ _ _ st _ <<<"$line"
  case "$rc" in
    0) spl_lane_self_check_yes "$root" "$id" "$dry" "$line" ;;
    3) if [[ "$st" == paused ]]; then do_log "INFO $line: the pause path owns it (spec 179 3.3.2), nothing here"; return 0; fi
       spl_lane_self_check_no "$root" "$id" "$dry" "$line" ;;
    *) do_log "INFO $line: could not tell, nothing done" ;;
  esac
}

# spl_lane_self_check_rec ROOT ID -> the record's fields (tab-separated):
# state (noted|would|frozen), pid, its start time, first-no epoch, note msg
# id, frozen-at, how. Nothing when there is none.
spl_lane_self_check_rec() { cat "$1/$2/lifetime/lane-self-check" 2>/dev/null; }

# spl_lane_self_check_write ROOT ID FIELDS..: the one-line record, atomically.
spl_lane_self_check_write() {
  local f="$1/$2/lifetime/lane-self-check"
  shift 2
  { (IFS=$'\t'; printf '%s\n' "$*") >"$f.tmp" && mv "$f.tmp" "$f"; } 2>/dev/null
}

# spl_lane_self_check_now -> epoch seconds (LANE_SELF_CHECK_NOW in the tests).
spl_lane_self_check_now() { echo "${LANE_SELF_CHECK_NOW:-$(date +%s)}"; }

# spl_lane_self_check_yes ROOT ID DRY LINE: the lane is back (or the seat is
# exempt): a noted record is cleared; a frozen agent continues.
spl_lane_self_check_yes() {
  local root="$1" id="$2" dry="$3" line="$4" state pid st
  IFS=$'\t' read -r state pid st _ <<<"$(spl_lane_self_check_rec "$root" "$id")"
  [[ -n "$state" ]] || return 0
  if ((dry)); then do_log "WOULD CLEAR $id ($state): $line"; return 0; fi
  if [[ "$state" == frozen ]]; then
    if [[ "$(spl_paused_proc_field "$pid" 20)" == "$st" ]] && ! spl_lane_self_check_signal CONT "$pid"; then
      do_log "WARN $id: SIGCONT of pid $pid failed: kept frozen, the next pass tries again"; return 1
    fi
    do_log "CONTINUED $id: pid $pid ($line)"
  fi
  rm -f "$root/$id/lifetime/lane-self-check"
  do_log "CLEARED $id ($state): $line"
}

# spl_lane_self_check_no ROOT ID DRY LINE: the first no gets the WRAP-UP
# note and the record; a later one, past the wait, the freeze.
spl_lane_self_check_no() {
  local root="$1" id="$2" dry="$3" line="$4" rec state pid st first now
  rec="$(spl_lane_self_check_rec "$root" "$id")"
  IFS=$'\t' read -r state pid st first _ <<<"$rec"
  now="$(spl_lane_self_check_now)"
  case "$state" in
    noted|would) ;;
    frozen) do_log "INFO $id: frozen (pid $pid), still no lane: the orchestrator closes it (tmux-close-window.sh --agent $id --retire)"; return 0 ;;
    *) spl_lane_self_check_note "$root" "$id" "$dry" "$line" "$now"; return ;;
  esac
  if (( now - first < ${LANE_SELF_CHECK_FREEZE_AFTER:-300} )); then
    do_log "INFO $id: no lane for $(( now - first )) s, WRAP-UP sent: freeze at $(( first + ${LANE_SELF_CHECK_FREEZE_AFTER:-300} ))"; return 0
  fi
  spl_lane_self_check_freeze "$root" "$id" "$dry" "$rec"
}

# spl_lane_self_check_note ROOT ID DRY LINE NOW: the one WRAP-UP note, then
# the record (pid and its start time read now). No delivery, no record: the
# next pass sends it again.
spl_lane_self_check_note() {
  local root="$1" id="$2" dry="$3" line="$4" now="$5" pid st at body why
  why="${line#"LANE $id no "}"
  pid="$(spl_paused_sigstop_pid "$id")"
  st="$(spl_paused_proc_field "$pid" 20)"
  at="$(date -u -d "@$(( now + ${LANE_SELF_CHECK_FREEZE_AFTER:-300} ))" +%Y-%m-%dT%H:%M:%SZ)"
  body="WRAP-UP: the hub has no lane for $id ($why). Commit what is done (a WIP commit on your branch), push nothing unreviewed, write where your issue stands, send your result if it is not sent, then stay still: run no command, start nothing new, schedule nothing. Still no lane at $at: this agent is frozen (Ctrl+Z, SIGTSTP). Check it: cd csi-spl-orc && AGENT_ID=$id ./run -a do_spl_lane_have. Wrong? Tell the orchestrator now."
  if ((dry)); then do_log "WOULD WRAP-UP $id (pid ${pid:-none}): $line"; return 0; fi
  spl_lane_self_check_send "$id" "$body" || return 1
  spl_lane_self_check_write "$root" "$id" noted "${pid:--}" "${st:--}" "$now" "${LANE_SELF_CHECK_MSG_ID:--}" - "$line" ||
    { do_log "WARN $id: its record was not written: the next pass notes it again"; return 1; }
  do_log "NOTED $id: WRAP-UP sent (msg ${LANE_SELF_CHECK_MSG_ID:0:8}), pid ${pid:-none}, freeze at $at: $line"
}

# spl_lane_self_check_send ID BODY: one note from the orch seat on task
# lane-check-<id>; rc 0 only when spool-send.sh delivered it with a msg_id.
spl_lane_self_check_send() {
  local send="${LANE_SELF_CHECK_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}" from out rc=0
  declare -F spl_role_seat >/dev/null || source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
  from="${LANE_SELF_CHECK_FROM:-$(spl_role_seat 1)}"
  LANE_SELF_CHECK_MSG_ID=""
  out="$(SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" bash "$send" --from "$from" --to "$1" --kind note --task "lane-check-$1" \
    --body "$2" 2>&1 6>&- 7>&- 8>&- 9>&-)" || rc=$?
  LANE_SELF_CHECK_MSG_ID="$(jq -Rr 'try (fromjson | .msg_id // empty) catch empty' <<<"$out" | sed -n 1p)"
  [[ -n "$LANE_SELF_CHECK_MSG_ID" ]] && (( rc == 0 || (rc >= 5 && rc <= 7) )) && return 0
  do_log "WARN the WRAP-UP to $1 was not sent (rc $rc, from ${from:-empty}): $(tr '\n' ' ' <<<"$out" | cut -c1-200)"
  return 1
}

# spl_lane_self_check_freeze ROOT ID DRY REC: SIGTSTP to the recorded pid,
# SIGSTOP when it does not stop. Off (LANE_SELF_CHECK_FREEZE=0) or a dry run:
# the WOULD line only (once per record when live).
spl_lane_self_check_freeze() {
  local root="$1" id="$2" dry="$3" state pid st first mid how
  IFS=$'\t' read -r state pid st first mid _ <<<"$4"
  if ((dry)) || [[ "${LANE_SELF_CHECK_FREEZE:-0}" != 1 ]]; then
    [[ "$state" == would ]] && return 0
    do_log "WOULD FREEZE $id: pid $pid, no lane since $first (LANE_SELF_CHECK_FREEZE=0: off until the owner's go)"
    ((dry)) || spl_lane_self_check_write "$root" "$id" would "$pid" "$st" "$first" "$mid" - "freeze off"
    return 0
  fi
  if [[ ! "$pid" =~ ^[0-9]+$ ]] || [[ "$(spl_paused_proc_field "$pid" 20)" != "$st" ]]; then
    do_log "WARN $id: its recorded pid $pid is gone or reused: nothing frozen, a fresh WRAP-UP next pass"
    rm -f "$root/$id/lifetime/lane-self-check"; return 0
  fi
  if declare -F spl_paused_seat_busy >/dev/null && spl_paused_seat_gate "$(spl_paused_seat_busy "$root" "$id" "$(spl_archived_seat_worktree "$root" "$id")")"; then
    do_log "INFO $id: a push or pre-push runs: the freeze waits for the next pass"; return 0
  fi
  how="$(spl_lane_self_check_stop "$pid")" || { do_log "WARN $id: pid $pid did not stop ($how): the next pass tries again"; return 1; }
  spl_lane_self_check_write "$root" "$id" frozen "$pid" "$st" "$first" "$mid" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$how"
  do_log "FROZEN $id: pid $pid by $how, no lane since $first"
}

# spl_lane_self_check_stop PID -> the signal that stopped it (SIGTSTP or
# SIGSTOP), rc 0; rc 1 when neither did.
spl_lane_self_check_stop() {
  local pid="$1" sig
  for sig in TSTP STOP; do
    spl_lane_self_check_signal "$sig" "$pid" || continue
    spl_lane_self_check_stopped "$pid" && { echo "SIG$sig"; return 0; }
  done
  echo "state $(spl_paused_proc_field "$pid" 1)"
  return 1
}

# spl_lane_self_check_stopped PID: 0 once its /proc state is T (stopped),
# read up to LANE_SELF_CHECK_STOP_WAIT seconds.
spl_lane_self_check_stopped() {
  local i
  for (( i = 0; i <= ${LANE_SELF_CHECK_STOP_WAIT:-3}; i++ )); do
    [[ "$(spl_paused_proc_field "$1" 1)" == T ]] && return 0
    (( i < ${LANE_SELF_CHECK_STOP_WAIT:-3} )) && sleep 1
  done
  return 1
}

# spl_lane_self_check_signal TSTP|STOP|CONT PID: the signal to that ONE pid,
# as its owner. Never pid 0 or 1, never this shell.
spl_lane_self_check_signal() {
  local sig="$1" pid="$2" u
  [[ "$pid" =~ ^[0-9]+$ ]] && (( pid > 1 && pid != $$ )) || return 1
  if [[ -n "${LANE_SELF_CHECK_KILL_CMD:-}" ]]; then $LANE_SELF_CHECK_KILL_CMD "$sig" "$pid"; return; fi
  u="$(stat -c %U "${LEASE_PROC_ROOT:-/proc}/$pid" 2>/dev/null)"
  [[ -n "$u" ]] || return 1
  if [[ "$u" == "$(id -un)" ]]; then kill -s "$sig" -- "$pid" 2>/dev/null; return; fi
  sudo -n -u "$u" kill -s "$sig" -- "$pid" </dev/null 2>/dev/null
}
