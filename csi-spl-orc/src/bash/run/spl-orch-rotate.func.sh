#!/bin/bash
#------------------------------------------------------------------------------
# @description Rotate the orchestrator to a fresh session every hour (spec 060
# @description section 4.2, CLE-77939). The orchestrator re-reads its whole
# @description context on every turn and runs all day, so at :05 (cron, FR-050)
# @description a NEW session (claude; with ROTATE_ORCH_SPLIT=1 the vendor of
# @description cnf agent_split_by_kind.orchestration) takes the role over under the SAME id
# @description (same inbox, same asks, same lease) and the old one ends.
# @description A LEASE_ORCH that links to a sibling letter (c-001 -> g-001) is read as that live id, so a switch back restores c-001's own dir and desks (SPL-3980).
# @description Mechanical (FR-001): no step calls a model; the new session only
# @description reads its handoff and runs the ack command. ROTATE_CMD picks:
# @description   auto    - the gates (FR-010: the id lock of spec 102 4.2,
# @description             held = exit 4; switch, LEASE_ORCH, this machine
# @description             holds the orch lease, boot grace, exactly ONE live
# @description             process, older than ROTATE_MIN_AGE, not stalled),
# @description             on a STANDBY box (another machine holds the orch
# @description             fleet lease) only a seat older than
# @description             ROTATE_ORCH_STANDBY_MAX_AGE is rotated: a fresh
# @description             session in place, the lease never moved (spec 060 R8),
# @description             then QUIESCE (idle grace, Escape: a busy session is
# @description             rotated anyway, owner D1) -> HANDOFF -> SPAWN (old
# @description             window -> <ID>-<hhmm>Z-retiring, the map adopts the
# @description             new pid) -> ACK (the new session's result in
# @description             <ID>/outbox) -> RETIRE (/exit-clean, TERM, KILL) ->
# @description             CLOSE -> DONE. A failure keeps the old session in the
# @description             role and ALERTS (an ask + an owner DM, owner D2). A
# @description             re-run resumes a rotation left mid-way (FR-003); one
# @description             whose run is gone before SPAWN starts clean (ABORT
# @description             STALE, no alert). A run from inside the orch pane
# @description             (QUIESCE would kill it) re-runs itself detached
# @description             (setsid), log rotate.orch.detached.log (SPL-1837).
# @description   ack     - run BY the new session: ROTATE_ID=<rid> from its seed
# @description   abort   - run the current phase's failure path (FR-091)
# @description   handoff - print the handoff a rotation would write now
# @description   standby - SPL-2774: on a STANDBY box (another machine holds
# @description             the orch fleet lease) whose ONE live orch seat
# @description             runs another vendor than the successor rule
# @description             names (ROTATE_ROLE_VENDOR first), or cannot act
# @description             (its vendor's watchdog S2 limit verdict:
# @description             spl_rotate_grok_out / spl_rotate_claude_out),
# @description             the same QUIESCE .. CLOSE re-seats it on that
# @description             vendor (g-001 -> c-001: seat switch, handoff, ack,
# @description             old session retired, lease.conf LEASE_ORCH after
# @description             the ack). No age, boot or stall gate (a seat on
# @description             its limit menu is the case). The fleet lease is
# @description             never taken or moved; on the holder's box it is
# @description             refused (exit 3): the auto rotation owns that seat
# @description One line per step in <spool root>/dispatch/rotate.log. Dry run
# @description unless DRY_RUN=0: PLAN lines, nothing touched (FR-005).
# @param ROTATE_CMD (optional) - auto (default) | ack | abort | handoff | standby
# @param DRY_RUN (optional) - 1 (default) or 0
# @param ROTATE_ID (ack) - the rotation id named in the new session's seed
# @param ROTATE / ROTATE_ORCH (optional) - 0 turns rotation off (also <spool root>/dispatch/rotate.conf, FR-090)
# @param ROTATE_MIN_AGE (optional) - seconds, default 3300 (FR-008)
# @param ROTATE_ORCH_STANDBY_MAX_AGE (optional) - seconds, default 7200: on a standby box the auto run refreshes an orch seat this old in place (spec 060 R8; also rotate.conf)
# @param ROTATE_FORCE (optional) - 1 skips the age and boot gates (never the one-process, lease or stall gates)
# @param ROTATE_IDLE_GRACE / ROTATE_ESC_WAIT / ROTATE_START_WAIT / ROTATE_ACK_TIMEOUT / ROTATE_EXIT_WAIT / ROTATE_TERM_WAIT (optional) - seconds, default 60 / 30 / 120 / 900 / 300 / 30
# @param ROTATE_HANDOFF_DIR (optional) - default <spool root>/dispatch/handoff
# @param ROTATE_HOLD_DIR (optional) - the hold notes, default /var/tmp/CLE-parent-level/dispatch/hold
# @param ROTATE_ORCH_SPLIT (optional) - 1: the successor's vendor follows cnf
# @param   agent_split_by_kind.orchestration (do_spl_lane_mix, over the role
# @param   rotations in ROTATE_MIX_JOURNAL); 0 (default): claude, as before.
# @param   The holder turns it on (env or rotate.conf); dispatch seats follow only ROTATE_ROLE_VENDOR
# @param ROTATE_ROLE_VENDOR (optional) - claude | grok: the successor's vendor,
# @param   ahead of ROTATE_ORCH_SPLIT, for the orch AND both dispatch seats
# @param   (env or rotate.conf); a grok with no CLI or auth, or that the lease
# @param   would not count, = claude, logged; empty (default) = the rule above
# @param ROTATE_MIX_JOURNAL (optional) - default <spool root>/dispatch/rotate.orch.mix.tsv
# @example ./run -a do_spl_orch_rotate
# @example DRY_RUN=0 ./run -a do_spl_orch_rotate
# @example ROTATE_CMD=ack ROTATE_ID=20261002T0505Z-orch ./run -a do_spl_orch_rotate
# @example ROTATE_CMD=abort DRY_RUN=0 ./run -a do_spl_orch_rotate
# @example ROTATE_CMD=standby ./run -a do_spl_orch_rotate
#------------------------------------------------------------------------------
# the one lease.conf writer (SPL-1713: keeps the other keys, leaves a .bak)
declare -F spl_lease_conf_write >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-lease-conf.func.sh"
declare -F spl_rotate_conf >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-rotate-lib.func.sh"

