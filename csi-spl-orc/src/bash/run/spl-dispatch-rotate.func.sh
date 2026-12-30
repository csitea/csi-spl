#!/bin/bash
#------------------------------------------------------------------------------
# @description The hourly dispatcher rotation (spec 060 section 4.3, owner
# @description 2026-10-02): CLE-002 (master) and then CLE-003 (failover) each
# @description get a FRESH session under the SAME id, so no dispatcher carries
# @description an ever larger context. The ids never swap roles (lease.conf is
# @description never written). Mechanical (FR-001): every step reads files,
# @description /proc, tmux or a run action, and nothing calls a model; one line
# @description per step in <spool root>/dispatch/rotate.log, the phase in
# @description rotate.dispatch.state / .ctx (resumable, FR-003; a ctx whose run
# @description is gone before SPAWN starts clean, ABORT STALE, no alert; a run
# @description from inside a pane it quiesces re-runs itself detached: SPL-1837). The shared
# @description pieces are spl-rotate-lib.func.sh (CLE-77939).
# @description   GATE     switch, lease.conf, this
# @description            machine holds the dispatch lease (FR-044; a standby box only replaces a
# @description            seat whose vendor is out, watchdog S2 limit/auth/login: SPL-1777, SPL-8390), boot grace, the last rotation and
# @description            the master at least ROTATE_DISPATCH_MIN_AGE old, no orch
# @description            rotation in flight (FR-051), not stalled (FR-022), the failover
# @description            able to take the lease (SPL-1890: no fresh watchdog HIT, no stall),
# @description            the hub reachable (no fleet.dispatch.hub-down younger than
# @description            LEASE_STALE: GATE SKIP hub-down, SPL-2899 C),
# @description            then the master's id lock (spec 102 4.2; held =
# @description            exit 4), held from HOLD to its CLOSE only; the
# @description            failover's is taken for its REFRESH .. CLOSE (held
# @description            = REFRESH SKIP), a heal's for the ids it starts
# @description   HEAL     a dispatcher with no live process is spawned by
# @description            do_spl_dispatch_setup, nothing else this run (FR-021)
# @description   HOLD     <dir>/rotate.hold names M: the lease loops skip M,
# @description            F takes the lease and acts (FR-023); the lease moved to
# @description            another machine meanwhile = HOLD SKIP standby, no alert (SPL-2899 B)
# @description   QUIESCE, HANDOFF, SPAWN (the old window renamed retiring, a
# @description            new session beside the old one, seeded with the
# @description            dispatcher brief + the rotation line; the handoff
# @description            also arrives as a task in its inbox, FR-026), ACK
# @description            (a result on dispatch-rotate-<rid> in its outbox,
# @description            FR-041), RETIRE (/exit-clean, TERM, KILL), CLOSE
# @description   RELEASE  the hold goes, M takes the lease back (FR-028); kept on an
# @description            able F of a better vendor = RELEASE SKIP vendor rank, no
# @description            alert, no refresh (SPL-2899 F)
# @description   REFRESH  the same for F, without a hold (FR-029)
# @description   DONE     rotate.dispatch.last, a result note to the orchestrator;
# @description            the fresh master re-read first: gone or off the lease =
# @description            DONE FAIL / WAIT and a NOT-healthy note, never OK
# @description A new session that does not start or ack is closed, the OLD one
# @description keeps the role (the hold is removed), and an ask + an owner DM
# @description raise it (owner D2, FR-027, FR-075). Dry run unless DRY_RUN=0.
# @description ROTATE_CMD=heal runs the HEAL step alone, no rotation, every few
# @description minutes from cron (dispatch-rotate-cron.sh --heal): a dispatcher
# @description dead at :23 is back in minutes, not at the next :15.
# @description The 30-min rule (owner 2026-11-04, SPL-4795): the cron runs at :15
# @description and :45, and on a STANDBY box (another machine holds the lease)
# @description each seat at least ROTATE_DISPATCH_MIN_AGE old gets a fresh
# @description session under its own id, QUIESCE .. CLOSE, no hold and no lease
# @description write (spl_disp_standby_refresh); a guard vendor other than the
# @description seat's own = the standby swap (seat switch). ROTATE_CMD=age
# @description prints one line per seat and sends one note per stale set when a
# @description seat is older than ROTATE_DISPATCH_MAX_AGE + ROTATE_DISPATCH_AGE_GRACE.
# @param ROTATE_CMD (optional) - auto (default), heal (HEAL only), age (the seat age check), ack (the new session's ack, with ROTATE_ID), abort (FR-091), handoff (preview)
# @param ROTATE_DISPATCH_MIN_AGE (optional) - s a dispatcher seat runs before a rotation replaces it, default 1200 (the :15/:45 cron keeps seats under 30 min)
# @param ROTATE_DISPATCH_MAX_AGE (optional) - s, the owner's 30 min: ROTATE_CMD=age reports a seat older than this + the grace, default 1800
# @param ROTATE_DISPATCH_AGE_GRACE (optional) - s on top of the max age (a rotation's own run time), default 900
# @param ROTATE_HEAL (optional) - 0 turns ROTATE_CMD=heal off (env > rotate.conf), default 1
# @param ROTATE_HEAL_CONFIRM (optional) - s a dispatcher must stay dead before ROTATE_CMD=heal spawns it, default 20
# @param ROTATE_ID (optional) - with ROTATE_CMD=ack: the rotation id from the seed
# @param ROTATE_FORCE (optional) - 1 skips the age and boot gates
# @param ROTATE_ACK_TIMEOUT (optional) - s, default 600 here (the orchestrator's is 900)
# @param ROTATE_PROMOTE_WAIT (optional) - s for the lease to move to F at HOLD, default 240
# @param ROTATE_RELEASE_WAIT (optional) - s for the lease to come back to M at RELEASE, default 600
# @param ROTATE_SETTLE (optional) - s the fresh master holds the lease before F is refreshed, default 120
# @param ROTATE_SEQ_WAIT (optional) - s to wait for an orch rotation in flight, default 600
# @param ROTATE_HOLD_MAX (optional) - s after which the lease loops ignore a hold, default 1800
# @param ROTATE_ROLE_VENDOR (optional) - claude | grok | agy: the vendor of the fresh
# @param   master AND failover (env or rotate.conf), shared with the orch
# @param   rotation (spl_rotate_role_vendor; agy here only, never the orch,
# @param   SPL-3395); a grok or agy with no CLI, auth or quota, or that the
# @param   lease would not count, = claude, logged; empty (default) = claude
# @param ROTATE_DISP_LOGIN_GRACE (optional) - s a seat sits on a login screen (S2 kind=login) before the standby swap counts it out, default WD_LOGIN_HEAL_GRACE (900); a watchdog ask for a human counts at once
# @param ROTATE_DISP_LOGIN_FRESH (optional) - s an S2 kind=login verdict holds for the standby swap and for the standby refresh's handback to claude, default 604800 (a login does not heal by waiting)
# @param ROTATE_* (optional) - every other knob and switch of spl_rotate_conf (env > rotate.conf > default)
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_dispatch_rotate
# @example DRY_RUN=0 ./run -a do_spl_dispatch_rotate
# @example ROTATE_CMD=abort DRY_RUN=0 ./run -a do_spl_dispatch_rotate
# @example ROTATE_CMD=heal DRY_RUN=0 ./run -a do_spl_dispatch_rotate
# @example ROTATE_CMD=age ./run -a do_spl_dispatch_rotate
#------------------------------------------------------------------------------
declare -F spl_rotate_conf >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-rotate-lib.func.sh"

do_spl_dispatch_rotate() {
  # the dispatchers' ack window is shorter than the orchestrator's (FR-027)
  ROTATE_ACK_TIMEOUT="${ROTATE_ACK_TIMEOUT:-600}"
  spl_rotate_conf || return 1
  spl_rotate_live_seats
  # the old and the new session may be different vendors (ROTATE_ROLE_VENDOR)
  ROTATE_CLI_KINDS="${ROTATE_CLI_KINDS:-claude grok mistral agy}"
  : "${ROTATE_PROMOTE_WAIT:=240}" "${ROTATE_RELEASE_WAIT:=600}" "${ROTATE_SETTLE:=120}" "${ROTATE_SEQ_WAIT:=600}"
  : "${ROTATE_DISPATCH_MIN_AGE:=1200}" "${ROTATE_DISPATCH_MAX_AGE:=1800}" "${ROTATE_DISPATCH_AGE_GRACE:=900}"
  local k
  for k in ROTATE_DISPATCH_MIN_AGE ROTATE_DISPATCH_MAX_AGE ROTATE_DISPATCH_AGE_GRACE ROTATE_RELEASE_WAIT; do
    [[ "${!k}" =~ ^[0-9]+$ ]] || { do_log "FATAL $k must be a whole number, got: '${!k}'"; return 1; }
  done
  spl_is_agent_id "${LEASE_MASTER:-}" && spl_is_agent_id "${LEASE_FAILOVER:-}" &&
     [[ "$LEASE_MASTER" != "$LEASE_FAILOVER" ]] ||
    { spl_rotate_log - GATE SKIP "no master + failover pair in $LEASE_CONF"; return 0; }
  case "${ROTATE_CMD:-auto}" in
    auto)    spl_disp_rotate_auto ;;
    heal)    spl_disp_heal_only ;;
    age)     spl_disp_age_check ;;
    ack)     spl_rotate_ack_send "${ROTATE_ID##*-}" "$(spl_rotate_role_id "${ROTATE_ID##*-}")" ;;
    abort)   spl_disp_rotate_abort ;;
    handoff) ROTATE_QUIESCE="not run (preview)" spl_rotate_handoff master "$LEASE_MASTER" preview - ;;
    *) do_log "FATAL ROTATE_CMD must be auto, heal, age, ack, abort or handoff, got: '${ROTATE_CMD:-}'"; return 1 ;;
  esac
}

# 0 unless ROTATE=0 or ROTATE_DISPATCH=0 (environment, else rotate.conf):
# the rollback switch (FR-090), also read by do_spl_dispatch_check.
spl_dispatch_rotate_on() {
  local k v
  for k in ROTATE ROTATE_DISPATCH; do
    v="${!k:-}"
    [[ -z "$v" ]] && v="$(sed -n "s/^$k=\([01]\)\$/\1/p" "${LEASE_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch}/rotate.conf" 2>/dev/null | tail -1)"
    [[ "$v" == 0 ]] && return 1
  done
  return 0
}

# The boot and young gates of spl_disp_rotate_auto (ROTATE_FORCE=1 skips
# both): 1 = GATE SKIP logged for rotation $1, no rotation this run. The
# last rotation counts as young for half ROTATE_DISPATCH_MIN_AGE only: a
# rotation that ended late (a long ack) must not skip the next :15/:45 run.
spl_disp_rotate_age_gates() {
  local rid="$1" last
  if [[ "${ROTATE_FORCE:-0}" != 1 ]] && (( $(spl_rotate_uptime) < ROTATE_BOOT_GRACE )); then
    spl_rotate_log "$rid" GATE SKIP "boot ($(spl_rotate_uptime)s < ${ROTATE_BOOT_GRACE}s)"; return 1
  fi
  last="$(cat "$LEASE_DIR/rotate.dispatch.last" 2>/dev/null || true)"; [[ "$last" =~ ^[0-9]+$ ]] || last=0
  if [[ "${ROTATE_FORCE:-0}" != 1 ]] && (( $(date +%s) - last < ROTATE_DISPATCH_MIN_AGE / 2 )); then
    spl_rotate_log "$rid" GATE SKIP "young: the last rotation was $(( $(date +%s) - last ))s ago"; return 1
  fi
}

