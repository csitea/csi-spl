#!/bin/bash
#------------------------------------------------------------------------------
# A REVIEWED LANDING MAY START WHILE PRIORITY 1 JOBS WAIT (SPL-9747, spec 150
# section 3.4.1; owner HUM-10, t1 d51bae23, 2026-12-27, msg f60f6faa: "Prior 2
# and prior 3 can complete only if and only if there is capacity to start the
# prior 1 at the same time", msg 97a923c5 on form d5118a4f: "Yes, landing jobs
# of priority 2 and 3 no longer wait for priority 1. If both can go, priority
# 1 still goes first"). A queued LAND row of priority 2 or 3 whose brief
# states its PASS and its GO passes PRIO-01 first (spl_spawn_place_p1_hold,
# spl_spawn_claim_p1) and the priority barrier (spl_spawn_place_held_jq)
# while the boxes have a free place for every priority 1 row that can start
# and one more for it, or while no priority 1 row can start. It waits while a
# LAND row of a higher priority that can start is queued. The start order
# stays: a priority 1 row in the placer's line starts before it, and a
# priority 2 row in line before a priority 3 landing (spl_spawn_place_band).
# Every other hold (After:, pause, room, cordon, vendor, pin) still judges it.
# The places: spl-spawn-place-land-places.func.sh. Both are sourced by
# spl-spawn-place.func.sh. A read that fails lets no landing pass.
#------------------------------------------------------------------------------

# 0 = the LAND brief BRIEF states a PASS and a GO: "GO <sha>" or "GO given"
# (do_spl_review_go's lander), or the holder's hand forms; "no GO", "without
# GO" and "without a GO" are none.
spl_spawn_place_land_go() {  # BRIEF
  local t
  t="$(sed -E 's/\b([Nn]o|[Ww]ithout|[Ww]ithout a) GO\b//g' "$1" 2>/dev/null)" || return 1
  grep -qE '\bPASS\b' <<<"$t" &&
    grep -qE '\bGO [0-9a-f]{7,40}\b|\bGO (and RELEASE )?given\b|\b(HAND|holder) GO\b|\bGO by (hand|the (dispatch )?holder)\b' <<<"$t"
}