do_spl_orch_rotate() {
  spl_rotate_conf || return 1
  : "${ROTATE_ORCH_STANDBY_MAX_AGE:=7200}"
  [[ "$ROTATE_ORCH_STANDBY_MAX_AGE" =~ ^[0-9]+$ ]] || { do_log "FATAL ROTATE_ORCH_STANDBY_MAX_AGE must be a whole number, got: '$ROTATE_ORCH_STANDBY_MAX_AGE'"; return 1; }
  spl_rotate_live_seats
  spl_is_agent_id "${LEASE_ORCH:-}" || { spl_rotate_log - GATE SKIP "no LEASE_ORCH in $LEASE_CONF"; return 0; }
  # the old and the new session may be different vendors (spl_orch_rotate_vendor)
  ROTATE_CLI_KINDS="${ROTATE_CLI_KINDS:-claude grok mistral agy}"
  ROTATE_MIX_JOURNAL="${ROTATE_MIX_JOURNAL:-$LEASE_DIR/rotate.orch.mix.tsv}"
  case "${ROTATE_CMD:-auto}" in
    auto)    spl_orch_rotate_auto ;;
    ack)     spl_rotate_ack_send orch "$LEASE_ORCH" ;;
    abort)   spl_orch_rotate_abort ;;
    handoff) ROTATE_QUIESCE="not run (preview)" spl_rotate_handoff orch "$LEASE_ORCH" preview - ;;
    standby) spl_orch_rotate_standby ;;
    *) do_log "FATAL ROTATE_CMD must be auto, ack, abort, handoff or standby, got: '${ROTATE_CMD:-}'"; return 1 ;;
  esac
}