spl_disp_rotate_auto() {
  local m="$LEASE_MASTER" f="$LEASE_FAILOVER" rid mpid fpid age pane why
  rid="$(spl_rotate_new_rid master)"
  exec 7>> "$LEASE_DIR/rotate.dispatch.lock"
  flock -n 7 || { spl_rotate_log "$rid" GATE SKIP "locked"; return 0; }
  spl_disp_rotate_left "$rid" || return $?
  [[ "$ROTATE_GO" == 1 ]] || return 0
  spl_dispatch_rotate_on || { spl_rotate_log "$rid" GATE SKIP "disabled (ROTATE=$ROTATE ROTATE_DISPATCH=$ROTATE_DISPATCH)"; return 0; }
  # FR-044: only the machine that holds the dispatch lease rotates its pair
  # through the lease; a standby seat whose vendor is out is replaced
  # (SPL-1777), any other standby seat is refreshed in place (SPL-4795)
  spl_lease_read
  if spl_lease_remote; then
    local src=0; spl_disp_standby_swap "$rid" || src=$?
    (( src == 3 )) || return "$src"
    # SPL-5684: no refresh while the hub is down (it could only FAIL and alert)
    spl_disp_hub_down "$rid" && return 0
    spl_disp_standby_refresh "$rid"; return $?
  fi
  spl_disp_rotate_age_gates "$rid" || return 0
  spl_disp_wait_orch "$rid" || return 0

  local -a mp fp
  mapfile -t mp < <(spl_rotate_pids "$m"); mapfile -t fp < <(spl_rotate_pids "$f")
  # HEAL (FR-021): never zero dispatchers
  if (( ${#mp[@]} == 0 || ${#fp[@]} == 0 )); then
    spl_disp_heal "$rid" "${#mp[@]}" "${#fp[@]}"; return $?
  fi
  if (( ${#mp[@]} > 1 || ${#fp[@]} > 1 )); then
    spl_rotate_log "$rid" GATE SKIP "duplicate: $m pids ${mp[*]}, $f pids ${fp[*]}"
    spl_disp_once "dup.${mp[*]// /_}.${fp[*]// /_}" "ROTATION SKIP duplicate: $m pids ${mp[*]} / $f pids ${fp[*]} on $ROTATE_BOX; no rotation until one each is left"
    return 0
  fi
  mpid="${mp[0]}"; fpid="${fp[0]}"
  age="$(spl_rotate_age "$mpid")"; age="${age:-0}"
  if [[ "${ROTATE_FORCE:-0}" != 1 ]] && (( age < ROTATE_DISPATCH_MIN_AGE )); then
    spl_rotate_log "$rid" GATE SKIP "young: $m pid $mpid is ${age}s old (< $ROTATE_DISPATCH_MIN_AGE)"; return 0
  fi
  pane="$(spl_rotate_pane_of_pid "$mpid")"
  [[ -n "$pane" ]] || { spl_rotate_log "$rid" GATE SKIP "absent: $m pid $mpid is in no tmux pane"; return 0; }
  why="$(spl_rotate_stalled "$pane")"
  if [[ -n "$why" ]]; then
    spl_rotate_log "$rid" GATE SKIP "stalled $why"
    spl_disp_once "stall.$(tr -c 'a-z0-9' '_' <<<"${why,,}")" "ROTATION SKIP stalled: $m@$ROTATE_BOX pane shows '$why'; the lease has moved to $f and a new session would stall too"
    return 0
  fi
  # SPL-1890: HOLD hands the lease to F, so F must be able to take it (the
  # lease's own test: a hold, a fresh watchdog HIT, its pane; no key pressed).
  # 20261014T0215Z-master on sat: c-003 on its weekly limit (wd S2 HIT every
  # 30 s), HOLD waited 240 s, "FAIL HOLD: the lease did not move" + owner page.
  why="$(spl_lease_agent_why "$f" "$fpid")"
  if [[ -n "$why" ]]; then
    spl_rotate_log "$rid" GATE SKIP "failover not able: $f $why"
    spl_disp_once "unable.$f.$(tr -c 'a-z0-9' '_' <<<"${why%%:*}")" "ROTATION SKIP failover not able: $f@$ROTATE_BOX ($why); $m keeps the lease, no rotation until $f can take it"
    return 0
  fi
  spl_disp_hub_down "$rid" && return 0
  # the master's id lock, for its swap only: the failover's stays free, so a
  # restart of it is never refused while the master phase runs
  spl_disp_id_lock "$m" "$rid" || { spl_rotate_log "$rid" GATE SKIP "id lock: $SPL_ID_LOCK_WHY"; return "$DISP_IDL"; }

  if [[ "${DRY_RUN:-1}" == 1 ]]; then
    spl_disp_plan "$rid" "$m" "$mpid" "$pane" "$age" "$f" "$fpid"; return 0
  fi
  # SPL-1837: run from inside a pane QUIESCE interrupts (the master's, or the
  # failover's at REFRESH) = re-run detached
  ROTATE_RID="$rid" spl_rotate_detach_if_inside dispatch "$m" "$pane" "$(spl_rotate_pane_of_pid "$fpid")" ||
    { local dc=$?; return $(( dc == 3 ? 0 : dc )); }
  spl_disp_begin master "$rid" "$mpid" "$pane"
  spl_disp_step GATE OK "$m pid $mpid, ${age}s old, pane $pane; $f pid $fpid; lease $LH"
  local hrc=0; spl_disp_hold || hrc=$?
  (( hrc == 0 )) || return $(( hrc == 3 ? 0 : 1 ))
  spl_disp_run || return 1
  spl_disp_run_all
}

# ALERT ends a failed rotation (it follows FAIL) and is the last phase the
# orch .state shows: read as in flight, it held every dispatcher rotation off
# until the next orch rotation (20261002T1515Z GATE SKIP orch-busy)
spl_disp_in_flight() { [[ -n "$1" && "$1" != DONE && "$1" != FAIL && "$1" != ABORT && "$1" != ALERT ]]; }

# spl_disp_orch_phase RID STEP: DISP_ORCH_PH = the phase of the orch rotation
# in flight on this machine, empty when there is none. A state written before
# the box booted (its epoch < <proc>/stat btime) is of a rotation the reboot
# cut off, so not in flight; one stdout line says so (20261227T0205Z-orch:
# QUIESCE 02:05:17Z, reboot 02:05:27Z, the 02:45Z run SKIP orch-busy,
# SPL-9702). No epoch or no btime readable: in flight, as the phase says.
spl_disp_orch_phase() {
  local orid="" ph="" ep="" bt
  DISP_ORCH_PH=""
  read -r orid ph ep _ 2>/dev/null < "$LEASE_DIR/rotate.orch.state" || true
  spl_disp_in_flight "$ph" || return 0
  bt="$(awk '$1 == "btime" {print $2}' "${LEASE_PROC_ROOT:-/proc}/stat" 2>/dev/null || true)"
  if [[ "$ep" =~ ^[0-9]+$ && "$bt" =~ ^[0-9]+$ ]] && (( ep < bt )); then
    printf '%s %s %s NOTE orch rotation %s at %s is not in flight: the box booted after it (btime %s > %s)\n' \
      "$(date -u +%FT%TZ)" "$1" "$2" "$orid" "$ph" "$bt" "$ep"
    return 0
  fi
  DISP_ORCH_PH="$ph"
}

# FR-051: an orch rotation of this machine in flight goes first.
spl_disp_wait_orch() {
  local t0=$SECONDS ph
  while :; do
    spl_disp_orch_phase "$1" GATE; ph="$DISP_ORCH_PH"
    [[ -n "$ph" && "$ph" != GATE ]] || return 0
    (( SECONDS - t0 >= ROTATE_SEQ_WAIT )) && { spl_rotate_log "$1" GATE SKIP "orch-busy (orch rotation at $ph)"; return 1; }
    sleep "$ROTATE_POLL"
  done
}

# FR-021: do_spl_dispatch_setup spawns whichever dispatcher has no process,
# under the id locks of the ids it starts (held = HEAL SKIP, DISP_IDL).
spl_disp_heal() {
  local rid="$1" nm="$2" nf="$3" what="" id t0
  (( nm )) || what+="$LEASE_MASTER "
  (( nf )) || what+="$LEASE_FAILOVER "
  what="${what% }"
  for id in $what; do
    spl_disp_id_lock "$id" "$rid" || { spl_disp_heal_say "$rid" "id lock: $SPL_ID_LOCK_WHY"; return "$DISP_IDL"; }
  done
  if [[ "${DRY_RUN:-1}" == 1 ]]; then spl_rotate_log "$rid" HEAL PLAN "do_spl_dispatch_setup spawns: $what"; return 0; fi
  spl_rotate_log "$rid" HEAL WAIT "no live process: $what - do_spl_dispatch_setup, no rotation this run"
  if ! env ENV="${ENV:-${LEASE_ENV:-prd}}" DISPATCH_MASTER="$LEASE_MASTER" DISPATCH_FAILOVER="$LEASE_FAILOVER" DISPATCH_ORCH="$LEASE_ORCH" \
      DISPATCH_SUBSCRIBE=0 DISPATCH_SWEEP=0 DRY_RUN=0 timeout 600 "$ROTATE_RUN" -a do_spl_dispatch_setup \
      >> "$LEASE_DIR/rotate.out" 2>&1 7>&- 8>&- 9>&-; then
    spl_rotate_log "$rid" HEAL FAIL "do_spl_dispatch_setup failed (log $LEASE_DIR/rotate.out)"
    spl_rotate_alert master "$rid" HEAL "no live $what and do_spl_dispatch_setup failed" "" seat-down
    return 1
  fi
  t0=$SECONDS
  for id in $what; do
    while [[ -z "$(spl_rotate_pids "$id")" ]]; do
      if (( SECONDS - t0 >= ROTATE_START_WAIT )); then
        spl_rotate_log "$rid" HEAL FAIL "$id did not start in ${ROTATE_START_WAIT}s"
        spl_rotate_alert master "$rid" HEAL "$id did not start" "" seat-down; return 1
      fi
      sleep "$ROTATE_POLL"
    done
  done
  spl_rotate_log "$rid" HEAL OK "running again: $what"
  for id in $what; do spl_rotate_recovered "$id" "$rid" "the dispatch heal $rid" "$(spl_rotate_pids "$id" | sed -n 1p)"; done
  return 0
}

# ROTATE_CMD=heal: the HEAL step alone, from cron every few minutes
# (2026-10-04: c-002 died ~07:23Z and only the 08:15Z rotation healed it).
# The rotation's lock, so never two heals and never a heal inside a rotation;
# only a dispatcher with NO live process, dead at two looks ROTATE_HEAL_CONFIRM
# s apart, is spawned - a live one (a usage-limit or login pane included) is
# the lease's to judge, never a second process on its id. A run that changes
# nothing prints, and writes nothing to rotate.log.
spl_disp_heal_only() {
  local rid nm nf
  rid="$(spl_rotate_new_rid master)"
  : "${ROTATE_HEAL:=1}" "${ROTATE_HEAL_CONFIRM:=20}"
  [[ "$ROTATE_HEAL" =~ ^[01]$ && "$ROTATE_HEAL_CONFIRM" =~ ^[0-9]+$ ]] ||
    { do_log "FATAL ROTATE_HEAL must be 0 or 1 and ROTATE_HEAL_CONFIRM whole seconds"; return 1; }
  exec 7>> "$LEASE_DIR/rotate.dispatch.lock"
  flock -n 7 || { spl_disp_heal_say "$rid" "locked: a rotation or a heal is running"; return 0; }
  [[ "$ROTATE_HEAL" == 1 ]] || { spl_disp_heal_say "$rid" "disabled (ROTATE_HEAL=0)"; return 0; }
  if spl_rotate_ctx_load dispatch && spl_disp_in_flight "$ROTATE_PHASE"; then
    spl_disp_heal_say "$rid" "rotation $ROTATE_RID in flight at $ROTATE_PHASE"; return 0
  fi
  spl_lease_read
  if spl_lease_remote; then
    local src=0; spl_disp_standby_swap "$rid" || src=$?
    (( src == 3 )) || return "$src"
    spl_disp_heal_say "$rid" "standby (dispatch lease: $LH)"; return 0
  fi
  if [[ "${ROTATE_FORCE:-0}" != 1 ]] && (( $(spl_rotate_uptime) < ROTATE_BOOT_GRACE )); then
    spl_disp_heal_say "$rid" "boot ($(spl_rotate_uptime)s < ${ROTATE_BOOT_GRACE}s)"; return 0
  fi
  spl_disp_orch_phase "$rid" HEAL
  if [[ -n "$DISP_ORCH_PH" ]]; then
    spl_disp_heal_say "$rid" "orch-busy"; return 0
  fi
  spl_disp_heal_count; (( nm && nf )) && { spl_disp_heal_say "$rid" "both alive"; return 0; }
  sleep "$ROTATE_HEAL_CONFIRM"
  spl_disp_heal_count; (( nm && nf )) && { spl_disp_heal_say "$rid" "back within ${ROTATE_HEAL_CONFIRM}s"; return 0; }
  spl_disp_heal "$rid" "$nm" "$nf"
}

# nm / nf of the caller: live processes of the master / the failover.
spl_disp_heal_count() {
  nm="$(spl_rotate_pids "$LEASE_MASTER" | grep -c . || true)"
  nf="$(spl_rotate_pids "$LEASE_FAILOVER" | grep -c . || true)"
}

# ---- the standby swap (SPL-1777) ----------------------------------------------

# spl_disp_standby_swap RID: on a box whose dispatch lease another machine
# holds (FR-044), a role seat whose vendor is OUT (spl_disp_seat_out) is
# replaced by the guard's vendor (spl_disp_vendor) through the rotation's own
# QUIESCE .. CLOSE and seat switch, so the standby pair works again
# (2026-10-14: the standby box's g-002 / g-003 on grok's weekly limit, 8 unseated GAP
# rows, and this gate skipped them). No HOLD, RELEASE, REFRESH or lease note:
# the dispatch lease is never written, and a healthy seat is never touched.
# rc 3 = no seat is out (the caller logs its standby skip).
spl_disp_standby_swap() {
  local base="${1%-master}" role id pid why n=0 rc=0
  for role in master failover; do
    id="$(spl_rotate_role_id "$role")"
    pid="$(spl_rotate_pids "$id" | sed -n 1p)"
    [[ -n "$pid" ]] || continue
    why="$(spl_disp_seat_out "$id" "$pid")"
    # a failover seat (SPL-2544) goes back to claude once claude can act
    [[ -n "$why" ]] || ! spl_rotate_failover_due "$id" || why="a failover seat and claude can act again (the handback)"
    [[ -n "$why" ]] || continue
    n=$((n + 1))
    spl_disp_standby_one "$base-$role" "$role" "$id" "$pid" "$why" || rc=$?
  done
  (( n )) || return 3
  return "$rc"
}

# spl_disp_seat_out ID PID: "S2 kind=<limit|auth|login> <age>s ago: <evidence>"
# when ID's newest watchdog verdict (any instance, ctx*/<id>/out.s2) is S2
# kind=limit, kind=auth or kind=login, within its window (LANE_MIX_LIMIT_FRESH,
# LANE_MIX_AUTH_FRESH, ROTATE_DISP_LOGIN_FRESH) and newer than PID (a verdict
# on an earlier process says nothing of this one); nothing otherwise. A login
# does not heal by waiting, unlike a limit: its verdict holds as long as an
# auth one, until the seat writes a clean one. It counts only once
# login-check could not restore the seat (spl_disp_login_stuck, SPL-8390:
# a standby box 2026-12-18, c-002 and c-003 on /login for ~5 h, never swapped). A file
# read: one lane-mix call took 72 s (measured 2026-10-14 on sat), too slow
# for the heal cron.
spl_disp_seat_out() {
  local wd="${LANE_MIX_WD_DIR:-$SPOOL_ROOT/dispatch/wd}" f t best=-1 bestf="" now age hit k fresh ep=""
  for f in "$wd"/ctx*/"$1"/out.s2; do
    t="$(stat -c %Y "$f" 2>/dev/null)" || continue
    if (( t > best )); then best="$t" bestf="$f"; fi
  done
  [[ -n "$bestf" ]] || return 0
  hit="$(grep -m1 -E '^HIT S2 kind=(limit|auth|login)( |$)' "$bestf" 2>/dev/null || true)"
  [[ -n "$hit" ]] || return 0
  k="${hit#HIT S2 kind=}"; k="${k%% *}"
  case "$k" in
    limit) fresh="${LANE_MIX_LIMIT_FRESH:-21600}" ;;
    login) fresh="${ROTATE_DISP_LOGIN_FRESH:-604800}" ;;
    *) fresh="${LANE_MIX_AUTH_FRESH:-604800}" ;;
  esac
  now="$(date +%s)"; age="$(spl_rotate_age "$2")"; age="${age:-0}"
  (( now - best <= fresh && now - best <= age )) || return 0
  if [[ "$k" == login ]]; then ep="$(spl_disp_login_stuck "${WD_STATE_DIR:-$wd}" "$1" "$now")" || return 0; fi
  echo "S2 kind=$k $(( now - best ))s ago${ep:+, $ep}: ${hit#HIT S2 kind=$k }"
}

# spl_disp_login_stuck WD ID NOW: why ID's login screen is past what
# login-check heals by itself, and 0; non-zero while it still may. Read from
# the watchdog's own episode files (<WD>/<id>.ep.S2.*, gone once S2 stops
# hitting): .dm = it asked a human to /login (spl_wd_login_human); else the
# episode began (.lc_since, .lc) ROTATE_DISP_LOGIN_GRACE s ago or more
# (default WD_LOGIN_HEAL_GRACE, 900). No episode file = not yet.
spl_disp_login_stuck() {
  local d="$1" id="$2" now="$3" grace="${ROTATE_DISP_LOGIN_GRACE:-${WD_LOGIN_HEAL_GRACE:-900}}" f t="" since=""
  if [[ -e "$d/$id.ep.S2.dm" ]]; then
    read -r t _ < "$d/$id.ep.S2.dm" 2>/dev/null || true
    [[ "$t" =~ ^[0-9]+$ ]] && t=" $(( now - t ))s ago" || t=""
    echo "the watchdog asked a human to /login$t"; return 0
  fi
  for f in "$d/$id.ep.S2.lc_since" "$d/$id.ep.S2.lc"; do
    t=""; read -r t _ < "$f" 2>/dev/null || true
    [[ "$t" =~ ^[0-9]+$ ]] || continue
    if [[ -z "$since" ]] || (( t < since )); then since="$t"; fi
  done
  [[ -n "$since" ]] || return 1
  (( now - since >= grace )) || return 1
  echo "on the login screen $(( now - since ))s (>= ${grace}s), login-check did not restore it"
}

# spl_disp_standby_vendor ID -> ROTATE_KIND, ROTATE_VENDOR_WHY: the guard
# (spl_disp_vendor), then a claude pick while claude cannot act on this box
# (spl_rotate_claude_out: a limit, a dead key, a login) goes to the grok
# standby when grok can act (spl_rotate_grok_why), SPL-8390. A same-vendor
# successor never helps: it starts under the same OS user and the same
# ~/.claude login, so it opens on the same screen. ROTATE_ROLE_VENDOR set
# (it decided already, SPL-1869), ROTATE_GROK_STANDBY=0 or a seat on the
# second login (ROTATE_CLAUDE_CONFIG_DIR) keep the guard's pick.
spl_disp_standby_vendor() {
  local cwhy gwhy
  spl_disp_vendor "$1"
  [[ "$ROTATE_KIND" == claude && -z "${ROTATE_ROLE_VENDOR:-}" && -z "${ROTATE_CLAUDE_CONFIG_DIR:-}" &&
    "${ROTATE_GROK_STANDBY:-1}" == 1 ]] || return 0
  # a login does not heal by waiting: its verdict holds ROTATE_DISP_LOGIN_FRESH,
  # not the 6 h limit window, so a swapped-in grok seat is not handed back
  # onto the dead login once the verdict passes 6 h (SPL-8390 R7 W1)
  cwhy="$(ROTATE_CLAUDE_LOGIN_FRESH="${ROTATE_DISP_LOGIN_FRESH:-604800}" spl_rotate_claude_out)"
  [[ -n "$cwhy" ]] || return 0
  gwhy="$(spl_rotate_grok_why)"
  if [[ -n "$gwhy" ]]; then
    ROTATE_VENDOR_WHY="$ROTATE_VENDOR_WHY; claude cannot act ($cwhy), but the grok standby cannot either ($gwhy)"; return 0
  fi
  ROTATE_KIND=grok ROTATE_VENDOR_WHY="$ROTATE_VENDOR_WHY; but claude cannot act ($cwhy): the grok standby"
}

# The vendor an id's letter names (a legacy CLE- id is claude).
spl_disp_seat_vendor() {
  case "${1:0:2}" in g-) echo grok ;; a-) echo agy ;; m-) echo mistral ;; q-) echo qwen ;; *) echo claude ;; esac
}

