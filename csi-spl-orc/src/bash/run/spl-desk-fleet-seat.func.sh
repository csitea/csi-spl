#!/bin/bash
#------------------------------------------------------------------------------
# @description Seat this box's desk in every workspace marked for fleet seating
# @description that has no desk dir here yet, with no root key and no join
# @description token (spec 158 sections 4.3.2 and 10.7, row S2 = T9). It lists
# @description the workspaces with `spool fleet-workspaces`, signed by the
# @description operator workspace's desk key (TENANT_ID, the cron's main
# @description tenant), and for each new one runs do_spl_desk_up with
# @description DESK_PIN_MODE=fleet: the desk mints its own per-workspace key and
# @description enrols it with `spool fleet-enrol` under the same box id.
# @description Spec 10.7's three additions:
# @description   (a) a desk moved to another user (spl_desk_moved_to) is that
# @description       user's: a moved operator desk re-runs this action as that
# @description       user (spl_desk_action_hop); a moved workspace desk is skipped
# @description   (b) a box claimed by one workspace (spl_box_ws_claim, spec 108
# @description       3.5) seats nothing
# @description   (c) a new desk dir has no seated agents, so the action names the
# @description       role seats itself (spl_role_seat 1..3, lease.conf). Only the
# @description       ones with a live window on this box are seated: the role
# @description       seats follow the lease holder's box (spec 10.7, first
# @description       correction). With none live the desk is still enrolled, so
# @description       every listed box holds a desk dir and a live pin.
# @description A box the operator has not listed (403 fleet_box_not_listed), or
# @description one with no pinned operator desk, seats nothing and exits 0.
# @description A workspace the hub says is pinned for this box but that has no
# @description desk dir here is skipped with a WARN: a fresh key would replace
# @description that pin under whoever serves it. Dry run unless DRY_RUN=0 (the
# @description dry run still reads the list: a signed GET, nothing written).
# @description A workspace this box's own never_workspaces lists (SPL-7916,
# @description spl_desk_ws_never) is skipped with an INFO line; limits that do
# @description not read enrol nothing, rc 1. A desk pinned before the limit is
# @description left as it is: its pin is revoked by hand (do_spl_desk_pin).
# @description A role seat whose do_spl_desk_up fails on a pinned desk gets one
# @description more roster read (DESK_RECHECK_SECS), as do_spl_desk_up_all does: announced
# @description then is an INFO line and counts as seated (its announce landed after
# @description its own wait on a fresh sidecar); still absent is a FAIL, rc 1.
# @description The closing line counts the workspaces it skipped, by reason.
# @description A run cut short (a reboot, a timeout) after the pin is finished by
# @description the next one: <desk dir>/.seating names the role seats of an
# @description unfinished run, is written before the pin and goes at the run's end.
# @param ENV (required) - dev or prd
# @param TENANT_ID (required) - the operator workspace, whose pinned desk on
# @param   this box signs the list and the enrolments
# @param DESK_BOX (optional) - default spl_desk_box_default; the box id pinned
# @param   in the operator workspace, and the id enrolled into each workspace
# @param DESK_RECHECK_SECS (optional) - default 20; the second roster read for
# @param   a role seat whose do_spl_desk_up failed
# @param DESK_SIDECAR (optional) - own (default) or service: on a box whose
# @param   service holds the desk connections do_spl_desk_up starts none and waits
# @param   for it (desk-fleet-seat-cron.sh sets it; spec 158 10.7)
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev TENANT_ID=t1 DRY_RUN=0 ./run -a do_spl_desk_fleet_seat
#------------------------------------------------------------------------------
do_spl_desk_fleet_seat() {
  spl_box_env_apply || return 1
  local claim; claim="$(spl_box_ws_claim)"
  [[ -z "$claim" ]] || { do_log "INFO this box belongs to workspace '$claim' alone (spec 108 3.5): the fleet seat seats nothing"; return 0; }
  do_spl_desk_cnf || return 1
  local dry=1
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  local op="${TENANT_ID:-}" box="${DESK_BOX:-$(spl_desk_box_default)}" hub="$SPL_HUB_URL" u od out rc=0 n=0 ws flag
  local skip_moved=0 skip_elsewhere=0 skip_barred=0 # counted by spl_desk_fleet_seat_one
  spl_desk_validate "$op" "$box" none || return 1
  if u="$(spl_desk_action_hop_to "$op" "$box")"; then
    spl_desk_action_hop do_spl_desk_fleet_seat "$u" "$op" "$box" none; return $?
  fi
  od="$(spl_desk_dir "$op" "$box")" && [[ -s "$od/pinned" && -s "$od/keys/box-$box.key" ]] ||
    { do_log "INFO no pinned desk $box of the operator workspace $op ($ENV) as $(id -un): nothing signs the fleet list, nothing seated"; return 0; }
  do_require_bin python3 || return 1
  spl_host_spool || return 1
  if ! out="$(spl_desk_spool "$od" "$box" "$op" "$hub" -- fleet-workspaces 2>&1)"; then
    [[ "$out" == *fleet_box_not_listed* ]] &&
      { do_log "INFO $box is not a fleet desk box in $ENV (FLEET_DESK_CMD=add do_spl_fleet_desk_box lists it, owner's go): nothing seated"; return 0; }
    do_log "FAIL spool fleet-workspaces as $box ($ENV): $(printf '%s' "$out" | tail -n 1 | cut -c1-200)"; return 1
  fi
  local -a seats=()
  mapfile -t seats < <(spl_desk_fleet_role_seats)
  while read -r ws flag; do
    [[ -n "$ws" ]] || continue
    spl_desk_fleet_seat_one "$op" "$ws" "$flag" "$box" "$hub" "$dry" "${seats[@]}" && continue
    case $? in 2) n=$((n + 1)) ;; *) rc=1 ;; esac
  done <<<"$out"
  do_log "$( ((rc)) && echo FAIL || echo OK) fleet seat on $box ($ENV): $n new workspace desk(s)$( ((dry)) && echo ' (DRY_RUN: none touched)'), role seats live here: ${seats[*]:-none}; skipped: $skip_moved moved, $skip_elsewhere pinned elsewhere, $skip_barred barred by never_workspaces"
  return "$rc"
}