spl_orch_rotate_auto() {
  local id="$LEASE_ORCH" rid pid age pane why holder new min
  # spec 061 L6 (owner 2026-10-02 21:37Z: the role switch is the rotation's,
  # not a command for him): LEASE_ORCH still a legacy id with a row in the
  # alias table = this rotation switches it (spl_orch_rotate_switch).
  new="$(spl_orch_rotate_new_id "$id")"
  rid="$(spl_rotate_new_rid orch)"
  exec 7>> "$LEASE_DIR/rotate.orch.lock"
  flock -n 7 || { spl_rotate_log "$rid" GATE SKIP "locked"; return 0; }
  # spec 102 4.2: the id lock, so no takeover, lane restart or restore acts
  # on the orchestrator while it rotates (the ack and abort take none: they
  # run inside a rotation)
  local idl=0
  spl_agent_id_lock "$id" do_spl_orch_rotate "$rid" || idl=$?
  (( idl == 0 )) || { spl_rotate_log "$rid" GATE SKIP "id lock: $SPL_ID_LOCK_WHY"; return "$idl"; }
  # a rotation left mid-way is resumed or failed first (FR-003)
  spl_orch_rotate_left "$rid" || return 1
  [[ "$ROTATE_GO" == 1 ]] || return 0
  # a new run: a finished re-seat or refresh in the loaded ctx is not this
  # one's (a resumed run kept them, spl_rotate_ctx_load, and returned above)
  ROTATE_STANDBY="" ROTATE_STANDBY_REFRESH=""
  [[ "$ROTATE" != 0 && "$ROTATE_ORCH" != 0 ]] || { spl_rotate_log "$rid" GATE SKIP "disabled (ROTATE=$ROTATE ROTATE_ORCH=$ROTATE_ORCH)"; return 0; }
  spl_orch_rotate_fenced "$rid" GATE && return 0
  spl_orch_rotate_standby_gate "$rid" "$id" "$new" || return 0
  if [[ "${ROTATE_FORCE:-0}" != 1 ]] && (( $(spl_rotate_uptime) < ROTATE_BOOT_GRACE )); then
    spl_rotate_log "$rid" GATE SKIP "boot ($(spl_rotate_uptime)s < ${ROTATE_BOOT_GRACE}s)"; return 0
  fi
  local -a pids
  mapfile -t pids < <(spl_rotate_pids "$id")
  (( ${#pids[@]} > 0 )) || { spl_rotate_log "$rid" GATE SKIP "absent: no live claude carries $id"; return 0; }
  if (( ${#pids[@]} > 1 )); then
    spl_rotate_log "$rid" GATE SKIP "duplicate: ${#pids[@]} live processes carry $id (pids ${pids[*]})"
    spl_orch_rotate_once "dup.${pids[*]// /_}" "$id" "ROTATION SKIP duplicate: ${#pids[@]} live processes carry $id@$ROTATE_BOX (pids ${pids[*]}); no rotation until one is left"
    return 0
  fi
  pid="${pids[0]}"
  age="$(spl_rotate_age "$pid")"; age="${age:-0}"
  # a standby refresh (spec 060 R8) is aged by its own threshold
  min="${ROTATE_STANDBY_REFRESH:+$ROTATE_ORCH_STANDBY_MAX_AGE}"; min="${min:-$ROTATE_MIN_AGE}"
  if [[ "${ROTATE_FORCE:-0}" != 1 ]] && (( age < min )); then
    spl_rotate_log "$rid" GATE SKIP "young: pid $pid is ${age}s old (< $min)"; return 0
  fi
  pane="$(spl_rotate_pane_of_pid "$pid")"
  [[ -n "$pane" ]] || { spl_rotate_log "$rid" GATE SKIP "absent: pid $pid is in no tmux pane"; return 0; }
  why="$(spl_rotate_stalled "$pane")"
  if [[ -n "$why" ]]; then
    spl_rotate_log "$rid" GATE SKIP "stalled $why"
    spl_orch_rotate_once "stall.$(tr -c 'a-z0-9' '_' <<<"${why,,}")" "$id" "ROTATION SKIP stalled: $id@$ROTATE_BOX pane shows '$why'; a new session would stall too"
    return 0
  fi

  spl_orch_rotate_go "$rid" "$id" "$pid" "$age" "$pane" "$new"
}

# spl_orch_rotate_go RID ID PID AGE PANE NEW: past the gates (auto or
# standby): the dry run's PLAN lines, else QUIESCE .. CLOSE. The successor's
# vendor: spl_orch_rotate_vendor, or the standby's own pick (ROTATE_STANDBY).
spl_orch_rotate_go() {
  local rid="$1" id="$2" pid="$3" age="$4" pane="$5" new="$6"
  ROTATE_RID="$rid" ROTATE_OLD_PID="$pid" ROTATE_OLD_PANE="$pane" ROTATE_NEW_PID="" ROTATE_NEW_PANE="" ROTATE_QUIESCE=""
  ROTATE_OLD_NAME="$(spl_rotate_tmux display-message -p -t "$pane" '#{window_name}' 2>/dev/null || true)"
  ROTATE_HANDOFF="$ROTATE_HANDOFF_DIR/$rid-$id.md"
  [[ -n "${ROTATE_STANDBY:-}" ]] || spl_orch_rotate_vendor
  if [[ "${DRY_RUN:-1}" == 1 ]]; then
    spl_rotate_log "$rid" GATE PLAN "pass: $id pid $pid, ${age}s old, pane $pane '$ROTATE_OLD_NAME'"
    spl_rotate_log "$rid" QUIESCE PLAN "wait ${ROTATE_IDLE_GRACE}s for idle, then Escape, ${ROTATE_ESC_WAIT}s; busy = rotate anyway"
    spl_rotate_log "$rid" HANDOFF PLAN "$ROTATE_HANDOFF"
    [[ -n "$new" ]] && spl_rotate_log "$rid" SWITCH PLAN "$id -> $new: role rename (spool dir, registry, identity, window, dev+prd desks), lease.conf LEASE_ORCH=$new; the successor starts as $new"
    [[ -z "$new" ]] && new="$(spl_rotate_vendor_id "$id")" && [[ -n "$new" ]] &&
      spl_rotate_log "$rid" SWITCH PLAN "$id -> $new: the $ROTATE_KIND successor takes its vendor's id (seat switch: spool dir, links for the other letters, registry, identity, dev+prd desks); lease.conf LEASE_ORCH=$new once its pid shows"
    spl_rotate_log "$rid" SPAWN PLAN "rename $pane -> $(spl_rotate_retiring_name "$id"); $ROTATE_SPAWN $ROTATE_KIND $id $(spl_rotate_workdir "$id" || echo "REFUSED: $(spl_rotate_workdir_why "$id")") <seed> (SPAWN_REUSE_ID=1), the ACK-COMMAND in its first prompt (<rid>-<id>.head.md); adopt the new pid; vendor: $ROTATE_VENDOR_WHY"
    spl_rotate_log "$rid" ACK PLAN "wait ${ROTATE_ACK_TIMEOUT}s for a result on $(spl_rotate_ack_task "$rid") in $SPOOL_ROOT/$id/outbox"
    spl_rotate_log "$rid" RETIRE PLAN "/exit-clean into $pane, TERM after ${ROTATE_EXIT_WAIT}s, KILL after ${ROTATE_TERM_WAIT}s more"
    spl_rotate_log "$rid" CLOSE PLAN "close $pane by pane id; check one process, the lease, the map"
    echo "---- handoff preview ----"
    ROTATE_QUIESCE="not run (dry run)" spl_rotate_handoff orch "$id" "$rid" -
    echo "---- end of preview: DRY_RUN, nothing was touched. Re-run with DRY_RUN=0."
    return 0
  fi
  # SPL-1837: run from inside the pane QUIESCE interrupts = re-run detached
  spl_rotate_detach_if_inside orch "$id" "$pane" || { local dc=$?; return $(( dc == 3 ? 0 : dc )); }
  spl_rotate_run_mark
  spl_orch_rotate_step GATE OK "pid $pid, ${age}s old, pane $pane; successor $ROTATE_KIND: $ROTATE_VENDOR_WHY"
  spl_orch_rotate_run || return 1
}

# spl_orch_rotate_standby_gate RID ID NEW: fleet mode, this machine not the
# orch holder: 1 (logged SKIP) unless a switch is pending. The hub writes the
# holder under the NEW id once the alias exists (c-001@box-desk while
# lease.conf says CLE-001: every rotation skipped); a standby with a switch
# pending switches too, so both boxes move; a failover seat (SPL-2544) of a
# standby box is handed back once claude can act. Spec 060 R8 (owner HUM-10,
# 2026-11-04: "the stand-by orchestrator switch at least on 2h basis"): a
# seat ROTATE_ORCH_STANDBY_MAX_AGE old or more is refreshed in place
# (ROTATE_STANDBY_REFRESH = the holder; the lease stays there); the boot,
# absent, duplicate and stall gates after this one still apply.
spl_orch_rotate_standby_gate() {
  local rid="$1" id="$2" new="$3" holder age
  [[ -n "${LEASE_FLEET:-}" ]] || return 0
  holder="$(spl_orch_rotate_holder)"
  [[ "$holder" != "$id@$ROTATE_BOX" && ( -z "$new" || "$holder" != "$new@$ROTATE_BOX" ) ]] || return 0
  if [[ -n "$new" ]]; then
    spl_rotate_log "$rid" GATE OK "standby (orch lease: ${holder:-none}), but $id -> $new is pending: switching this machine's session"
  elif spl_rotate_failover_due "$id"; then
    spl_rotate_log "$rid" GATE OK "standby (orch lease: ${holder:-none}), but $id is a failover seat and claude can act again: handing it back"
  elif age="$(spl_orch_rotate_seat_age "$id")" && [[ -n "$age" ]] && (( age >= ROTATE_ORCH_STANDBY_MAX_AGE )); then
    ROTATE_STANDBY_REFRESH="${holder:-none}"
    spl_rotate_log "$rid" GATE OK "standby (orch lease: ${holder:-none}), but $id is ${age}s old (>= $ROTATE_ORCH_STANDBY_MAX_AGE): refreshing this machine's session"
  else
    spl_rotate_log "$rid" GATE SKIP "standby (orch lease: ${holder:-none})${age:+, $id is ${age}s old (< $ROTATE_ORCH_STANDBY_MAX_AGE)}"; return 1
  fi
}

# spl_orch_rotate_seat_age ID: the age in seconds of the oldest live process
# carrying ID, nothing when none does.
spl_orch_rotate_seat_age() {
  local p a max=""
  while read -r p; do
    [[ -n "$p" ]] || continue
    a="$(spl_rotate_age "$p")"
    [[ -n "$a" ]] && (( ${max:--1} < a )) && max="$a"
  done < <(spl_rotate_pids "$1")
  echo "$max"
}

# ---- ROTATE_CMD=standby (SPL-2774) --------------------------------------------
# spl_orch_rotate_fenced RID TAG: 0 (logged "TAG SKIP fenced...") while this
# box is fenced or held: spl_wd_fence_why of spl-watchdog.func.sh, the writer
# of <wd>/fenced and held, sourced on first use. Spec 102 10.2: a fenced box
# starts nothing, a role seat's successor included (SPL-6638: one box's
# fence, 2026-11-07, role sessions started at 06:15Z and 06:26Z).
spl_orch_rotate_fenced() {
  local why
  declare -F spl_wd_fence_why >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-watchdog.func.sh"
  why="$(spl_wd_fence_why)" || return 1
  spl_rotate_log "$1" "$2" SKIP "$why"
  return 0
}

# 2026-10-21: the owner moved the orch lease to c-001 on another box (claude)
# and the standby box's rotate.conf to ROTATE_ROLE_VENDOR=claude, but its seat stayed
# g-001 (grok) on its weekly limit menu: the hourly rotation skips a standby
# box (spl_orch_rotate_standby_gate) and the restore never changes a seat's
# CLI. So a failover to sat would land on a dead seat. This path re-seats the
# standby seat on the successor's vendor; the dispatch pair has its own
# (spl_disp_standby_swap, SPL-1777).

# spl_orch_rotate_standby: the gates, then spl_orch_rotate_go. rc 3 = refused
# (no fleet lease, or this machine holds it); 0 = done, planned or skipped.
spl_orch_rotate_standby() {
  local id="$LEASE_ORCH" rid holder was out pid age pane
  rid="$(spl_rotate_new_rid orch)"
  exec 7>> "$LEASE_DIR/rotate.orch.lock"
  flock -n 7 || { spl_rotate_log "$rid" STANDBY SKIP "locked"; return 0; }
  local idl=0
  spl_agent_id_lock "$id" do_spl_orch_rotate "$rid" || idl=$?
  (( idl == 0 )) || { spl_rotate_log "$rid" STANDBY SKIP "id lock: $SPL_ID_LOCK_WHY"; return "$idl"; }
  spl_orch_rotate_left "$rid" || return 1
  [[ "$ROTATE_GO" == 1 ]] || return 0
  # a finished re-seat or refresh in the loaded ctx is not this run's; a
  # guard only: the re-seat below sets ROTATE_STANDBY again for its go
  ROTATE_STANDBY="" ROTATE_STANDBY_REFRESH=""
  [[ "$ROTATE" != 0 && "$ROTATE_ORCH" != 0 ]] || { spl_rotate_log "$rid" STANDBY SKIP "disabled (ROTATE=$ROTATE ROTATE_ORCH=$ROTATE_ORCH)"; return 0; }
  spl_orch_rotate_fenced "$rid" STANDBY && return 0
  holder="$(spl_orch_rotate_holder)"
  local sb=0
  spl_orch_rotate_standby_box "$rid" "$holder" || sb=$?
  (( sb == 0 )) || return $(( sb == 3 ? 3 : 0 ))
  was="$(spl_rotate_id_kind "$id")"
  out="$(spl_orch_rotate_seat_out "$was")"
  spl_orch_rotate_vendor
  spl_orch_rotate_standby_due "$rid" "$id" "$was" "$out" || return 0
  local -a pids
  mapfile -t pids < <(spl_rotate_pids "$id")
  (( ${#pids[@]} == 1 )) || { spl_rotate_log "$rid" STANDBY SKIP "$([[ ${#pids[@]} == 0 ]] && echo "absent: no live process carries $id" || echo "duplicate: ${#pids[@]} live processes carry $id (pids ${pids[*]})"); nothing to re-seat"; return 0; }
  pid="${pids[0]}"; age="$(spl_rotate_age "$pid")"; age="${age:-0}"
  pane="$(spl_rotate_pane_of_pid "$pid")"
  [[ -n "$pane" ]] || { spl_rotate_log "$rid" STANDBY SKIP "absent: pid $pid is in no tmux pane"; return 0; }
  ROTATE_VENDOR_WHY="standby (orch lease: $holder), $id runs $was${out:+ and cannot act ($out)}; successor $ROTATE_VENDOR_WHY"
  spl_rotate_log "$rid" STANDBY "$([[ "${DRY_RUN:-1}" == 1 ]] && echo PLAN || echo OK)" "$id ($was, pid $pid) -> $ROTATE_KIND; the fleet orch lease stays $holder"
  ROTATE_STANDBY="$holder" spl_orch_rotate_go "$rid" "$id" "$pid" "$age" "$pane" "$(spl_orch_rotate_new_id "$id")"
}

# spl_orch_rotate_standby_box RID HOLDER: 0 on a standby box; 3 (logged
# REFUSED) with no fleet lease or when this machine holds it: the hourly auto
# rotation owns that seat. No fresh holder: SKIP, 1 (the lease is moving).
spl_orch_rotate_standby_box() {
  if [[ -z "${LEASE_FLEET:-}" ]]; then
    spl_rotate_log "$1" STANDBY REFUSED "no LEASE_FLEET: this machine is its own orch holder, the auto rotation owns its seat"; return 3
  fi
  if [[ -z "$2" ]]; then
    spl_rotate_log "$1" STANDBY SKIP "no fresh orch lease holder in $LEASE_FILE.orch: not a standby box now"; return 1
  fi
  if [[ "${2#*@}" == "$ROTATE_BOX" ]]; then
    spl_rotate_log "$1" STANDBY REFUSED "this machine holds the orch lease ($2): the auto rotation (ROTATE_CMD=auto) owns its seat"; return 3
  fi
  return 0
}

# spl_orch_rotate_seat_out VENDOR: why VENDOR cannot act here (the watchdog
# S2 verdicts: spl_rotate_grok_out, spl_rotate_claude_out), nothing when it can.
spl_orch_rotate_seat_out() {
  case "$1" in
    grok) spl_rotate_grok_out ;;
    claude) spl_rotate_claude_out ;;
  esac
  return 0
}

# spl_orch_rotate_standby_due RID ID WAS OUT: 0 when the seat is re-seated:
# the successor's vendor (ROTATE_KIND) differs from WAS, and ROTATE_ROLE_VENDOR
# named it or the seat cannot act (OUT). A lane-mix pick alone never churns
# an able standby seat. 1 = no-op, logged SKIP.
spl_orch_rotate_standby_due() {
  if [[ "$ROTATE_KIND" == "$3" ]]; then
    spl_rotate_log "$1" STANDBY SKIP "$2 runs $3${4:+ and cannot act ($4)}, the successor would be $3 too ($ROTATE_VENDOR_WHY): nothing to re-seat"; return 1
  fi
  if [[ -z "${ROTATE_ROLE_VENDOR:-}" && -z "$4" ]]; then
    spl_rotate_log "$1" STANDBY SKIP "$2 ($3) can act and ROTATE_ROLE_VENDOR is unset ($ROTATE_VENDOR_WHY): the seat keeps its vendor"; return 1
  fi
  return 0
}

# spl_orch_rotate_vendor -> ROTATE_KIND, ROTATE_VENDOR_WHY: the successor's
# vendor. Owner HUM-10 (msgs a1e5c678, ff1baf01) made orchestrating a task
# kind, cnf agent_split_by_kind.orchestration. ROTATE_ORCH_SPLIT=0 (default):
# claude, the rule before it; the FIRST rotation to another vendor waits for
# the holder to set 1. With 1: do_spl_lane_mix LANE_MIX_KIND=orchestration
# over ROTATE_MIX_JOURNAL (the role rotations only, registry rows, so the
# split is measured over role seats, not lanes); lane-mix already moves a
# vendor that is out to the backup, then agy, grok, claude, and names why. No
# pick (hold, no answer) or a vendor outside claude/grok/agy/mistral = claude.
# A non-claude pick the fleet lease would not count as the holder
# (spl_rotate_lease_sees) = claude: the role would lose its lease.
# ROTATE_ROLE_VENDOR, when set, decides first (spl_rotate_role_vendor); a
# seat an in-place failover moved before that (spl_rotate_failover_vendor).
# A claude or grok pick at or over its weekly mark on this box goes to the
# other one when it can act (spl_rotate_weekly_first, SPL-5697).
spl_orch_rotate_vendor() {
  _spl_orch_rotate_pick
  spl_rotate_weekly_first
}

_spl_orch_rotate_pick() {
  local out pick why
  ROTATE_KIND=claude
  spl_rotate_failover_vendor "$LEASE_ORCH" && return 0
  spl_rotate_role_vendor orch && return 0
  if [[ "${ROTATE_ORCH_SPLIT:-0}" != 1 ]]; then
    ROTATE_VENDOR_WHY="ROTATE_ORCH_SPLIT=0: claude"; return 0
  fi
  out="$(env LANE_MIX_KIND=orchestration LANE_MIX_REGISTRY="$ROTATE_MIX_JOURNAL" timeout "${ROTATE_SRC_TIMEOUT:-120}" "$ROTATE_RUN" -a do_spl_lane_mix 2>&1 7>&- 8>&- 9>&-)" || true
  pick="$(grep -m1 -oE '^pick=[a-z]+' <<<"$out" | cut -d= -f2 || true)"
  why="$(grep -m1 -oE 'reason=.*' <<<"$out" | cut -c8-200 || true)"
  # agy may take orchestration work (owner t1 bc110159, msgs 6bc5e849,
  # bc0967de, SPL-7604); the lease check below still guards it. qwen never.
  case "$pick" in
    claude|grok|agy|mistral) ;;
    *) ROTATE_VENDOR_WHY="lane-mix orchestration gave '${pick:-no pick}': claude"; return 0 ;;
  esac
  if [[ "$pick" == grok ]] && out="$(spl_rotate_grok_out)" && [[ -n "$out" ]]; then
    ROTATE_VENDOR_WHY="lane-mix orchestration picked grok, but grok is on its limit ($out): claude"
    return 0
  fi
  if [[ "$pick" != claude ]] && ! spl_rotate_lease_sees "$pick"; then
    ROTATE_VENDOR_WHY="lane-mix orchestration picked $pick ($why), but the fleet lease does not count a $pick process as the holder: claude"
    return 0
  fi
  ROTATE_KIND="$pick" ROTATE_VENDOR_WHY="lane-mix orchestration: $pick ($why)"
}

# spl_orch_rotate_journal: one registry row per rotation made under the split
# ("<rid> <vendor> <pane> <id> <ts> orchestration"), the window lane-mix reads.
spl_orch_rotate_journal() {
  [[ "${ROTATE_ORCH_SPLIT:-0}" == 1 ]] || return 0
  printf '%s\t%s\t%s\t%s\t%s\torchestration\n' "$ROTATE_RID" "$ROTATE_KIND" "$ROTATE_NEW_PANE" "$LEASE_ORCH" "$(date -u +%Y%m%dT%H%M%SZ)" \
    >> "$ROTATE_MIX_JOURNAL" 2>/dev/null || true
}

# The new id of a legacy LEASE_ORCH (spec 061 L6), from this machine's alias
# table; nothing when it is already a new id or has no row.
spl_orch_rotate_new_id() {
  [[ "$1" =~ ^(CLE|GRK|AGY|QWN)-[0-9]+$ ]] || return 0
  awk -F'\t' -v id="$1" '$1 == id && $2 ~ /^[acgmq]-[0-9][0-9][0-9]$/ {print $2; exit}' "$SPOOL_ROOT/agent-id-aliases.tsv" 2>/dev/null
}

# spl_orch_rotate_switch OLD: the role switch of do_spl_role_id_switch, done
# by the rotation (owner, 2026-10-02 21:37Z): agent-id-rename --roles (spool
# dir, registry, identity, the window, the dev+prd desks), then lease.conf
# LEASE_ORCH=<new>. Sets LEASE_ORCH and ROTATE_SWITCH_FROM; ROTATE_RENAME
# replaces the rename in tests. Non-zero = nothing in lease.conf changed.
spl_orch_rotate_switch() {
  local old="$1" new out
  new="$(spl_orch_rotate_new_id "$old")"
  out="$(${ROTATE_RENAME:-bash "$ROTATE_FEAT/scripts/agent-id-rename.sh"} --apply --roles --desk-envs "${ROTATE_SWITCH_DESK_ENVS-dev prd}" "$old" 2>&1)" ||
    { ROTATE_ERR="the rename $old -> $new failed: $(tr '\n' ' ' <<<"$out" | cut -c1-300)"; return 1; }
  spl_lease_conf_flip "$LEASE_CONF" "$ROTATE_RID" LEASE_ORCH "$old" "$new" ||
    { ROTATE_ERR="lease.conf did not take LEASE_ORCH=$new"; return 1; }
  ROTATE_SWITCH_FROM="$old" LEASE_ORCH="$new"
  spl_orch_rotate_step SWITCH OK "$old -> $new: $(grep -c '^DO ' <<<"$out") rename step(s), lease.conf LEASE_ORCH=$new"
}

# The orch fleet lease holder as this machine mirrors it, when fresh.
spl_orch_rotate_holder() {
  local h t
  [[ -s "$LEASE_FILE.orch" ]] || return 0
  read -r h t < "$LEASE_FILE.orch"
  [[ "$t" =~ ^[0-9]+$ ]] && (( $(date +%s) - t <= ${LEASE_STALE:-180} )) && echo "$h"
  return 0
}

# One note per distinct condition (FR-009, FR-010), to the orchestrator.
spl_orch_rotate_once() {
  local mark="$LEASE_DIR/rotate.orch.told.$1"
  [[ -e "$mark" ]] && return 0
  rm -f "$LEASE_DIR"/rotate.orch.told.* 2>/dev/null || true
  touch "$mark"
  spl_rotate_note "$2" orch-rotate "$3"
}

# Record the phase (log + .state + ctx).
spl_orch_rotate_step() {
  ROTATE_PHASE="$1"
  spl_rotate_ctx_save orch
  spl_rotate_log "$ROTATE_RID" "$1" "$2" "${3:-}"
}

# QUIESCE -> HANDOFF -> SPAWN, then on.
spl_orch_rotate_run() {
  local id="$LEASE_ORCH" seed
  ROTATE_QUIESCE="$(spl_rotate_quiesce "$ROTATE_OLD_PANE")"
  spl_orch_rotate_step QUIESCE "$([[ "$ROTATE_QUIESCE" == busy-rotated ]] && echo WAIT || echo OK)" "$ROTATE_QUIESCE"

  mkdir -p "$ROTATE_HANDOFF_DIR" 2>/dev/null || true
  spl_rotate_handoff_prune
  spl_rotate_handoff orch "$id" "$ROTATE_RID" "$ROTATE_HANDOFF"
  chmod 0640 "$ROTATE_HANDOFF" 2>/dev/null || true
  seed="$ROTATE_HANDOFF_DIR/$ROTATE_RID-$id.seed.md"
  spl_orch_rotate_seed "$seed"
  chmod 0640 "$seed" 2>/dev/null || true
  spl_orch_rotate_step HANDOFF OK "$ROTATE_HANDOFF ($(wc -l < "$ROTATE_HANDOFF") lines)"

  ROTATE_SWITCH_FROM="" ROTATE_SWITCH_TO=""
  local new
  if [[ -n "$(spl_orch_rotate_new_id "$id")" ]]; then
    spl_orch_rotate_switch "$id" || { spl_orch_rotate_fail SWITCH "$ROTATE_ERR"; return 1; }
    id="$LEASE_ORCH"
    sed -i "s/\b$ROTATE_SWITCH_FROM\b/$id/g" "$seed" 2>/dev/null || true
  elif new="$(spl_rotate_vendor_id "$id")" && [[ -n "$new" ]]; then
    # SPL-1685: the dirs move BEFORE the spawn (it reuses <spool>/<new>);
    # lease.conf follows once the new session ACKED (spl_orch_rotate_flip,
    # SPL-1820), so the old pid keeps the role until then
    spl_rotate_seat_switch "$id" "$new" || { spl_orch_rotate_fail SWITCH "$ROTATE_ERR"; return 1; }
    ROTATE_SWITCH_FROM="$id" ROTATE_SWITCH_TO="$new"
    spl_orch_rotate_step HANDOFF OK "seat switch $id -> $new ($ROTATE_SWITCH_OUT): the $ROTATE_KIND successor starts as $new"
    id="$new"
    sed -i "s/\b$ROTATE_SWITCH_FROM\b/$id/g" "$seed" 2>/dev/null || true
  fi
  if ! spl_rotate_spawn_head "$id" "$seed" "$(spl_orch_rotate_ack_cmd)"; then
    spl_orch_rotate_fail SPAWN "$ROTATE_ERR"; return 1
  fi
  spl_orch_rotate_journal
  spl_orch_rotate_step SPAWN OK "new pid $ROTATE_NEW_PID pane $ROTATE_NEW_PANE ($ROTATE_KIND); old window $(spl_rotate_retiring_name "$id")"
  spl_orch_rotate_from_spawn || return 1
}

spl_orch_rotate_from_spawn() {
  local rc=0
  spl_orch_rotate_step ACK WAIT "up to ${ROTATE_ACK_TIMEOUT}s for $(spl_rotate_ack_task "$ROTATE_RID")"
  spl_rotate_ack_wait "$LEASE_ORCH" "$ROTATE_RID" "$ROTATE_ACK_TIMEOUT" || rc=$?
  case "$rc" in
    0) ;;
    2) spl_orch_rotate_fail ACK "the new session (pid $ROTATE_NEW_PID) ended before it acked"; return 1 ;;
    *) spl_orch_rotate_fail ACK "no ack within ${ROTATE_ACK_TIMEOUT}s"; return 1 ;;
  esac
  spl_orch_rotate_step ACK OK "acked by pid $ROTATE_NEW_PID"
  spl_orch_rotate_from_ack || return 1
}

# spl_orch_rotate_flip: SPL-1685, lease.conf LEASE_ORCH=<ROTATE_SWITCH_TO>
# once the new session ACKED, never before (SPL-1820: flipped at SPAWN OK, a
# grok successor stuck on its limit menu carried the role through the whole
# ack wait and the fleet orch lease fell to the other box). Idempotent, so a
# resume flips it too. Non-zero = lease.conf did not take it, ROTATE_ERR.
spl_orch_rotate_flip() {
  [[ -n "${ROTATE_SWITCH_TO:-}" && "$LEASE_ORCH" != "$ROTATE_SWITCH_TO" ]] || return 0
  spl_rotate_conf_flip LEASE_ORCH "$LEASE_ORCH" "$ROTATE_SWITCH_TO" || return 1
  spl_rotate_log "$ROTATE_RID" SWITCH OK "lease.conf LEASE_ORCH=$LEASE_ORCH: pid $ROTATE_NEW_PID carries it"
}

# spl_orch_rotate_unswitch: a failed switching rotation puts lease.conf back
# to ROTATE_SWITCH_FROM and, for a seat switch (ROTATE_SWITCH_TO), the seat's
# spool dir too. Sets LEASE_ORCH; what it did in ROTATE_UNSWITCH_WHY.
spl_orch_rotate_unswitch() {
  ROTATE_UNSWITCH_WHY=""
  [[ -n "${ROTATE_SWITCH_FROM:-}" ]] || return 0
  if [[ "$LEASE_ORCH" != "$ROTATE_SWITCH_FROM" ]]; then
    spl_lease_conf_flip "$LEASE_CONF" "$ROTATE_RID-unswitch" LEASE_ORCH "$LEASE_ORCH" "$ROTATE_SWITCH_FROM" 2>/dev/null || true
    ROTATE_UNSWITCH_WHY+="; lease.conf LEASE_ORCH back to $ROTATE_SWITCH_FROM"
  fi
  if [[ -z "${ROTATE_SWITCH_TO:-}" ]]; then
    ROTATE_UNSWITCH_WHY+=" (the renamed dirs stay, the old id links to them)"
  elif spl_rotate_seat_switch "$ROTATE_SWITCH_TO" "$ROTATE_SWITCH_FROM"; then
    ROTATE_UNSWITCH_WHY+="; seat switch back $ROTATE_SWITCH_TO -> $ROTATE_SWITCH_FROM"
  else
    ROTATE_UNSWITCH_WHY+="; the seat switch back FAILED ($ROTATE_ERR), $ROTATE_SWITCH_FROM links to $ROTATE_SWITCH_TO"
  fi
  LEASE_ORCH="$ROTATE_SWITCH_FROM"
}

spl_orch_rotate_from_ack() {
  spl_orch_rotate_flip || { spl_orch_rotate_fail SWITCH "$ROTATE_ERR"; return 1; }
  spl_orch_rotate_step RETIRE WAIT "/exit-clean into $ROTATE_OLD_PANE (pid $ROTATE_OLD_PID)"
  if ! spl_rotate_retire "$ROTATE_OLD_PANE" "$ROTATE_OLD_PID"; then
    spl_orch_rotate_step RETIRE FAIL "pid $ROTATE_OLD_PID survived SIGKILL; the duplicate gate refuses until a human clears it"
    spl_rotate_alert orch "$ROTATE_RID" RETIRE "old pid $ROTATE_OLD_PID survived SIGKILL"
    return 1
  fi
  spl_orch_rotate_step RETIRE OK "pid $ROTATE_OLD_PID gone"
  spl_orch_rotate_close
}

# CLOSE (FR-017): the retiring window by pane id when /exit-clean's own
# close has not run, then the three checks, then DONE + a result note.
spl_orch_rotate_close() {
  local id="$LEASE_ORCH" n lp mp holder rung warn=""
  if spl_rotate_tmux display-message -p -t "$ROTATE_OLD_PANE" '#{pane_id}' >/dev/null 2>&1; then
    spl_rotate_tmux kill-window -t "$ROTATE_OLD_PANE" 2>/dev/null || true
  fi
  n="$(spl_rotate_pids "$id" | grep -c . || true)"
  [[ "$n" == 1 ]] || warn+=" processes=$n"
  lp="$(spl_lease_agent_pid "$id")"
  [[ "$lp" == "$ROTATE_NEW_PID" ]] || warn+=" lease-pid=${lp:-none}"
  # a standby re-seat (ROTATE_CMD=standby) or refresh (spec 060 R8) leaves
  # the lease on the holder's box
  if [[ -n "${LEASE_FLEET:-}" && -z "${ROTATE_STANDBY:-}${ROTATE_STANDBY_REFRESH:-}" ]]; then
    holder="$(spl_orch_rotate_holder)"
    [[ "$holder" == "$id@$ROTATE_BOX" ]] || warn+=" lease-moved(${holder:-none})"
  fi
  mp="$(spl_rotate_ai pane-of "$id" 2>/dev/null || true)"
  [[ "$mp" == "$ROTATE_NEW_PANE" ]] || warn+=" map=${mp:-none}"
  # a doorbell that rang the old pane after the handoff rings the new one (SPL-5523)
  rung="$(spl_rotate_reping "$id")"
  # a seat switch: the old id's identity record must not outlive its process,
  # or the watchdog (agents/*.json) would bring the old id back
  if [[ -n "${ROTATE_SWITCH_TO:-}" && -e "$SPOOL_ROOT/agents/$ROTATE_SWITCH_FROM.json" ]] &&
     [[ -z "$(spl_rotate_pids "$ROTATE_SWITCH_FROM")" ]]; then
    spl_rotate_ai retire "$ROTATE_SWITCH_FROM" "$ROTATE_RID" >/dev/null 2>&1 || warn+=" identity-$ROTATE_SWITCH_FROM-kept"
  fi
  [[ -z "${ROTATE_SWITCH_TO:-}" ]] || spl_rotate_lane_left "$ROTATE_SWITCH_FROM"
  spl_orch_rotate_step CLOSE "$([[ -z "$warn" ]] && echo OK || echo WAIT)" "old window closed; checks:${warn:- one process, lease follows pid $ROTATE_NEW_PID, map -> $ROTATE_NEW_PANE}; inbox rung again: ${rung:-0}"
  spl_lease_log "ROTATE orch $id $ROTATE_RID: pid $ROTATE_OLD_PID -> $ROTATE_NEW_PID"
  spl_orch_rotate_step DONE OK "$id@$ROTATE_BOX is pid $ROTATE_NEW_PID in $ROTATE_NEW_PANE"
  spl_rotate_note "$id" "$(spl_rotate_ack_task "$ROTATE_RID")" \
    "ROTATION DONE $ROTATE_RID: you are $id@$ROTATE_BOX (pid $ROTATE_NEW_PID); old pid $ROTATE_OLD_PID retired; quiesce $ROTATE_QUIESCE; handoff $ROTATE_HANDOFF ($(wc -l < "$ROTATE_HANDOFF" 2>/dev/null || echo 0) lines); $(find "$SPOOL_ROOT/$id/inbox" -maxdepth 1 -name '*.json' 2>/dev/null | wc -l) unread in the inbox." result
  return 0
}

# A failure before RETIRE (owner D2): the old session keeps the role, the
# new one is closed, ALERT; after an ack timeout the old pane is told where
# the handoff is (FR-014). Returns 0; the caller returns 1.
spl_orch_rotate_fail() {
  local phase="$1" reason="$2"
  spl_orch_rotate_unswitch
  reason+="$ROTATE_UNSWITCH_WHY"
  spl_rotate_restore "$LEASE_ORCH" "$ROTATE_OLD_PANE" "$ROTATE_NEW_PANE"
  spl_rotate_lane_left "${ROTATE_SWITCH_TO:-}"
  # the old window was gone before SPAWN renamed it (SPL-2898 fix E): no
  # alert, no "old session kept"; the S3 restart brings the seat back
  if [[ "$phase" == SPAWN && -n "${ROTATE_OLD_GONE:-}" ]]; then
    spl_rotate_gone_end orch
    spl_rotate_note "$(spl_rotate_lease_to "${LEASE_FILE:-$LEASE_DIR/lease}")" "$(spl_rotate_ack_task "$ROTATE_RID")" \
      "**orch-rotate@$ROTATE_BOX**: rotation $ROTATE_RID of $LEASE_ORCH: the old session (pid $ROTATE_OLD_PID) was already gone at SPAWN: $ROTATE_ERR. Nothing spawned, no alert; the S3 restart brings the seat back."
    return 0
  fi
  spl_orch_rotate_step FAIL FAIL "$phase: $reason; the old session (pid $ROTATE_OLD_PID) keeps the role"
  spl_rotate_alert orch "$ROTATE_RID" "$phase" "$reason"
  if [[ "$phase" == ACK ]] && spl_rotate_alive "$ROTATE_OLD_PID"; then
    spl_rotate_tmux send-keys -t "$ROTATE_OLD_PANE" -l \
      "Rotation $ROTATE_RID failed; you keep the role. Read $ROTATE_HANDOFF for anything you were interrupted on." 2>/dev/null || true
    sleep 1
    spl_rotate_tmux send-keys -t "$ROTATE_OLD_PANE" Enter 2>/dev/null || true
  fi
  return 0
}

# spl_orch_rotate_left RID: a rotation left mid-way (the ctx in flight) is
# resumed (FR-003), or, when its run is gone before SPAWN (spl_rotate_stale)
# and no boot cut it off (the resume ends that: ABORT BOOT),
# ended as STALE so this run starts clean (SPL-1837). ROTATE_GO=1: the caller
# gates afresh; 0: it is done (rc 1 = the resume failed).
spl_orch_rotate_left() {
  ROTATE_GO=1
  spl_rotate_ctx_load orch && [[ -n "$ROTATE_PHASE" && "$ROTATE_PHASE" != DONE && "$ROTATE_PHASE" != FAIL && "$ROTATE_PHASE" != ABORT ]] || return 0
  if ! spl_rotate_booted_after "$ROTATE_RID" >/dev/null && spl_rotate_stale; then
    [[ "${DRY_RUN:-1}" == 1 ]] || { spl_orch_rotate_stale; return 0; }
    ROTATE_GO=0; spl_rotate_log "$ROTATE_RID" ABORT PLAN "STALE at $ROTATE_PHASE: its run is gone, nothing spawned; a new rotation starts"; return 0
  fi
  ROTATE_GO=0
  if [[ "${DRY_RUN:-1}" == 1 ]]; then spl_rotate_log "$ROTATE_RID" RESUME PLAN "from $ROTATE_PHASE"; return 0; fi
  spl_rotate_run_alive && { spl_rotate_log "$1" GATE SKIP "rotation $ROTATE_RID is still run by pid $ROTATE_RUN_PID"; return 0; }
  spl_rotate_run_mark
  spl_orch_rotate_resume || return 1
}

# spl_orch_rotate_stale: the ctx of a run that is gone before its SPAWN
# (spl_rotate_stale): a switched lease.conf goes back, the old window gets
# its name back, the ctx goes; no FAIL, no alert. The caller gates afresh
# under its own rid (SPL-1837).
spl_orch_rotate_stale() {
  local why="run pid ${ROTATE_RUN_PID:-unknown} is gone"
  spl_orch_rotate_unswitch
  why+="$ROTATE_UNSWITCH_WHY"
  [[ -n "${ROTATE_OLD_PANE:-}" && -n "${ROTATE_OLD_NAME:-}" ]] && spl_rotate_restore "$LEASE_ORCH" "$ROTATE_OLD_PANE" ""
  spl_rotate_log "$ROTATE_RID" ABORT STALE "at $ROTATE_PHASE: $why, nothing was spawned; ctx removed, no alert, a new rotation starts"
  rm -f "$LEASE_DIR/rotate.orch.ctx"
}

# A rotation left mid-way (FR-003): continue from what can be checked.
spl_orch_rotate_resume() {
  local old=0 new=0 why
  # a reboot cut it off: no FAIL blocker, a switched lease.conf goes back,
  # the ctx goes, the next run gates afresh (as spl_disp_rotate_resume)
  if why="$(spl_rotate_booted_after "$ROTATE_RID")"; then
    spl_orch_rotate_unswitch
    why+="$ROTATE_UNSWITCH_WHY"
    spl_rotate_log "$ROTATE_RID" ABORT BOOT "interrupted by boot at $ROTATE_PHASE: $why; ctx removed, no alert"
    rm -f "$LEASE_DIR/rotate.orch.ctx"
    return 0
  fi
  spl_rotate_alive "$ROTATE_OLD_PID" && old=1
  [[ -n "$ROTATE_NEW_PID" ]] && spl_rotate_alive "$ROTATE_NEW_PID" && new=1
  spl_rotate_log "$ROTATE_RID" RESUME OK "from $ROTATE_PHASE (old alive=$old, new alive=$new)"
  case "$ROTATE_PHASE:$old$new" in
    SPAWN:11|ACK:11)    spl_orch_rotate_from_spawn || return 1 ;;
    RETIRE:11)          spl_orch_rotate_from_ack || return 1 ;;
    RETIRE:01|CLOSE:01|ACK:01)
      spl_orch_rotate_flip || spl_rotate_log "$ROTATE_RID" SWITCH FAIL "$ROTATE_ERR"
      spl_orch_rotate_close ;;
    *:10|GATE:*|QUIESCE:*|HANDOFF:*) spl_orch_rotate_fail "$ROTATE_PHASE" "resumed with no live new session"; return 1 ;;
    *) spl_orch_rotate_step FAIL FAIL "resumed at $ROTATE_PHASE with neither session alive - nothing acts as $LEASE_ORCH here"
       spl_rotate_alert orch "$ROTATE_RID" "$ROTATE_PHASE" "neither session alive" "" seat-down; return 1 ;;
  esac
}