# A standby swap that changes nothing: rotate.log on the hourly run, stdout
# only on the heal cron (a heal that changes nothing writes nothing).
spl_disp_standby_say() {
  if [[ "${ROTATE_CMD:-auto}" == heal ]]; then printf '%s %s STANDBY SKIP %s\n' "$(date -u +%FT%TZ)" "$1" "$2"
  else spl_rotate_log "$1" STANDBY SKIP "$2"; fi
}

# spl_disp_standby_one RID ROLE ID PID WHY [DECIDED]: one out seat replaced;
# the guard picking the same dead vendor = no replacement, the reason logged;
# so is a vendor whose limit a SPAWN of this box met (spl_rotate_limit_recorded).
# DECIDED=1: the caller asked the guard already (ROTATE_KIND, ROTATE_VENDOR_AT).
spl_disp_standby_one() {
  local rid="$1" role="$2" id="$3" pid="$4" why="$5" was pane new rec rc=0
  was="$(spl_disp_seat_vendor "$id")"
  if [[ "${6:-0}" != 1 ]]; then
    ROTATE_VENDOR_AT="$(date +%s)"
    spl_disp_standby_vendor "$id"
  fi
  if [[ "$ROTATE_KIND" == "$was" ]]; then
    spl_disp_standby_say "$rid" "$id ($was) is out ($why), but its successor would be $was too ($ROTATE_VENDOR_WHY): no replacement"
    return 0
  fi
  rec="$(spl_rotate_limit_recorded "$ROTATE_KIND")"
  if [[ -n "$rec" ]]; then
    spl_disp_standby_say "$rid" "$id ($was) is out ($why), but its successor would be $ROTATE_KIND, and $rec: no replacement"
    return 0
  fi
  pane="$(spl_rotate_pane_of_pid "$pid")"
  [[ -n "$pane" ]] || { spl_disp_standby_say "$rid" "absent: $id pid $pid is in no tmux pane"; return 0; }
  new="$(spl_rotate_vendor_id "$id")"
  if [[ "${DRY_RUN:-1}" == 1 ]]; then
    spl_rotate_log "$rid" STANDBY PLAN "$id ($was, pid $pid) is out ($why): the $role seat goes to ${new:-$id} ($ROTATE_KIND: $ROTATE_VENDOR_WHY); the dispatch lease stays $LH"
    return 0
  fi
  spl_disp_id_lock "$id" "$rid" || { spl_disp_standby_say "$rid" "id lock: $SPL_ID_LOCK_WHY"; return "$DISP_IDL"; }
  spl_disp_begin "$role" "$rid" "$pid" "$pane"
  spl_disp_step STANDBY OK "$id ($was, pid $pid, pane $pane) is out ($why); the dispatch lease is $LH: $ROTATE_KIND replaces it, no hold"
  # the vendor just decided is the one spawned (SPL-4507: box 1 2026-10-24
  # 23:19Z "grok replaces it", then a second decision spawned claude onto
  # the limit the swap was for)
  if ROTATE_VENDOR_FIXED=1 spl_disp_run; then
    new="$(spl_rotate_role_id "$role")"
    spl_disp_step DONE OK "standby $role seat: $new ($ROTATE_KIND, pid $ROTATE_NEW_PID) replaces $id; the dispatch lease stays $LH"
    spl_rotate_note "$LEASE_ORCH" "$(spl_rotate_ack_task "$rid")" \
      "STANDBY SWAP $rid on $ROTATE_BOX: $id ($was) was out ($why); $new ($ROTATE_KIND) now holds the standby $role seat. The dispatch lease stays $LH. Seat its desks: do_spl_desk_up. Log: $LEASE_DIR/rotate.log" result
  else
    rc=1
  fi
  spl_agent_id_unlock "$id"
  return "$rc"
}

