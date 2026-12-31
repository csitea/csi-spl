#!/bin/bash
#------------------------------------------------------------------------------
# The standby rule of a cron job that only ONE box may run (SPL-9637): the
# standby box runs it only while the primary box is off. It is no lock of its
# own: it reads what the lease loop of THIS box writes each minute from the
# hub's box beats (spl-box-health.func.sh, spl-box-bench.func.sh):
#   fleet.health            "<epoch> <verdicts>", the last read of the beats
#   fleet.bench.sent.<box>  the bench record, kept until the box is back
#   fleet.hub-stall         a hub stall episode; wd/held: the beat path fails
# The primary is OFF only when all of it holds:
#   - the verdicts are under 180 s old, and no hub stall is on record
#   - this box itself reads healthy in them (its beats land: the hub works)
#   - the primary has been benched for 15 min or more
#   - the primary's last beat is 15 min old or more, or it has no beat in the
#     whole read (hold + window). The bench alone is no proof: it lasts 30 min
#     after the box is back, and a flapping uplink benches a running box.
# Anything missing, stale or unreadable: NOT off, so the standby does not run.
# Limit: beats cannot tell a box that is off from one cut off from the hub.
#------------------------------------------------------------------------------
# spl_box_primary_off DIR PRIMARY ME NOW: 0 the primary is off, 1 it is not or
# that is not known. Prints one line, the reason, either way.
spl_box_primary_off() {
  local dir="$1" box="$2" me="$3" now="$4" at="" v="" st b _e s benched="" age
  local fresh_s=180 off_s=900
  # in here, not at the top: ./run keeps a file of functions only lazy
  declare -F spl_box_benched >/dev/null || source "${BASH_SOURCE[0]%/*}/spl-box-bench.func.sh" ||
    { echo "the bench reader is missing"; return 1; }
  [[ -e "$dir/wd/held" || -e "$dir/fleet.hub-stall" ]] && { echo "a hub stall is on record: no box is judged"; return 1; }
  { read -r at v <"$dir/fleet.health"; } 2>/dev/null
  [[ "$at" =~ ^[0-9]+$ ]] && jq -e 'type == "object"' >/dev/null 2>&1 <<<"$v" ||
    { echo "no readable box beats"; return 1; }
  (( now - at >= 0 && now - at <= fresh_s )) || { echo "the last read of the box beats is $(( now - at )) s old"; return 1; }
  st="$(jq -r --arg b "$me" '.[$b].state? // "not judged"' <<<"$v" 2>/dev/null)"
  [[ "$st" == healthy ]] || { echo "this box's own beats read ${st:-unknown}"; return 1; }
  while read -r b _e s; do [[ "$b" == "$box" ]] && benched="$s"; done < <(spl_box_benched "$dir" "$now")
  [[ -n "$benched" ]] || { echo "$box is not benched"; return 1; }
  (( benched >= off_s )) || { echo "$box is benched for $benched s only"; return 1; }
  age="$(jq -r --arg b "$box" 'if has($b) then (.[$b].age? | if type == "number" then floor else "unknown" end) else "none" end' <<<"$v" 2>/dev/null)"
  [[ "$age" == none ]] && { echo "$box is off: benched for $benched s, no beat in the whole read"; return 0; }
  [[ "$age" =~ ^[0-9]+$ ]] || { echo "the age of $box's last beat is unknown"; return 1; }
  (( age >= off_s )) || { echo "$box beat $age s ago"; return 1; }
  echo "$box is off: benched for $benched s, last beat $age s ago"
}

# spl_box_standby_gate ROOT NOW: the standby rule of a one-box cron job, from
# box.env (spl_box_key; SPOOL_BOX_ENV). A box with the role finance-standby,
# or whose FINANCE_PRIMARY_BOX names another box, is a standby box: it runs
# only while that primary is off (spl_box_primary_off on ROOT/dispatch).
# Sets SPL_STANDBY (0 or 1) and SPL_STANDBY_LINE (the line to log). Returns
# 0 run, 3 skip (a standby box, the primary not known to be off), 2 refuse
# (a standby box with no box tag, or no other primary named).
# shellcheck disable=SC2034 # SPL_STANDBY and SPL_STANDBY_LINE are read by the caller
spl_box_standby_gate() {
  local root="$1" now="$2" roles primary me why
  SPL_STANDBY=0 SPL_STANDBY_LINE="OK not a standby box"
  roles="$(spl_box_key BOX_CRONS_ROLES)"; primary="$(spl_box_key FINANCE_PRIMARY_BOX)"; me="$(spl_box_key SPOOL_BOX_TAG)"
  [[ " ${roles//,/ } " == *" finance-standby "* || ( -n "$primary" && "$primary" != "$me" ) ]] || return 0
  SPL_STANDBY=1
  [[ -n "$me" ]] || { SPL_STANDBY_LINE="FATAL a standby box needs SPOOL_BOX_TAG in box.env: nothing run"; return 2; }
  [[ "$primary" =~ ^[a-z0-9][a-z0-9-]*$ && "$primary" != "$me" ]] ||
    { SPL_STANDBY_LINE="FATAL a standby box needs FINANCE_PRIMARY_BOX (another box) in box.env: nothing run"; return 2; }
  why="$(spl_box_primary_off "$root/dispatch" "$primary" "$me" "$now")" || { SPL_STANDBY_LINE="SKIP standby: $why"; return 3; }
  SPL_STANDBY_LINE="OK standby runs: $why"
}