# ROTATE_CMD=abort (FR-091): the current phase's failure path.
spl_orch_rotate_abort() {
  exec 7>> "$LEASE_DIR/rotate.orch.lock"
  if ! spl_rotate_ctx_load orch || [[ -z "$ROTATE_PHASE" || "$ROTATE_PHASE" == DONE || "$ROTATE_PHASE" == FAIL || "$ROTATE_PHASE" == ABORT ]]; then
    echo "no orch rotation in flight"; return 0
  fi
  [[ "${DRY_RUN:-1}" == 1 ]] && { spl_rotate_log "$ROTATE_RID" ABORT PLAN "at $ROTATE_PHASE: restore the old session, close the new one"; return 0; }
  if [[ "$ROTATE_PHASE" == RETIRE || "$ROTATE_PHASE" == CLOSE ]]; then
    spl_rotate_log "$ROTATE_RID" ABORT FAIL "at $ROTATE_PHASE the old session is already being retired: nothing to restore"; return 1
  fi
  spl_rotate_restore "$LEASE_ORCH" "$ROTATE_OLD_PANE" "$ROTATE_NEW_PANE"
  spl_orch_rotate_step ABORT ABORT "at $ROTATE_PHASE by hand; the old session (pid $ROTATE_OLD_PID) keeps the role"
}