# ---- the standby refresh and the age check (SPL-4795) ----------------------------

# spl_disp_standby_refresh RID: the 30-min rule on a standby box (owner
# 2026-11-04: "no dispatcher would run longer than 30 min without restart";
# the standby seats on box 1 ran 16 and 21 h, every run GATE SKIP standby). Each
# seat at least ROTATE_DISPATCH_MIN_AGE old gets a fresh session under its own
# id when the guard (spl_disp_vendor) names its own vendor (no seat switch, so
# its spool dir and handoff.d/ stay), else the standby swap with its seat
# switch (spl_disp_standby_one), through the rotation's QUIESCE .. CLOSE: a busy seat is
# interrupted after the grace and rotated anyway, QUIESCE WAIT busy-rotated.
# No HOLD, RELEASE, REFRESH or lease write. Nothing due = GATE SKIP standby.
spl_disp_standby_refresh() {
  local base="${1%-master}" role id pid age pane why due=0 young="" rc=0
  if [[ "${ROTATE_FORCE:-0}" != 1 ]] && (( $(spl_rotate_uptime) < ROTATE_BOOT_GRACE )); then
    spl_rotate_log "$1" GATE SKIP "standby (dispatch lease: $LH): boot ($(spl_rotate_uptime)s < ${ROTATE_BOOT_GRACE}s)"; return 0
  fi
  spl_disp_wait_orch "$1" || return 0
  for role in master failover; do
    id="$(spl_rotate_role_id "$role")"
    pid="$(spl_rotate_pids "$id" | sed -n 1p)"
    [[ -n "$pid" ]] || { young+=" $id down (the heal starts it)"; continue; }
    age="$(spl_rotate_age "$pid")"; age="${age:-0}"
    if [[ "${ROTATE_FORCE:-0}" != 1 ]] && (( age < ROTATE_DISPATCH_MIN_AGE )); then young+=" $id ${age}s"; continue; fi
    pane="$(spl_rotate_pane_of_pid "$pid")"
    [[ -n "$pane" ]] || { young+=" $id absent from tmux"; continue; }
    why="$(spl_rotate_stalled "$pane")"
    [[ -z "$why" ]] || { young+=" $id stalled ($why)"; continue; }
    due=$((due + 1))
    spl_disp_standby_refresh_one "$base-$role" "$role" "$id" "$pid" "$pane" "$age" || rc=$?
  done
  (( due )) || spl_rotate_log "$1" GATE SKIP "standby (dispatch lease: $LH): no seat due (${young# }; < ${ROTATE_DISPATCH_MIN_AGE}s)"
  return "$rc"
}

# spl_disp_standby_refresh_one RID ROLE ID PID PANE AGE: one seat, its own id
# (spl_disp_run with ROTATE_VENDOR_FIXED=1) when the guard (spl_disp_vendor)
# names its own vendor; another vendor = the standby swap (spl_disp_standby_one,
# its seat switch). Its own vendor unasked restarted g-002 on grok's weekly
# limit while the guard said claude (box 1 2026-11-04 13:46:27Z FAIL SPAWN).
# A vendor whose limit dialog a SPAWN of this box met (spl_rotate_limit_recorded)
# is not spawned again: STANDBY SKIP, no spawn, no ask (SPL-7073).
spl_disp_standby_refresh_one() {
  local rid="$1" role="$2" id="$3" pid="$4" pane="$5" age="$6" rc=0 was rec
  was="$(spl_disp_seat_vendor "$id")"
  ROTATE_VENDOR_AT="$(date +%s)"
  # a seat the swap moved off claude (SPL-8390) stays off it while claude
  # cannot act; a claude seat that can work is refreshed as itself
  if [[ "$was" == claude ]]; then spl_disp_vendor "$id"; else spl_disp_standby_vendor "$id"; fi
  if [[ "$ROTATE_KIND" != "$was" ]]; then
    spl_disp_standby_one "$rid" "$role" "$id" "$pid" "due at ${age}s, and the guard gives $ROTATE_KIND, not $was ($ROTATE_VENDOR_WHY)" 1
    return $?
  fi
  # SPL-7073: the limit dialog an earlier SPAWN of this box met (this run's
  # master included) has no watchdog verdict yet: no refresh onto it
  rec="$(spl_rotate_limit_recorded "$ROTATE_KIND")"
  if [[ -n "$rec" ]]; then
    spl_disp_standby_say "$rid" "$id ($was) is due at ${age}s, but its successor would be $was too, and $rec: no refresh"
    return 0
  fi
  ROTATE_VENDOR_WHY="standby refresh: the seat's own vendor ($ROTATE_VENDOR_WHY)"
  if [[ "${DRY_RUN:-1}" == 1 ]]; then
    spl_rotate_log "$rid" STANDBY PLAN "refresh $id ($ROTATE_KIND, pid $pid, ${age}s old >= ${ROTATE_DISPATCH_MIN_AGE}s, pane $pane): a fresh $ROTATE_KIND session as $id; the dispatch lease stays $LH"
    return 0
  fi
  spl_disp_id_lock "$id" "$rid" || { spl_rotate_log "$rid" STANDBY SKIP "id lock: $SPL_ID_LOCK_WHY"; return "$DISP_IDL"; }
  spl_disp_begin "$role" "$rid" "$pid" "$pane"
  spl_disp_step STANDBY OK "refresh $id ($ROTATE_KIND, pid $pid, ${age}s old, pane $pane); the dispatch lease is $LH: no hold"
  if ROTATE_ROLE_ID_FOLLOWS_VENDOR=0 ROTATE_VENDOR_FIXED=1 spl_disp_run; then
    spl_disp_step DONE OK "standby $role seat refreshed: $id pid $pid -> $ROTATE_NEW_PID; the dispatch lease stays $LH"
  else
    rc=1
  fi
  spl_agent_id_unlock "$id"
  return "$rc"
}

# spl_disp_age_check (ROTATE_CMD=age): one line per dispatcher seat of this
# box, "SEAT <id>@<box> <role> pid <pid> <age>s OK|OLD|DOWN", and, when a
# seat is older than ROTATE_DISPATCH_MAX_AGE + ROTATE_DISPATCH_AGE_GRACE, ONE
# note to the orchestrator per stale set of pids (a mark under the lease
# dir; the marks go once every seat is young again). rc 3 = a seat is OLD.
spl_disp_age_check() {
  local role id pid age lim=$(( ROTATE_DISPATCH_MAX_AGE + ROTATE_DISPATCH_AGE_GRACE )) old="" key="" st
  for role in master failover; do
    id="$(spl_rotate_role_id "$role")"
    pid="$(spl_rotate_pids "$id" | sed -n 1p)"
    if [[ -z "$pid" ]]; then printf 'SEAT %s@%s %s pid - -s DOWN
' "$id" "$ROTATE_BOX" "$role"; continue; fi
    age="$(spl_rotate_age "$pid")"; age="${age:-0}"; st=OK
    if (( age > lim )); then st=OLD; old+=" $id pid $pid $(( age / 60 )) min"; key+="${key:+_}$id.$pid"; fi
    printf 'SEAT %s@%s %s pid %s %ss %s
' "$id" "$ROTATE_BOX" "$role" "$pid" "$age" "$st"
  done
  if [[ -z "$old" ]]; then rm -f "$LEASE_DIR"/rotate.dispatch.age.told.* 2>/dev/null || true; return 0; fi
  # a rotation in flight is replacing a seat right now: no note for it
  if spl_rotate_ctx_load dispatch && spl_disp_in_flight "$ROTATE_PHASE"; then
    echo "AGE WAIT rotation $ROTATE_RID in flight at $ROTATE_PHASE: no note"; return 3
  fi
  local mark="$LEASE_DIR/rotate.dispatch.age.told.$key"
  if [[ ! -e "$mark" && "${DRY_RUN:-1}" == 0 ]]; then
    rm -f "$LEASE_DIR"/rotate.dispatch.age.told.* 2>/dev/null || true
    touch "$mark"
    spl_rotate_note "$LEASE_ORCH" dispatch-rotate       "DISPATCHER AGE on $ROTATE_BOX: older than ${lim}s (30 min + grace, SPL-4795):$old. The :15/:45 rotation did not refresh it; read $LEASE_DIR/rotate.log"
  fi
  return 3
}

# spl_disp_id_lock ID RID: the id lock of spec 102 4.2 on the ONE dispatcher
# this step starts or stops, so no takeover, lane restart or restore acts on
# it meanwhile; spl_agent_id_unlock lets it go at that id's CLOSE. Both ids
# for the whole run refused the watchdog's restart of the failover 12 times
# while the master phase swapped the master (2026-10-07 17:33..17:39Z,
# held by 20261007T1715Z-master). The ack and abort take none: they run
# inside a rotation. Non-zero: DISP_IDL is the exit code (4 held, 1 broken),
# SPL_ID_LOCK_WHY the reason.
spl_disp_id_lock() {
  DISP_IDL=0
  spl_agent_id_lock "$1" do_spl_dispatch_rotate "$2" || DISP_IDL=$?
  (( DISP_IDL == 0 ))
}

# A heal run with nothing to do: stdout (the cron's log), not rotate.log.
spl_disp_heal_say() { printf '%s %s HEAL SKIP %s\n' "$(date -u +%FT%TZ)" "$1" "$2"; }

# One note per distinct condition, to the orchestrator (FR-009, FR-073).
spl_disp_once() {
  local mark="$LEASE_DIR/rotate.dispatch.told.$1"
  [[ -e "$mark" ]] && return 0
  rm -f "$LEASE_DIR"/rotate.dispatch.told.* 2>/dev/null || true
  touch "$mark"
  spl_rotate_note "$LEASE_ORCH" dispatch-rotate "$2"
}

