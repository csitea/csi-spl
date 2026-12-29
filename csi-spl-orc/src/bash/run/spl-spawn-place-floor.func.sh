#!/bin/bash
#------------------------------------------------------------------------------
# REFACTOR FIRST UNDER ITS FLOOR (SPL-9837, spec 157 section 4.18; owner
# HUM-10, 2026-12-28, msg fe022442, form 6bd06ea2 = A). While the last 24 h
# share of refactor is under the floor (spl_spawn_share_floor: cnf
# env.box.spawn_share.refactor_floor, 10 %) and a box is under its load band,
# the next pick of a priority 2..5 is its oldest refactor row that can start.
# Before, a priority 2 or 3 head went in strict queue order, so a waiting
# refactor row never got a turn (3 % of the starts of 24 h). Sourced by
# spl-spawn-place.func.sh.
#------------------------------------------------------------------------------

# 3b. The row to start, with its box (_b), or nothing. ROWS are the rows of the
# highest priority in line that can start (spl_spawn_place_top), so none of a
# higher priority is passed; HEAD at priority 1, or one a priority 1 row waits
# on (SPAWN_PLACE_P1_EXEMPT), is never passed. The cheap reads come first: the
# box pick is asked only while the share is under the floor. The row carries _f:
# when the launcher holds it (spl_spawn_place_take_next, or later
# spl_spawn_place_flight_land for a start on another box), SPAWN_PLACE_FLOOR_HELD
# ends the floor picks of this run, and it goes on in the queue's order: at most
# one held floor row, or a few of them would stop every other row (R7 W2).
spl_spawn_place_floor_pick() {  # HEAD ROWS
  local cand row box floor
  [[ -z "${SPAWN_PLACE_FLOOR_HELD:-}" ]] || return 0
  [[ " ${SPAWN_PLACE_P1_EXEMPT:-} " != *" $(jq -r .ask_id <<<"$1") "* ]] || return 0
  cand="$(jq -c --argjson h "$1" "$(spl_spawn_place_prio_jq)"'($h | eprio) as $hp
    | [.[] | select($hp > 1 and .state == "queued" and ._l != false and .class == "refactor" and eprio == $hp)]
    | sort_by(.filed_priority != null, .enqueued_at // "", .position) | .[]' <<<"$2")"  # an aged row after those filed at this number (SPL-9908)
  [[ -n "$cand" ]] || return 0
  floor="$(spl_spawn_share_floor)"
  jq -e '.under' >/dev/null <<<"$floor" || return 0
  while IFS= read -r row; do
    box="$(spl_spawn_place_floor_box "$row")" || continue
    do_log "INFO refactor floor pick: ask $(jq -r '"\(.ask_id[0:8]) (\(.placement // ""), priority \(.priority // 3), queue position \(.position))"' <<<"$row") goes first in its priority on $box: refactor is $(jq -r '"\(.now)% of the last 24 h, under \(.pct)%"' <<<"$floor") (SPL-9837)" >&2
    jq -c --arg b "$box" '._b = $b | ._f = true' <<<"$row"; return 0
  done <<<"$cand"
}

# The box under its load band that takes ROW: its hold box or its pin, else the
# load pick's box, else the next one that passes (spl_spawn_place_fill_judge);
# 1 when there is none.
spl_spawn_place_floor_box() {  # ROW
  local place box kind out off n boxes
  place="$(jq -r '.placement // ""' <<<"$1")"
  box="$(jq -r '._b // ""' <<<"$1")"
  [[ -n "$box" ]] || { spl_spawn_place_pin_r "${place#*:}"; box="$REPLY"; }
  off="$(spl_spawn_place_failed_boxes "$1")"
  kind="${place%%:*}"; [[ "$kind" != agy ]] || kind=""
  out="$(BOX_PICK_KIND="$kind" BOX_PICK_REVIEW_SEAT=0 spl_spawn_place_pick_out)"
  mapfile -t boxes < <(spl_spawn_place_fill_boxes "$out")
  for n in "${boxes[@]}"; do
    [[ ( -z "$box" || "$n" == "$box" ) && " $off " != *" $n "* ]] || continue
    spl_spawn_place_fill_judge "$n" "$out" && { printf '%s' "$n"; return 0; }
  done
  return 1
}