# The LAND rows of ROWS (marked: _d; a claim's own row) that pass, one ask id
# a line in SPAWN_PLACE_LAND_PASS; SPAWN_PLACE_LAND_WHY = why the others wait
# ("<ask8>: <why>", "; " between). After spl_spawn_q_p1_r of ALL; keeps its
# REPLY. CLAIM 1: ROWS is no placer's line, so nothing starts a priority 1 row
# first (spl_spawn_place_land_first). A landing pinned to a box where a pinned
# priority 1 row goes first (SPL_SPAWN_P1_PINS) passes nothing; one with no pin
# stays off that box (spl_spawn_place_pin_mark, SPL-9956).
spl_spawn_place_land_pass() {  # ALL ROWS [CLAIM]
  local id slug prio row why p1="${SPL_SPAWN_P1_AHEAD:-}"
  SPAWN_PLACE_LAND_PASS="" SPAWN_PLACE_LAND_WHY=""
  declare -F spl_spawn_q_p1_r >/dev/null || return 0  # the priority 1 rows are not known
  [[ -z "${REPLY:-}" || -n "$p1" ]] || return 0       # nor when the queue could not be read
  # shellcheck disable=SC2034 # spl_spawn_place_pin_r sets them
  local REPLY PIN_SLUG PIN_KNOWN
  set -- "$(spl_spawn_place_filed "$1")" "$2" "${3:-}"  # a LAND row aged above another holds it no more than the barrier does (SPL-9908)
  unset SPL_LAND_PICK SPL_LAND_LEFT
  # shellcheck disable=SC2034 # read by spl_spawn_place_land_box and _places
  declare -gA SPL_LAND_PICK=() SPL_LAND_LEFT=()
  while IFS=$'\x1f' read -r id slug prio row; do
    [[ -n "$id" ]] || continue
    spl_spawn_place_brief_r "$slug"
    if ! spl_spawn_place_land_go "$REPLY"; then why="its brief states no PASS and GO"
    elif why="$(spl_spawn_place_land_above "$1" "$2" "$prio")"; then :
    elif spl_spawn_place_pin_r "$slug"; [[ -n "$REPLY" && $'\n'"${SPL_SPAWN_P1_PINS:-}" == *$'\n'"$REPLY"$'\t'* ]]; then why="a priority 1 row pinned to $REPLY goes first there (SPL-9956)"
    elif [[ -z "$p1" ]]; then why=""
    elif why="$(spl_spawn_place_land_first "$2" "${3:-}")"; then :
    elif spl_spawn_place_land_fits "$row"; then why=""
    else why="$REPLY"; fi
    if [[ -z "$why" ]]; then SPAWN_PLACE_LAND_PASS+="${SPAWN_PLACE_LAND_PASS:+$'\n'}$id"
    else SPAWN_PLACE_LAND_WHY+="${SPAWN_PLACE_LAND_WHY:+; }${id:0:8}: $why"; fi
  done < <(jq -r --arg p1 "$p1" --slurpfile a <(printf '%s' "$1") "$(spl_spawn_place_prio_jq)$(spl_spawn_place_review_row_jq)"'
    ($p1 != "" or any($a[0][]; .state == "queued" and eprio == 2)) as $held
    | .[] | select($held and .state == "queued" and landrow) | eprio as $p | select($p == 3 or ($p == 2 and $p1 != ""))
    | [.ask_id, (.placement // "" | sub("^[^:]*:"; "")), ($p | tostring), tojson] | join("\u001f")' <<<"$2" 2>/dev/null)
}

# 0 = a LAND row of ALL above priority PRIO is queued and can start (the test
# of a stuck priority 1 row, spl_spawn_q_p1_stuck): the words on stdout.
spl_spawn_place_land_above() {  # ALL ROWS PRIO
  local id p row list REPLY
  list="$(jq -r --argjson n "$3" --slurpfile r <(printf '%s' "$2") "$(spl_spawn_place_prio_jq)$(spl_spawn_place_review_row_jq)"'
    ($r[0] | map(select(._d == true) | .ask_id)) as $d
    | .[] | select(.state == "queued" and eprio < $n) | select(landrow or (.ask_id as $i | $d | index($i) != null))
    | [.ask_id, (eprio | tostring), tojson] | join("\u001f")' <<<"$1" 2>/dev/null)" || { printf 'the queue could not be read'; return 0; }
  while IFS=$'\x1f' read -r id p row; do
    [[ -n "$id" ]] || continue
    ! spl_spawn_place_unlaunchable "$row" && ! spl_spawn_q_p1_stuck "$row" || continue
    printf 'the priority %s landing %s goes first' "$p" "${id:0:8}"; return 0
  done <<<"$list"
  return 1
}

# 0 = a priority 1 row that can start now is queued, and nothing here starts it
# first: it is not in ROWS (a home placer), the placer cannot launch it (_l
# false), or this is a CLAIM. Can start now:
# it has no hold line, or a room hold (the places are counted after this). One
# on another hold keeps its place reserved (spl_spawn_place_land_fits).
spl_spawn_place_land_first() {  # ROWS CLAIM
  local id row ids="" list REPLY
  list="$(jq -r 'select(.state == "queued") | [.ask_id, tojson] | join("\u001f")' <<<"$SPL_SPAWN_P1_AHEAD" 2>/dev/null)" ||
    { printf 'a priority 1 row could not be read'; return 0; }
  [[ -n "$2" ]] || ids="$(jq -r '.[] | select(._l != false) | .ask_id' <<<"$1")"
  while IFS=$'\x1f' read -r id row; do
    [[ -n "$id" ]] && ! grep -qxF -e "$id" <<<"$ids" || continue
    spl_spawn_q_p1_why_r "$row"
    [[ -z "$REPLY" || "$REPLY" == "no room: "* ]] || continue
    printf 'the priority 1 row %s can start: it goes first' "${id:0:8}"; return 0
  done <<<"$list"
  return 1
}