spl_disp_plan() {
  local rid="$1" m="$2" mpid="$3" pane="$4" age="$5" f="$6" fpid="$7"
  spl_disp_vendor "$m"
  spl_rotate_log "$rid" GATE PLAN "pass: $m pid $mpid, ${age}s old, pane $pane; $f pid $fpid; lease $LH"
  spl_rotate_log "$rid" HOLD PLAN "$LEASE_DIR/rotate.hold = $m; the lease moves to $f (wait ${ROTATE_PROMOTE_WAIT}s)"
  spl_rotate_log "$rid" QUIESCE PLAN "wait ${ROTATE_IDLE_GRACE}s for idle, then Escape, ${ROTATE_ESC_WAIT}s; busy = rotate anyway"
  spl_rotate_log "$rid" HANDOFF PLAN "$ROTATE_HANDOFF_DIR/$rid-$m.md"
  local new
  new="$(spl_rotate_vendor_id "$m")"
  [[ -n "$new" ]] && spl_rotate_log "$rid" SWITCH PLAN "$m -> $new: the $ROTATE_KIND successor takes its vendor's id (seat switch: spool dir, links for the other letters, registry, identity, dev+prd desks); lease.conf LEASE_MASTER=$new and the hold once its pid shows"
  spl_rotate_log "$rid" SPAWN PLAN "rename $pane -> $(ROTATE_RID="$rid" spl_rotate_retiring_name "$m"); $ROTATE_SPAWN $ROTATE_KIND $m <seed: brief + rotation line> (SPAWN_REUSE_ID=1), the ACK-COMMAND in its first prompt (<rid>-<id>.head.md); adopt; a task on $(spl_rotate_ack_task "$rid") in its inbox${ROTATE_ROLE_VENDOR:+; vendor: $ROTATE_VENDOR_WHY}"
  spl_rotate_log "$rid" ACK PLAN "wait ${ROTATE_ACK_TIMEOUT}s for a result on $(spl_rotate_ack_task "$rid") in $SPOOL_ROOT/$m/outbox"
  spl_rotate_log "$rid" RETIRE PLAN "/exit-clean into $pane, TERM after ${ROTATE_EXIT_WAIT}s, KILL after ${ROTATE_TERM_WAIT}s more; close it"
  spl_rotate_log "$rid" RELEASE PLAN "remove the hold; $m takes the lease back, $f STANDBY"
  spl_rotate_log "${rid%-master}-failover" REFRESH PLAN "after ${ROTATE_SETTLE}s with $m holding: $f (pid $fpid, $(spl_rotate_age "$fpid")s old) the same way, no hold${ROTATE_ROLE_VENDOR:+; $ROTATE_SPAWN $ROTATE_KIND}"
  spl_rotate_log "$rid" DONE PLAN "$LEASE_DIR/rotate.dispatch.last; a result note to $LEASE_ORCH"
  echo "---- DRY_RUN, nothing was touched. Re-run with DRY_RUN=0."
}

# The globals of one role's rotation (the lib reads them).
spl_disp_begin() {  # ROLE RID OLD_PID OLD_PANE
  local id; id="$(spl_rotate_role_id "$1")"
  ROTATE_RID="$2" ROTATE_OLD_PID="$3" ROTATE_OLD_PANE="$4" ROTATE_NEW_PID="" ROTATE_NEW_PANE="" ROTATE_QUIESCE=""
  ROTATE_SWITCH_FROM="" ROTATE_SWITCH_TO=""
  # the previous seat's dialog is not this seat's: spl_disp_fail records it
  ROTATE_NEW_DIALOG=""
  spl_rotate_run_mark
  # shellcheck disable=SC2034 # read by spl_rotate_restore (spl-rotate-lib)
  ROTATE_OLD_NAME="$(spl_rotate_tmux display-message -p -t "$4" '#{window_name}' 2>/dev/null || true)"
  ROTATE_HANDOFF="$ROTATE_HANDOFF_DIR/$2-$id.md"
}

# Record the phase (log + .state + ctx).
spl_disp_step() {
  ROTATE_PHASE="$1"
  spl_rotate_ctx_save dispatch
  spl_rotate_log "$ROTATE_RID" "$1" "$2" "${3:-}"
}

spl_disp_role() { echo "${ROTATE_RID##*-}"; }

# ---- the lease: HOLD and RELEASE (FR-023, FR-028) ------------------------------

# 0 once the dispatch lease names <id> (bare, or <id>@<this box>) within
# <s> seconds (default ROTATE_PROMOTE_WAIT).
spl_disp_wait_holder() {
  local t0=$SECONDS wait="${2:-$ROTATE_PROMOTE_WAIT}"
  while :; do
    spl_lease_read
    [[ "$LH" == "$1" || "$LH" == "$1@$ROTATE_BOX" ]] && return 0
    (( SECONDS - t0 >= wait )) && return 1
    sleep "$ROTATE_POLL"
  done
}

spl_disp_lease_to() {
  spl_lease_write "$1"; touch "$LEASE_FILE.failover"
  spl_lease_log "ROTATE ${ROTATE_RID:-}: lease -> $1"
}

# HOLD: every process of M is off the lease from here; F acts. Local mode
# writes the lease (no loop tells anyone then, so F and M are told here);
# fleet mode waits for the fleet loop's CAS, which tells them.
spl_disp_hold() {
  local m="$LEASE_MASTER" f="$LEASE_FAILOVER" at
  at="$(date +%s)"
  # the 4th field is this rotation's pid: spl_lease_held drops the hold once it is gone
  printf '%s %s %s %s\n' "$m" "$at" "$ROTATE_RID" "$$" > "$LEASE_DIR/rotate.hold.tmp.$$" &&
    mv -f "$LEASE_DIR/rotate.hold.tmp.$$" "$LEASE_DIR/rotate.hold"
  spl_lease_log "ROTATE $ROTATE_RID: hold $m"
  ROTATE_HOLD_WAITED="$ROTATE_PROMOTE_WAIT"
  if [[ -z "${LEASE_FLEET:-}" ]]; then
    spl_lease_locked spl_disp_lease_to "$f"
    spl_rotate_note "$f" dispatch-lease "DISPATCH LEASE: you are now ACTIVE (hourly rotation $ROTATE_RID: $m gets a fresh session). Dispatch, including $m's unread inbox (spool recv --as $m), until told STANDBY."
    spl_rotate_note "$m" dispatch-lease "DISPATCH LEASE: STANDBY - hourly rotation $ROTATE_RID, $f acts while a fresh $m session starts. Route, spawn and post nothing more."
    spl_disp_wait_holder "$f" || { spl_disp_hold_fail; return; }
  else
    spl_disp_wait_fleet_hold "$f" "$at" || { spl_disp_hold_fail; return; }
  fi
  spl_disp_step HOLD OK "rotate.hold = $m; the lease is $LH"
}

# HOLD's wait ran out: the hold goes, then the lease is read again. It may
# name F by now (a pass in flight landed its CAS: SPL-6616, 11 s after the
# FAIL), and then M does NOT keep acting: no such line, no such alert.
spl_disp_hold_fail() {
  local m="$LEASE_MASTER" f="$LEASE_FAILOVER" n="$ROTATE_HOLD_WAITED"
  rm -f "$LEASE_DIR/rotate.hold"
  spl_lease_read
  spl_disp_hold_standby && return 3
  if [[ "$LH" == "$f" || "$LH" == "$f@$ROTATE_BOX" ]]; then
    spl_disp_step FAIL FAIL "HOLD: the lease reached $f only after the ${n}s wait (it is $LH now, the hold is gone); the fleet loop hands it back to $m"
    spl_rotate_alert master "$ROTATE_RID" PROMOTE "the lease reached $f only after the ${n}s wait, the hold was already gone"
    return 1
  fi
  spl_disp_step FAIL FAIL "HOLD: the lease did not move to $f in ${n}s (it is $LH); $m keeps acting"
  spl_rotate_alert master "$ROTATE_RID" PROMOTE "the lease did not move to $f in ${n}s"
  return 1
}

# spl_disp_fleet_pass: the start epoch of the dispatch fleet loop's newest
# pass that reached the hub: the 3rd field of fleet.dispatch.age, which
# spl_fleet_age_write stamps each pass before its CAS (empty when none).
spl_disp_fleet_pass() {
  local s=""
  read -r _ _ s 2>/dev/null < "$LEASE_DIR/fleet.dispatch.age" || true
  [[ "$s" =~ ^[0-9]+$ ]] && echo "$s"
  return 0
}

# spl_disp_wait_fleet_hold F AT: the fleet-mode HOLD wait, 0 once the lease
# names F (bare or F@this box). It waits for the fleet loop's progress, not
# only a clock (SPL-6616; row 2c of rotation-failures-2026-10-22.md). Past
# ROTATE_PROMOTE_WAIT it FAILs only once a full pass that STARTED after the
# hold (a pass stamp newer than AT, then a newer one: that pass and its
# lease write are over) left the lease elsewhere, or at the hard cap of
# 2 x ROTATE_PROMOTE_WAIT; while it extends it logs HOLD WAIT fleet pass
# slow, once. The stamp is read before the lease, so the lease read after a
# finished pass shows that pass's result. A lease on another box ends it
# (spl_disp_hold_standby then).
spl_disp_wait_fleet_hold() {
  local f="$1" at="$2" t0=$SECONDS cap=$(( 2 * ROTATE_PROMOTE_WAIT )) s first="" done=0 said=0 el
  while :; do
    s="$(spl_disp_fleet_pass)"
    if [[ -n "$s" ]] && (( s > at )); then
      [[ -z "$first" ]] && first="$s"
      (( s > first )) && done=1
    fi
    spl_lease_read
    [[ "$LH" == "$f" || "$LH" == "$f@$ROTATE_BOX" ]] && return 0
    spl_lease_remote && return 1
    el=$(( SECONDS - t0 )); ROTATE_HOLD_WAITED="$el"
    if (( el >= ROTATE_PROMOTE_WAIT )); then
      (( done == 1 || el >= cap )) && return 1
      (( said == 1 )) || spl_rotate_log "$ROTATE_RID" HOLD WAIT "fleet pass slow (${el}s): no full fleet pass since the hold yet; waiting up to ${cap}s"
      said=1
    fi
    sleep "$ROTATE_POLL"
  done
}

# spl_disp_hold_standby: 0 when HOLD's wait ended with the lease on ANOTHER
# machine (FR-044): this box is standby, the role is served there, so the
# rotation ends with no alert and nothing to resume (SPL-2899 B; row 2a of
# rotation-failures-2026-10-22.md: during box 2's HOLD box 1 took the lease
# back, FAIL HOLD + ask twice). The master's id lock goes with it.
spl_disp_hold_standby() {
  spl_lease_remote || return 1
  ROTATE_PHASE=DONE; spl_rotate_ctx_save dispatch
  spl_agent_id_unlock "$LEASE_MASTER"
  spl_rotate_log "$ROTATE_RID" HOLD SKIP "standby (lease $LH)"
}

# spl_disp_hub_down RID: 0 while this machine's last failed hub call
# (fleet.dispatch.hub-down, SPL-2865's marker, only read here) is younger
# than LEASE_STALE: no lease can move then, so a HOLD would only FAIL and
# alert (SPL-2899 C; row 2b: HUB-UNREACHABLE 17:14Z, GATE OK 17:15Z).
spl_disp_hub_down() {
  local down="" now
  read -r down _ < "$LEASE_DIR/fleet.dispatch.hub-down" 2>/dev/null || down=""
  [[ "$down" =~ ^[0-9]+$ ]] || return 1
  now="$(spl_lease_now)"
  (( now - down < LEASE_STALE )) || return 1
  spl_rotate_log "$1" GATE SKIP "hub-down (the hub was unreachable from here $(( now - down ))s ago, < LEASE_STALE ${LEASE_STALE}s)"
}

# spl_disp_rank_kept: 0 when RELEASE's wait ended with the lease on the
# failover, able to act, whose vendor ranks above the master's
# (LEASE_VENDOR_ORDER, spl_fleet_tier): the fleet loop keeps it there by
# design and hands it back by FALLBACK-WAIT, so no alert (SPL-2899 F; row 6:
# g-002 master, c-003 failover, RELEASE FAIL 3 min before the lease came back).
spl_disp_rank_kept() {
  local f="$LEASE_FAILOVER" m="$LEASE_MASTER"
  [[ "$LH" == "$f" || "$LH" == "$f@$ROTATE_BOX" ]] || return 1
  (( $(spl_fleet_tier "$f") < $(spl_fleet_tier "$m") )) || return 1
  [[ -n "$(spl_lease_agent_able "$f")" ]] || return 1
  ROTATE_RANKED="$LH"
  spl_disp_step RELEASE SKIP "vendor rank: the lease stays on $LH ($(spl_fleet_vendor "$f")) over $m ($(spl_fleet_vendor "$m")); it comes back by the fleet's FALLBACK-WAIT"
}