# spl_desk_fleet_never <box> <ws>: spl_desk_ws_never's code; only 1 lets the
# caller enrol, any other code refuses and prints why.
spl_desk_fleet_never() {
  # in here, not at top level: that would make this file eager (run-eager-files.tst.sh)
  declare -F spl_desk_ws_never >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-desk-never-ws.func.sh"
  local why rc=0
  why="$(spl_desk_ws_never "$1" "$2")" || rc=$?
  (( rc == 1 )) || echo "${why:-the never_workspaces check of $1 for workspace $2 failed (exit $rc)}"
  return "$rc"
}

# spl_desk_fleet_seat_one <op> <ws> <flag> <box> <hub> <dry> [seat]...: one
# listed workspace. 0 nothing to do, 2 seated (or would be, dry), 1 failed.
spl_desk_fleet_seat_one() {
  local op="$1" ws="$2" flag="$3" box="$4" hub="$5" dry="$6" d drc=0 mv s rc=2 why nrc=0 resume=0
  local -a cut=()
  shift 6
  [[ "$ws" == "$op" ]] && return 0
  [[ "$ws" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "WARN the fleet list holds '$ws', not a workspace id: skipped"; return 0; }
  if mv="$(spl_desk_moved_to "$ws" "$box")"; then
    skip_moved=$((${skip_moved:-0} + 1))
    spl_desk_moved_note "$ws" "$box" "${mv%%$'\t'*}" "${mv#*$'\t'}"; return 0
  fi
  d="$(spl_desk_dir "$ws" "$box")" || drc=$?
  # a desk dir is done only with its pin: a failed enrol or pin leaves the dir
  # and no pinned file, and the next tick resumes it (spec 158 10.7: every
  # listed box holds a desk dir and a live pin; R7 W1 on eb9a971dd)
  # ...and a pinned one with a .seating file was cut before its last seat: its
  # seats are finished, unless the hub no longer lists this box's pin there
  if (( drc == 0 )) && [[ -s "$d/pinned" ]]; then
    [[ -s "$d/.seating" && "$flag" == pinned ]] || return 0
    resume=1
  fi
  (( drc == 0 || drc == 1 )) || return 1
  if [[ "$flag" == pinned ]] && (( ! resume )); then
    skip_elsewhere=$((${skip_elsewhere:-0} + 1))
    do_log "WARN $box is pinned in $ws ($ENV) but has no pinned desk dir here as $(id -un): skipped, a new key would replace the pin of whoever serves it"
    return 0
  fi
  why="$(spl_desk_fleet_never "$box" "$ws")" || nrc=$?
  case $nrc in
    1) ;;
    0) skip_barred=$((${skip_barred:-0} + 1)); do_log "INFO $why: not enrolled, nothing seated"; return 0 ;;
    *) do_log "FAIL $why: not enrolled, nothing seated"; return 1 ;;
  esac
  if (( resume )); then
    # the cut run's own list: after a reboot not every role window is back yet
    mapfile -t cut <"$d/.seating"; set -- "${cut[@]}"
    do_log "INFO the last run was cut before it had seated $* in $ws on $box: finishing it"
  elif (( drc == 0 )); then do_log "INFO desk $box of $ws has a dir and no pin here (an earlier enrol failed): resuming it"; fi
  if (( dry )); then
    (( resume )) && { do_log "INFO DRY_RUN would: seat $* in $ws on $box"; return 2; }
    do_log "INFO DRY_RUN would: make desk $box of $ws, enrol its key with spool fleet-enrol (no root key) and seat: ${*:-none (enrol only)}"
    return 2
  fi
  mkdir -p "$d" && chmod go-rwx "$d" || return 1
  if (( $# == 0 )); then
    rm -f "$d/.seating"
    DESK_FLEET_OP_TENANT="$op" spl_desk_fleet_enrol "$d" "$box" "$ws" "$hub" "" >/dev/null || return 1
    do_log "INFO desk $box of $ws enrolled, no role seat is live on this box"
    return 2
  fi
  (( resume )) || printf '%s\n' "$@" >"$d/.seating" || { do_log "FAIL cannot write $d/.seating"; return 1; }
  for s in "$@"; do
    ( unset ROOT_KEY_JSON SPOOL_JOIN_TOKEN
      TENANT_ID="$ws" DESK_BOX="$box" DESK_AGENT="$s" DESK_PIN_MODE=fleet DESK_FLEET_OP_TENANT="$op" DRY_RUN=0 do_spl_desk_up ) &&
      continue
    # the second roster read of do_spl_desk_up_all (_spl_desk_up_all_recheck):
    # on a fresh sidecar the announce can land just after its own wait. The
    # re-read is the whole retry, never another do_spl_desk_up; still absent
    # stays FAILED (SPL-6856). Only a pinned desk: the wait runs after the pin,
    # so a failed enrol or pin is a fault, never a late announce
    if [[ -s "$d/pinned" ]] && spl_desk_wait_roster "$d" "$box" "$s" "${DESK_RECHECK_SECS:-20}" >/dev/null 2>&1; then
      do_log "INFO $s WAS announced in $ws on $box on the second read: its announce landed after its own wait, not a fault"
    else
      rc=1; do_log "FAIL could not seat $s in $ws on $box"
    fi
  done
  rm -f "$d/.seating"
  return "$rc"
}

# spl_desk_fleet_role_seats: the role seat ids (spl_role_seat 1..3) that have a
# live window on this box, once each, one per line.
spl_desk_fleet_role_seats() {
  local n id live=" "
  live+="$(spl_desk_live_agents | tr '\n' ' ')"
  for n in 1 2 3; do
    id="$(spl_role_seat "$n")" || continue
    [[ "$live" == *" $id "* ]] || continue
    live="${live/ $id / }"
    printf '%s\n' "$id"
  done
}

# spl_desk_fleet_enrol <state dir> <box> <ws> <hub> <root key json>: the
# DESK_PIN_MODE=fleet half of spl_desk_pin. Mints (or reuses) the desk's own
# key and enrols it into <ws> with `spool fleet-enrol`, signed by the operator
# workspace's desk (DESK_FLEET_OP_TENANT, same box id) on this box. No root key
# and no join token are read or taken. Prints the box public key; logs to stderr.
spl_desk_fleet_enrol() {
  local d="$1" box="$2" ws="$3" hub="$4" op="${DESK_FLEET_OP_TENANT:-}" od pub out why nrc=0
  [[ -z "$5" && -z "${SPOOL_JOIN_TOKEN:-}" ]] ||
    { do_log "FATAL DESK_PIN_MODE=fleet takes no ROOT_KEY_JSON or SPOOL_JOIN_TOKEN: the fleet enrolment needs neither" >&2; return 1; }
  [[ -n "$op" && "$op" != "$ws" ]] ||
    { do_log "FATAL DESK_PIN_MODE=fleet needs DESK_FLEET_OP_TENANT, the operator workspace (not $ws)" >&2; return 1; }
  why="$(spl_desk_fleet_never "$box" "$ws")" || nrc=$?
  (( nrc == 1 )) || { do_log "FATAL DESK_PIN_MODE=fleet: $why" >&2; return 1; }
  od="$(spl_desk_dir "$op" "$box")" && [[ -s "$od/pinned" && -s "$od/keys/box-$box.key" ]] ||
    { do_log "FATAL DESK_PIN_MODE=fleet: no pinned desk $box of $op here to sign the enrolment" >&2; return 1; }
  mkdir -p "$d/keys" && chmod go-rwx "$d" "$d/keys" || { do_log "FATAL cannot create $d/keys" >&2; return 1; }
  pub="$(spl_desk_box_pub "$d" "$box" "$ws" "$hub")" || { do_log "$pub" >&2; return 1; }
  out="$(spl_desk_spool "$od" "$box" "$op" "$hub" -- fleet-enrol --tenant "$ws" --new-key "$d/keys/box-$box.key" 2>&1)" ||
    { do_log "FATAL spool fleet-enrol $box into $ws: $(printf '%s' "$out" | tail -n 1 | cut -c1-200)" >&2; return 1; }
  printf '%s\n' "$pub" >"$d/pinned"
  do_log "INFO enrolled $box ($pub) in $ws at $hub (fleet, signed by the $op desk)" >&2
  cat "$d/pinned"
}

# spl_desk_pin_how: how a first run of do_spl_desk_up pins its desk, for the
# dry run line: fleet enrolment, join token or the root key's hub-pin.
spl_desk_pin_how() {
  if [[ "${DESK_PIN_MODE:-root}" == fleet ]]; then echo 'spool fleet-enrol (fleet, no root key)'
  elif [[ -n "${SPOOL_JOIN_TOKEN:-}" ]]; then echo 'spool join (join token)'
  else echo hub-pin; fi
}