# The ack the new session runs, as its seed and its first prompt state it.
spl_orch_rotate_ack_cmd() {
  echo "cd $PROJ_PATH && sudo -u ${SPOOL_BOX_USER:-$USER} env SPOOL_ROOT=$SPOOL_ROOT ROTATE_CMD=ack ROTATE_ID=$ROTATE_RID ./run -a do_spl_orch_rotate"
}

# The seed (FR-040): the role, the rotation line, the standing rules.
spl_orch_rotate_seed() {
  local id="$LEASE_ORCH" as="${SPOOL_BOX_USER:-$USER}" inbox ack
  inbox="cd $PROJ_PATH && sudo -u $as env SPOOL_ROOT=$SPOOL_ROOT ./run -a do_spl_orch_inbox"
  ack="$(spl_orch_rotate_ack_cmd)"
  cat > "$1" <<EOF
# Brief: you are the orchestrator $id@$ROTATE_BOX (rotation $ROTATE_RID)

You are the new $id@$ROTATE_BOX, rotated at $ROTATE_RID. Read $ROTATE_HANDOFF, then run \`$inbox\`, then run \`$ack\`. Do not greet; post nothing about the rotation.

This is not a coding task and it has no end. The hourly rotation (spec 060)
replaced the previous $id session with you: same id, same inbox, same asks,
same lease. The previous session is closed right after your ack; without the
ack you are closed instead and it keeps the role.

1. Your role: $ROTATE_SPEC section 1 (orchestrator), 1.2 (rotation),
   4.1 (fleet lease) and 4.3 (asks).
2. The handoff: $ROTATE_HANDOFF - what the previous session was doing when
   it was stopped (its screen, open asks, last hour of outbox, unread inbox,
   lanes, hold notes, the tail of its transcript). Pick up what it left.
   $(spl_rotate_screen_rule)
   $(spl_rotate_stop_rule)
3. The inbox: $inbox
4. The ack, exactly:
ACK-COMMAND: $ack
5. Standing rules: agents run as the agent user only; one agent = one small
   task; the memory files named in the handoff section 9.
6. The orchestrator never runs terraform itself: $ROTATE_SPEC section 1.4.
7. BLOCKED lines: collect every agent's 'BLOCKED BY <X> IN <...>, BECAUSE <...>'
   line; nobody stays blocked over 4 h: $ROTATE_SPEC section 1.
8. Cluster and box orchestrator (owner PRIO-01, 2026-12-18): $ROTATE_SPEC
   section 1.5. You are the box orchestrator of your own box: keep every seat
   on it running smoothly at the load band set in the preferences, filled to
   the max.
   $(spl_rotate_load_rule)
   The first box of LEASE_PRIORITY_ORCH is the default cluster
   orchestrator (the 'orch' lease holder; the next boxes its failover): it sees the whole fleet, places lanes
   across the boxes, handles network and infra. Never code: decide who does
   what and delegate; spawn as many agents as the resources allow.

$(spl_rotate_open_takes_seed)
EOF
}