# RELEASE: the hold goes and M renews; local mode writes it back at once and
# keeps the failover marker, so the watch's handback tells F STANDBY.
spl_disp_release() {
  local m="$LEASE_MASTER"
  rm -f "$LEASE_DIR/rotate.hold"
  spl_lease_log "ROTATE ${ROTATE_RID:-}: release $m"
  # a standby box (SPL-1777) never writes the lease another machine holds
  spl_lease_read
  spl_lease_remote && return 0
  if [[ -z "${LEASE_FLEET:-}" && -n "$(spl_lease_agent_able "$m")" ]]; then spl_lease_locked spl_disp_lease_to "$m"; fi
  return 0
}

# ---- one role: QUIESCE .. CLOSE ------------------------------------------------

# spl_disp_vendor [ID] -> ROTATE_KIND, ROTATE_VENDOR_WHY: claude, unless
# ID (default: this rotation's seat) is a seat an in-place failover moved
# (spl_rotate_failover_vendor, SPL-2544) or ROTATE_ROLE_VENDOR names the
# seats' vendor (spl_rotate_role_vendor; agy only here, SPL-3395). A claude
# or grok pick at or over its weekly mark on this box goes to the other one
# when it can act (spl_rotate_weekly_first, SPL-5697).
spl_disp_vendor() {
  spl_rotate_failover_vendor "${1:-$(spl_rotate_role_id "$(spl_disp_role)")}" ||
    spl_rotate_role_vendor dispatch ||
    ROTATE_KIND=claude ROTATE_VENDOR_WHY="dispatch seats: claude"
  spl_rotate_weekly_first
}

spl_disp_run() {
  local id seed
  id="$(spl_rotate_role_id "$(spl_disp_role)")"
  seed="$ROTATE_HANDOFF_DIR/$ROTATE_RID-$id.seed.md"
  ROTATE_QUIESCE="$(spl_rotate_quiesce "$ROTATE_OLD_PANE")"
  spl_disp_step QUIESCE "$([[ "$ROTATE_QUIESCE" == busy-rotated ]] && echo WAIT || echo OK)" "$ROTATE_QUIESCE"
  mkdir -p "$ROTATE_HANDOFF_DIR" 2>/dev/null || true
  spl_rotate_handoff_prune
  spl_rotate_handoff "$(spl_disp_role)" "$id" "$ROTATE_RID" "$ROTATE_HANDOFF"
  chmod 0640 "$ROTATE_HANDOFF" 2>/dev/null || true
  if ! spl_disp_seed "$id" > "$seed"; then
    spl_disp_fail SPAWN "no dispatcher brief for $id (run do_spl_dispatch_setup once)"; return 1
  fi
  chmod 0640 "$seed" 2>/dev/null || true
  spl_disp_step HANDOFF OK "$ROTATE_HANDOFF ($(wc -l < "$ROTATE_HANDOFF") lines)"
  # a standby swap decided its vendor already (spl_disp_standby_one): asked
  # again a minute later, lane-mix may answer otherwise, and a swap meant to
  # leave a vendor on its limit started that vendor again (SPL-4507)
  [[ "${ROTATE_VENDOR_FIXED:-0}" == 1 ]] || spl_disp_vendor "$id"
  # ... and that decision can go stale before the spawn: a limit verdict of
  # the decided vendor filed since stops the run, the old session keeps the
  # role (SPL-4728); no second decision, no fallback to a vendor known out
  local new stale
  if [[ "${ROTATE_VENDOR_FIXED:-0}" == 1 ]]; then
    stale="$(spl_rotate_limit_since "$ROTATE_KIND" "${ROTATE_VENDOR_AT:-0}")"
    if [[ -n "$stale" ]]; then
      spl_disp_fail SPAWN "the decided vendor $ROTATE_KIND went on its limit after the decision ($stale): no spawn"; return 1
    fi
  fi
  if new="$(spl_rotate_vendor_id "$id")" && [[ -n "$new" ]]; then
    # SPL-1685: the dirs move BEFORE the spawn (it reuses <spool>/<new>);
    # lease.conf follows once the new pid shows (spl_disp_flip)
    spl_rotate_seat_switch "$id" "$new" || { spl_disp_fail SWITCH "$ROTATE_ERR"; return 1; }
    ROTATE_SWITCH_FROM="$id" ROTATE_SWITCH_TO="$new"
    spl_disp_step HANDOFF OK "seat switch $id -> $new ($ROTATE_SWITCH_OUT): the $ROTATE_KIND successor starts as $new"
    id="$new"
    sed -i "s/\b$ROTATE_SWITCH_FROM\b/$id/g" "$seed" 2>/dev/null || true
  fi
  if ! spl_rotate_spawn_head "$id" "$seed" "$(spl_disp_ack_cmd)"; then
    spl_disp_fail SPAWN "$ROTATE_ERR"; return 1
  fi
  # FR-026: the handoff also arrives as a task in the inbox
  spl_rotate_note "$id" "$(spl_rotate_ack_task "$ROTATE_RID")" \
    "ROTATION $ROTATE_RID: you are the fresh $id@$ROTATE_BOX. Read $ROTATE_HANDOFF, then your inbox (spool recv --as $id; skip what $LEASE_FAILOVER's outbox shows handled since the hold), then run the ACK-COMMAND of your seed $seed." task
  spl_disp_step SPAWN OK "new pid $ROTATE_NEW_PID pane $ROTATE_NEW_PANE ($ROTATE_KIND: $ROTATE_VENDOR_WHY); old window $(spl_rotate_retiring_name "$id")"
  spl_disp_from_spawn
}

spl_disp_from_spawn() {
  local id rc=0
  spl_disp_flip || { spl_disp_fail SWITCH "$ROTATE_ERR"; return 1; }
  id="$(spl_rotate_role_id "$(spl_disp_role)")"
  spl_disp_step ACK WAIT "up to ${ROTATE_ACK_TIMEOUT}s for $(spl_rotate_ack_task "$ROTATE_RID")"
  spl_rotate_ack_wait "$id" "$ROTATE_RID" "$ROTATE_ACK_TIMEOUT" || rc=$?
  case "$rc" in
    0) ;;
    2) spl_disp_fail ACK "the new session (pid $ROTATE_NEW_PID) ended before it acked"; return 1 ;;
    *) spl_disp_fail ACK "no ack within ${ROTATE_ACK_TIMEOUT}s"; return 1 ;;
  esac
  spl_disp_step ACK OK "acked by pid $ROTATE_NEW_PID"
  spl_rotate_recovered "$id" "$ROTATE_RID" "rotation $ROTATE_RID" "$ROTATE_NEW_PID"
  spl_disp_from_ack
}

# The lease.conf key of this rotation's role.
spl_disp_role_key() { [[ "$(spl_disp_role)" == master ]] && echo LEASE_MASTER || echo LEASE_FAILOVER; }

# spl_disp_flip: SPL-1685, lease.conf LEASE_MASTER|LEASE_FAILOVER =
# ROTATE_SWITCH_TO once the new pid carries it; the master's rotate.hold
# follows, so the new id stays off the lease until RELEASE. Idempotent (a
# resume flips it too). Non-zero = lease.conf did not take it, ROTATE_ERR.
spl_disp_flip() {
  local key
  key="$(spl_disp_role_key)"
  [[ -n "${ROTATE_SWITCH_TO:-}" && "${!key}" != "$ROTATE_SWITCH_TO" ]] || return 0
  spl_rotate_conf_flip "$key" "${!key}" "$ROTATE_SWITCH_TO" || return 1
  if [[ "$key" == LEASE_MASTER && -s "$LEASE_DIR/rotate.hold" ]]; then
    sed -i "1s/^$ROTATE_SWITCH_FROM /$ROTATE_SWITCH_TO /" "$LEASE_DIR/rotate.hold" 2>/dev/null || true
  fi
  spl_rotate_log "$ROTATE_RID" SWITCH OK "lease.conf $key=$ROTATE_SWITCH_TO: pid $ROTATE_NEW_PID carries it"
}

# spl_disp_unswitch: a failed seat switch puts lease.conf (and the hold) and
# the seat's spool dir back to ROTATE_SWITCH_FROM; what it did in
# ROTATE_UNSWITCH_WHY.
spl_disp_unswitch() {
  local key
  ROTATE_UNSWITCH_WHY=""
  [[ -n "${ROTATE_SWITCH_TO:-}" ]] || return 0
  key="$(spl_disp_role_key)"
  if [[ "${!key}" != "$ROTATE_SWITCH_FROM" ]]; then
    spl_lease_conf_flip "$LEASE_CONF" "$ROTATE_RID-unswitch" "$key" "${!key}" "$ROTATE_SWITCH_FROM" 2>/dev/null || true
    [[ -s "$LEASE_DIR/rotate.hold" ]] && { sed -i "1s/^$ROTATE_SWITCH_TO /$ROTATE_SWITCH_FROM /" "$LEASE_DIR/rotate.hold" 2>/dev/null || true; }
    printf -v "$key" '%s' "$ROTATE_SWITCH_FROM"
    ROTATE_UNSWITCH_WHY+="; lease.conf $key back to $ROTATE_SWITCH_FROM"
  fi
  if spl_rotate_seat_switch "$ROTATE_SWITCH_TO" "$ROTATE_SWITCH_FROM"; then
    ROTATE_UNSWITCH_WHY+="; seat switch back $ROTATE_SWITCH_TO -> $ROTATE_SWITCH_FROM"
  else
    ROTATE_UNSWITCH_WHY+="; the seat switch back FAILED ($ROTATE_ERR), $ROTATE_SWITCH_FROM links to $ROTATE_SWITCH_TO"
  fi
}

spl_disp_from_ack() {
  local role
  role="$(spl_disp_role)"
  spl_disp_step RETIRE WAIT "/exit-clean into $ROTATE_OLD_PANE (pid $ROTATE_OLD_PID)"
  if ! spl_rotate_retire "$ROTATE_OLD_PANE" "$ROTATE_OLD_PID"; then
    # the hold stays: two processes on one id never take the lease
    spl_disp_step FAIL FAIL "RETIRE: pid $ROTATE_OLD_PID survived SIGKILL; the duplicate gate refuses until a human clears it"
    spl_rotate_alert "$role" "$ROTATE_RID" RETIRE "old pid $ROTATE_OLD_PID survived SIGKILL"
    return 1
  fi
  spl_disp_step RETIRE OK "pid $ROTATE_OLD_PID gone"
  spl_disp_close
}

# CLOSE (FR-017), then RELEASE for the master.
spl_disp_close() {
  local role id n mp rung warn=""
  role="$(spl_disp_role)"; id="$(spl_rotate_role_id "$role")"
  if spl_rotate_tmux display-message -p -t "$ROTATE_OLD_PANE" '#{pane_id}' >/dev/null 2>&1; then
    spl_rotate_tmux kill-window -t "$ROTATE_OLD_PANE" 2>/dev/null || true
  fi
  n="$(spl_rotate_pids "$id" | grep -c . || true)"
  [[ "$n" == 1 ]] || warn+=" processes=$n"
  mp="$(spl_rotate_ai pane-of "$id" 2>/dev/null || true)"
  [[ "$mp" == "$ROTATE_NEW_PANE" ]] || warn+=" map=${mp:-none}"
  # a doorbell that rang the old pane after the handoff rings the new one (SPL-5523)
  rung="$(spl_rotate_reping "$id")"
  # a seat switch: the old id's identity record must not outlive its process
  if [[ -n "${ROTATE_SWITCH_TO:-}" && -e "$SPOOL_ROOT/agents/$ROTATE_SWITCH_FROM.json" ]] &&
     [[ -z "$(spl_rotate_pids "$ROTATE_SWITCH_FROM")" ]]; then
    spl_rotate_ai retire "$ROTATE_SWITCH_FROM" "$ROTATE_RID" >/dev/null 2>&1 || warn+=" identity-$ROTATE_SWITCH_FROM-kept"
  fi
  [[ -z "${ROTATE_SWITCH_TO:-}" ]] || spl_rotate_lane_left "$ROTATE_SWITCH_FROM"
  spl_disp_step CLOSE "$([[ -z "$warn" ]] && echo OK || echo WAIT)" "old window closed; checks:${warn:- one process, map -> $ROTATE_NEW_PANE}; inbox rung again: ${rung:-0}"
  # this id's swap is over: a restart of it may run from here on
  spl_agent_id_unlock "$id"
  spl_lease_log "ROTATE $role $id $ROTATE_RID: pid $ROTATE_OLD_PID -> $ROTATE_NEW_PID"
  [[ "$role" == master ]] || return 0
  ROTATE_RANKED=""
  spl_disp_release
  # FR-044 (spec 061): the fleet lease moved to ANOTHER machine mid-rotation,
  # so this box is standby and its master is never handed the lease back
  # (20261006T1315Z-master on sat: the lease went to the fleet main, RELEASE FAILed
  # and alerted "old session kept" for a pid already gone, every hour)
  spl_lease_read
  # SPL-5333: in fleet mode the fleet loop moves it back (the master able on
  # its next tick, then LEASE_SEAT_HOLD ticks in a row): 78..484 s on sat
  # (n=55, 9 over the old 240 s wait, 2026-11-10..11), so RELEASE waits longer
  if spl_lease_remote || { ! spl_disp_wait_holder "$LEASE_MASTER" "$ROTATE_RELEASE_WAIT" && spl_lease_remote; }; then
    ROTATE_STANDBY="$LH"
    spl_disp_step RELEASE SKIP "standby (lease $LH)"
    return 0
  fi
  if [[ "$LH" != "$LEASE_MASTER" && "$LH" != "$LEASE_MASTER@$ROTATE_BOX" ]]; then
    spl_disp_rank_kept && return 0
    spl_disp_step RELEASE FAIL "the lease is still $LH ${ROTATE_RELEASE_WAIT}s after the release; $LEASE_FAILOVER keeps acting"
    # RETIRE OK has run: the old session is gone, the new one is the master
    spl_rotate_alert master "$ROTATE_RID" RELEASE "the lease did not come back to $LEASE_MASTER" \
      "old session retired (pid $ROTATE_OLD_PID); new session: $LEASE_MASTER@$ROTATE_BOX pid ${ROTATE_NEW_PID:-?}"
    return 1
  fi
  spl_disp_step RELEASE OK "the lease is $LH"
}

# A failure before RETIRE (owner D2): the new session closed, the old one keeps
# the role (for the master: the hold goes, so it takes the lease back), ALERT;
# after an ack timeout the old pane is told where the handoff is (FR-014).
spl_disp_fail() {
  local phase="$1" reason="$2" role id
  spl_disp_unswitch
  reason+="$ROTATE_UNSWITCH_WHY"
  role="$(spl_disp_role)"; id="$(spl_rotate_role_id "$role")"
  # SPL-7073: a limit dialog on the new session is recorded, so the next
  # seat's spawn (this run's failover refresh, 51 s later) does not meet it too
  if [[ "$phase" == SPAWN ]]; then spl_rotate_limit_record "${ROTATE_KIND:-claude}" "$id" "${ROTATE_NEW_DIALOG:-}"; fi
  spl_rotate_restore "$id" "$ROTATE_OLD_PANE" "$ROTATE_NEW_PANE"
  spl_rotate_lane_left "${ROTATE_SWITCH_TO:-}"
  if [[ "$role" == master ]]; then
    spl_disp_release
    spl_lease_remote ||
      spl_rotate_note "$id" dispatch-lease "DISPATCH LEASE: you are ACTIVE again - rotation $ROTATE_RID failed and you keep the master role."
  fi
  spl_disp_step FAIL FAIL "$phase: $reason; the old session (pid $ROTATE_OLD_PID) keeps the role"
  spl_rotate_alert "$role" "$ROTATE_RID" "$phase" "$reason"
  if [[ "$phase" == ACK ]] && spl_rotate_alive "$ROTATE_OLD_PID"; then
    spl_rotate_tmux send-keys -t "$ROTATE_OLD_PANE" -l \
      "Rotation $ROTATE_RID failed; you keep the role. Read $ROTATE_HANDOFF for anything you were interrupted on." 2>/dev/null || true
    sleep 1
    spl_rotate_tmux send-keys -t "$ROTATE_OLD_PANE" Enter 2>/dev/null || true
  fi
  return 0
}

# The workspaces with a desk pinned on this box right now, comma-separated, as
# spl_dispatch_cnf derives them (test workspaces and DISPATCH_SKIP_TENANTS left
# out); empty when none is pinned.
spl_disp_live_workspaces() {
  local org_app state box d out=""
  org_app="$(basename "$PROJ_PATH")"; org_app="${org_app%-orc}"
  state="${SPL_STATE_DIR:-$HOME/.local/share/$org_app/cloud/${ENV:-${LEASE_ENV:-prd}}}"
  box="${DESK_BOX:-$(spl_desk_box_default)}"
  for d in "$state"/desk/*/"$box"/pinned; do
    [[ -e "$d" ]] || continue
    d="${d%/"$box"/pinned}"; d="${d##*/}"
    if [[ " ${DISPATCH_SKIP_TENANTS-} " == *" $d "* ]] || spl_test_workspace "$d"; then continue; fi
    out+="${out:+, }$d"
  done
  echo "$out"
}

# The brief's workspace list replaced by the live one: the brief is rendered
# once by do_spl_dispatch_setup, so a desk pinned since then (ws-b,
# 2026-10-10) was missing from every rotation's seed. A brief that names
# do_spl_dispatch_tenants (spec 158 row S5) carries no list: it passes as is
# (the sed would cut its command at the first dot and freeze a list again).
spl_disp_seed_workspaces() {
  local ws brief; brief="$(cat)"
  if [[ "$brief" == *do_spl_dispatch_tenants* ]]; then printf '%s\n' "$brief"; return 0; fi
  ws="$(spl_disp_live_workspaces)"
  if [[ -z "$ws" ]]; then printf '%s\n' "$brief"; return 0; fi
  printf '%s\n' "$brief" | sed -E "s/(in every workspace: )[^.]*\./\1$ws./"
}

# The orchestrator now: the fleet lease's orch holder (lease.orch, <ID>@<box>
# for a holder on another box, the bare id on this one), else LEASE_ORCH.
spl_disp_live_orch() {
  local h=""
  [[ -r "$LEASE_FILE.orch" ]] && read -r h _ <"$LEASE_FILE.orch"
  case "$h" in
    [acgmq]-[0-9][0-9][0-9]@*) if [[ "${h##*@}" == "$ROTATE_BOX" ]]; then echo "${h%@*}"; else echo "$h"; fi ;;
    [acgmq]-[0-9][0-9][0-9]) echo "$h" ;;
    *) echo "${LEASE_ORCH:-}" ;;
  esac
}

# The brief names the orchestrator it was rendered with ("- **<ID> =
# orchestrator**"); the seed names the live one in its place (SPL-8642: a
# c-002 brief rendered while a-001 held the orch sent 68 retire reports to
# a-001's unread inbox after c-001 took the orch back).
spl_disp_seed_orch() {
  local brief old new
  brief="$(cat)"
  old="$(printf '%s\n' "$brief" | sed -nE 's/^- \*\*([acgmq]-[0-9]{3}) = orchestrator\*\*.*/\1/p' | sed -n 1p)"
  new="$(spl_disp_live_orch)"
  if [[ -z "$old" || -z "$new" || "$old" == "$new" ]]; then printf '%s\n' "$brief"; return 0; fi
  printf '%s\n' "$brief" | sed "s/\b$old\b/$new/g"
}

# The seed (FR-040): the role's brief (do_spl_dispatch_setup renders it) with
# the live workspace list and orchestrator, the rotation line with the ack
# command, the standing rules.
spl_disp_seed() {
  local brief
  brief="$(spl_disp_seed_brief "$1")" || return 1
  printf '%s\n' "$brief" | spl_disp_seed_workspaces | spl_disp_seed_orch
  spl_disp_seed_tail "$1"
}

spl_disp_seed_brief() {
  local id="$1" dir="${DISPATCH_BRIEF_DIR:-$LEASE_DIR/briefs}" brief old
  brief="$dir/brief-dispatcher-$id.md"
  if [[ -f "$brief" ]]; then cat "$brief"
  else
    # spec 061 L6: a role switched to c-00N still has the brief do_spl_dispatch_setup
    # rendered for its legacy id (brief-dispatcher-CLE-002.md, naming CLE-00N
    # inside): use it, every aliased id in it read as its new id
    # SPL-1685: a seat in another vendor's letter (g-002) reads the brief of
    # the same seat in a letter that has one, that seat's id read as its own
    if spl_is_role_seat "$id"; then
      for old in $(spl_role_seat_ids "$id"); do
        [[ "$old" != "$id" && -f "$dir/brief-dispatcher-$old.md" ]] || continue
        sed "s/\b$old\b/$id/g" "$dir/brief-dispatcher-$old.md"; return 0
      done
    fi
    old="$(awk -F'\t' -v id="$id" '$2 == id {print $1; exit}' "$SPOOL_ROOT/agent-id-aliases.tsv" 2>/dev/null)"
    [[ -n "$old" && -f "$dir/brief-dispatcher-$old.md" ]] || return 1
    python3 - "$SPOOL_ROOT/agent-id-aliases.tsv" "$dir/brief-dispatcher-$old.md" <<'PY'
import re, sys
m = {}
for l in open(sys.argv[1]):
    f = l.rstrip("\n").split("\t")
    if len(f) >= 2 and re.fullmatch(r"(CLE|GRK|AGY|QWN)-[0-9]+", f[0]) and re.fullmatch(r"[acgmq]-[0-9]{3}", f[1]):
        m[f[0]] = f[1]
rx = re.compile(r"(?<![A-Za-z0-9-])(" + "|".join(map(re.escape, m)) + r")(?![0-9])") if m else None
s = open(sys.argv[2]).read()
sys.stdout.write(rx.sub(lambda x: m[x.group(1)], s) if rx else s)
PY
  fi
}

# The ack the new session runs, as its seed and its first prompt state it.
spl_disp_ack_cmd() {
  echo "cd $PROJ_PATH && sudo -u ${SPOOL_BOX_USER:-$USER} env SPOOL_ROOT=$SPOOL_ROOT ROTATE_CMD=ack ROTATE_ID=$ROTATE_RID ./run -a do_spl_dispatch_rotate"
}

spl_disp_seed_tail() {
  local id="$1" ack
  ack="$(spl_disp_ack_cmd)"
  cat <<EOF

## Hourly rotation $ROTATE_RID (spec 060)

You are the new $id@$ROTATE_BOX, rotated at $ROTATE_RID: same id, same inbox,
same role. Read $ROTATE_HANDOFF, then your inbox (spool recv --as $id), then
run the ack below. Do not greet; post nothing about the rotation. Without the
ack in ${ROTATE_ACK_TIMEOUT}s you are closed and the previous session keeps
the role.
$(spl_rotate_screen_rule)
$(spl_rotate_stop_rule)
ACK-COMMAND: $ack

$(spl_rotate_open_takes_seed)

Standing rules: agents run as the agent user only; one agent = one small
task. Real lane work is spawned by the dispatcher that took it
(SPEC-spool-fleet-roles.md section 3: /spawn-an-agent), not asked of the
orchestrator. Your reports, the retire report included, go
\`spool-send.sh --to orchestrator\` (today $(spl_disp_live_orch)).
EOF
}

# ---- REFRESH F (FR-029) and DONE ------------------------------------------------

spl_disp_refresh() {
  local f="$LEASE_FAILOVER" rid fpid age pane t0=$SECONDS
  rid="${ROTATE_RID%-master}-failover"
  while (( SECONDS - t0 < ROTATE_SETTLE )); do sleep "$ROTATE_POLL"; done
  spl_lease_read
  if [[ "$LH" != "$LEASE_MASTER" && "$LH" != "$LEASE_MASTER@$ROTATE_BOX" ]]; then
    spl_rotate_log "$rid" REFRESH SKIP "the lease is $LH, not $LEASE_MASTER: $f stays"; return 0
  fi
  fpid="$(spl_rotate_pids "$f" | sed -n 1p)"
  [[ -n "$fpid" ]] || { spl_rotate_log "$rid" REFRESH SKIP "$f has no live process: the next run heals it"; return 0; }
  age="$(spl_rotate_age "$fpid")"; age="${age:-0}"
  if [[ "${ROTATE_FORCE:-0}" != 1 ]] && (( age < ROTATE_DISPATCH_MIN_AGE )); then
    spl_rotate_log "$rid" REFRESH SKIP "young: $f pid $fpid is ${age}s old"; return 0
  fi
  pane="$(spl_rotate_pane_of_pid "$fpid")"
  [[ -n "$pane" ]] || { spl_rotate_log "$rid" REFRESH SKIP "absent: $f pid $fpid is in no tmux pane"; return 0; }
  spl_disp_id_lock "$f" "$rid" || { spl_rotate_log "$rid" REFRESH SKIP "id lock: $SPL_ID_LOCK_WHY"; return 0; }
  spl_disp_begin failover "$rid" "$fpid" "$pane"
  spl_disp_step REFRESH OK "$f pid $fpid, ${age}s old, pane $pane"
  local rc=0
  spl_disp_run || rc=1
  spl_agent_id_unlock "$f"
  return "$rc"
}

spl_disp_run_all() {
  local master_rid="$ROTATE_RID" master_pid="$ROTATE_NEW_PID" rc=0 lost
  date +%s > "$LEASE_DIR/rotate.dispatch.last"
  if [[ -n "${ROTATE_STANDBY:-}" ]]; then
    # standby: the lease is on another machine, so no refresh and no
    # "holds the dispatch lease" note; the ctx ends DONE, nothing resumes
    spl_disp_step DONE OK "fresh $LEASE_MASTER pid ${ROTATE_NEW_PID:-?}; standby (lease $ROTATE_STANDBY): no release, no refresh"
    return 0
  fi
  if [[ -n "${ROTATE_RANKED:-}" ]]; then
    # SPL-2899 F: the failover acts by vendor rank, so it is not refreshed now
    spl_disp_step DONE OK "fresh $LEASE_MASTER pid ${ROTATE_NEW_PID:-?}; the lease stays on $ROTATE_RANKED by vendor rank: no refresh"
    return 0
  fi
  spl_disp_refresh || rc=1
  ROTATE_RID="$master_rid"
  # DONE reads the fresh master again, never assumes it: 20261007T0915Z-master
  # logged "DONE OK fresh c-002" and told the orchestrator it held the lease,
  # while that pid had died during the refresh and the lease was c-003's
  lost="$(spl_disp_master_lost "$master_pid")"
  if [[ -n "$lost" ]]; then
    spl_disp_step DONE "$([[ "$lost" == gone* ]] && echo FAIL || echo WAIT)" \
      "fresh $LEASE_MASTER pid ${master_pid:-?} $lost$( ((rc)) && echo "; the $LEASE_FAILOVER refresh failed (alerted)")"
    spl_rotate_note "$LEASE_ORCH" "$(spl_rotate_ack_task "$ROTATE_RID")" \
      "ROTATION DONE $ROTATE_RID on $ROTATE_BOX, NOT healthy: the fresh $LEASE_MASTER pid ${master_pid:-?} $lost. A dead dispatcher is respawned by ROTATE_CMD=heal (cron). Log: $LEASE_DIR/rotate.log" result
    return 1
  fi
  # through the ctx too: a phase left at the failover's CLOSE reads as in
  # flight, and every later run only resumed it (2026-10-02 11:09Z..)
  spl_disp_step DONE "$( ((rc)) && echo WAIT || echo OK)" "fresh $LEASE_MASTER$( ((rc)) && echo "; the $LEASE_FAILOVER refresh failed (alerted)")"
  spl_rotate_note "$LEASE_ORCH" "$(spl_rotate_ack_task "$ROTATE_RID")" \
    "ROTATION DONE $ROTATE_RID on $ROTATE_BOX: a fresh $LEASE_MASTER holds the dispatch lease$( ((rc)) && echo "; the $LEASE_FAILOVER refresh FAILED, the old one kept"). Log: $LEASE_DIR/rotate.log" result
  return $rc
}

# spl_disp_master_lost PID: why the fresh master is not what DONE reports
# ("gone ...", or the lease elsewhere); empty when PID is a live claude and
# the dispatch lease names the master.
spl_disp_master_lost() {
  spl_lease_read
  spl_rotate_alive "$1" || { echo "gone before DONE (the lease is ${LH:-none})"; return 0; }
  [[ "$LH" == "$LEASE_MASTER" || "$LH" == "$LEASE_MASTER@$ROTATE_BOX" ]] || echo "alive, but the lease is ${LH:-none}"
}

# ---- resume (FR-003) and abort (FR-091) ------------------------------------------

# spl_disp_rotate_left RID: a rotation left mid-way (the ctx in flight)
# takes its role's id lock and is resumed (FR-003), or, when its run is gone
# before SPAWN (spl_rotate_stale) and no boot cut it off (the resume ends
# that: ABORT BOOT), ended as STALE (the lock let go again) so
# this run starts clean (SPL-1837). ROTATE_GO=1: the caller gates afresh; 0:
# it is done. Non-zero: the id lock is held (DISP_IDL) or the resume failed.
spl_disp_rotate_left() {
  local sid
  ROTATE_GO=1
  spl_rotate_ctx_load dispatch && spl_disp_in_flight "$ROTATE_PHASE" || return 0
  sid="$(spl_rotate_role_id "$(spl_disp_role)")"
  spl_disp_id_lock "$sid" "$ROTATE_RID" || { ROTATE_GO=0; spl_rotate_log "$1" GATE SKIP "id lock: $SPL_ID_LOCK_WHY"; return "$DISP_IDL"; }
  if ! spl_rotate_booted_after "$ROTATE_RID" >/dev/null && spl_rotate_stale; then
    [[ "${DRY_RUN:-1}" == 1 ]] || { spl_disp_stale; spl_agent_id_unlock "$sid"; return 0; }
    ROTATE_GO=0; spl_rotate_log "$ROTATE_RID" ABORT PLAN "STALE at $ROTATE_PHASE: its run is gone, nothing spawned; a new rotation starts"; return 0
  fi
  ROTATE_GO=0
  if [[ "${DRY_RUN:-1}" == 1 ]]; then spl_rotate_log "$ROTATE_RID" RESUME PLAN "from $ROTATE_PHASE"; return 0; fi
  spl_rotate_run_alive && { spl_rotate_log "$1" GATE SKIP "rotation $ROTATE_RID is still run by pid $ROTATE_RUN_PID"; return 0; }
  spl_rotate_run_mark
  spl_disp_rotate_resume || return 1
}

# spl_disp_stale: the ctx of a run that is gone before its SPAWN
# (spl_rotate_stale): the seat switch and the hold go back, the old window
# gets its name back, the ctx goes; no FAIL, no alert. The caller gates
# afresh under its own rid (SPL-1837).
spl_disp_stale() {
  local why="run pid ${ROTATE_RUN_PID:-unknown} is gone"
  spl_disp_unswitch
  why+="$ROTATE_UNSWITCH_WHY"
  [[ "$(spl_disp_role)" == master ]] && spl_disp_release
  [[ -n "${ROTATE_OLD_PANE:-}" && -n "${ROTATE_OLD_NAME:-}" ]] && spl_rotate_restore "$(spl_rotate_role_id "$(spl_disp_role)")" "$ROTATE_OLD_PANE" ""
  spl_rotate_log "$ROTATE_RID" ABORT STALE "at $ROTATE_PHASE: $why, nothing was spawned; ctx and hold removed, no alert, a new rotation starts"
  rm -f "$LEASE_DIR/rotate.dispatch.ctx"
}

spl_disp_rotate_resume() {
  local old=0 new=0 role why
  role="$(spl_disp_role)"
  # a reboot cut it off: no session of it is left to keep or fail, so no FAIL
  # blocker; the hold goes and the ctx with it (.state ends ABORT, a terminal
  # phase every reader knows), the next run gates afresh
  if why="$(spl_rotate_booted_after "$ROTATE_RID")"; then
    spl_disp_unswitch
    why+="$ROTATE_UNSWITCH_WHY"
    [[ "$role" == master ]] && spl_disp_release
    spl_rotate_log "$ROTATE_RID" ABORT BOOT "interrupted by boot at $ROTATE_PHASE: $why; ctx and hold removed, no alert"
    rm -f "$LEASE_DIR/rotate.dispatch.ctx"
    return 0
  fi
  spl_rotate_alive "$ROTATE_OLD_PID" && old=1
  [[ -n "$ROTATE_NEW_PID" ]] && spl_rotate_alive "$ROTATE_NEW_PID" && new=1
  spl_rotate_log "$ROTATE_RID" RESUME OK "from $ROTATE_PHASE (old alive=$old, new alive=$new)"
  case "$ROTATE_PHASE:$old$new" in
    SPAWN:11|ACK:11)  spl_disp_from_spawn || return 1 ;;
    RETIRE:11)        spl_disp_from_ack || return 1 ;;
    RETIRE:01|CLOSE:01|ACK:01|RELEASE:01|RELEASE:11) spl_disp_close || return 1 ;;
    *:10|GATE:*|HOLD:*|QUIESCE:*|HANDOFF:*|REFRESH:*)
      spl_disp_fail "$ROTATE_PHASE" "resumed with no live new session"; return 1 ;;
    *) [[ "$role" == master ]] && spl_disp_release
       spl_disp_step FAIL FAIL "resumed at $ROTATE_PHASE with neither session alive - the next run heals"
       spl_rotate_alert "$role" "$ROTATE_RID" "$ROTATE_PHASE" "neither session alive" "" seat-down; return 1 ;;
  esac
  if [[ "$role" == master ]]; then spl_disp_run_all; return $?; fi
  spl_disp_step DONE OK "resumed $ROTATE_RID to its end"
}

spl_disp_rotate_abort() {
  exec 7>> "$LEASE_DIR/rotate.dispatch.lock"
  if ! spl_rotate_ctx_load dispatch || ! spl_disp_in_flight "$ROTATE_PHASE"; then
    echo "no dispatch rotation in flight"; return 0
  fi
  if [[ "${DRY_RUN:-1}" == 1 ]]; then
    spl_rotate_log "$ROTATE_RID" ABORT PLAN "at $ROTATE_PHASE: restore the old session, close the new one, remove the hold"; return 0
  fi
  if [[ "$ROTATE_PHASE" == RETIRE || "$ROTATE_PHASE" == CLOSE || "$ROTATE_PHASE" == RELEASE ]]; then
    [[ "$(spl_disp_role)" == master ]] && spl_disp_release
    spl_rotate_log "$ROTATE_RID" ABORT FAIL "at $ROTATE_PHASE the old session is already being retired: hold removed, nothing to restore"
    return 1
  fi
  spl_rotate_restore "$(spl_rotate_role_id "$(spl_disp_role)")" "$ROTATE_OLD_PANE" "$ROTATE_NEW_PANE"
  [[ "$(spl_disp_role)" == master ]] && spl_disp_release
  spl_disp_step ABORT ABORT "at $ROTATE_PHASE by hand; the old session (pid $ROTATE_OLD_PID) keeps the role"
}
