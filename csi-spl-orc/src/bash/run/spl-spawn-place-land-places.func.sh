#!/bin/bash
#------------------------------------------------------------------------------
# The free places of the boxes for a reviewed landing beside the waiting
# priority 1 rows (SPL-9747, spec 150 section 3.4.1): how many lanes each box
# takes at once, and whether they are enough. Who may pass at all:
# spl-spawn-place-land-pass.func.sh. Sourced by spl-spawn-place.func.sh.
#------------------------------------------------------------------------------

# 0 = the boxes have a free place for every priority 1 row that can start
# (SPL_SPAWN_P1_AHEAD) and one more for the LAND row ROW at the same time; else
# the words in REPLY. Pinned rows take their box first, any other the box with
# the most places left that takes its vendor. A priority 1 row somebody is
# starting is in its box's load already (spl_spawn_place_fill_coming).
spl_spawn_place_land_fits() {  # ROW
  local id place pin kind row list rows=() rest=()
  local -A left=()
  list="$(jq -r "$(spl_spawn_place_land_row_jq)" <<<"$SPL_SPAWN_P1_AHEAD" 2>/dev/null)" || { REPLY="a priority 1 row could not be read"; return 1; }
  while IFS=$'\x1f' read -r id kind place; do
    [[ -n "$id" ]] || continue
    [[ $'\n'"${SPAWN_PLACE_FILL_ACKED:-}" != *$'\n'"$id"$'\t'* && ! -s "$(spool_asks_dir)/.place.flight/$id/box" ]] || continue
    SPAWN_PLACE_ONLY_BOX="" spl_spawn_place_pin_r "$place"
    row="$REPLY"$'\x1f'"$kind"$'\x1f'"the priority 1 row ${id:0:8}"
    if [[ -n "$REPLY" ]]; then rows+=("$row"); else rest+=("$row"); fi
  done <<<"$list"
  IFS=$'\x1f' read -r id kind place < <(jq -r "$(spl_spawn_place_land_row_jq)" <<<"$1")
  spl_spawn_place_pin_r "$place"  # a home placer: this box
  rows+=("${rest[@]}" "$REPLY"$'\x1f'"$kind"$'\x1f'"it beside every priority 1 row that can start")
  for row in "${rows[@]}"; do
    IFS=$'\x1f' read -r pin kind id <<<"$row"
    spl_spawn_place_land_box "$pin" "$kind" || { REPLY="no box has room for $id"; return 1; }
    left[$REPLY]=$(( ${left[$REPLY]:-${SPL_LAND_LEFT[$REPLY]}} - 1 ))
  done
}
# A function, not a constant: run.sh loads a file with a top-level one on every run.
spl_spawn_place_land_row_jq() { printf '%s' '(.placement // "") as $p | [.ask_id, (if $p | test(":") then $p | sub(":.*$"; "") else "" end), ($p | sub("^[^:]*:"; ""))] | join("\u001f")'; }

# REPLY = the box with the most places left (LEFT of the caller, else
# SPL_LAND_LEFT) that takes a lane of KIND now, PIN only when it is set; 1 =
# none. One pick a vendor (agy and mistral with no vendor, as the placer asks
# it); past SPAWN_PLACE_LAND_BY (epoch s, the claim) no further pick is asked.
spl_spawn_place_land_box() {  # PIN KIND
  local kind="$2" out b n top=0
  REPLY=""
  [[ "$kind" != agy && "$kind" != mistral ]] || kind=""
  if [[ ! -v "SPL_LAND_PICK[k$kind]" ]]; then
    [[ -z "${SPAWN_PLACE_LAND_BY:-}" ]] || (( $(date +%s) < SPAWN_PLACE_LAND_BY )) || return 1
    SPL_LAND_PICK[k$kind]="$(BOX_PICK_KIND="$kind" BOX_PICK_REVIEW_SEAT=0 spl_spawn_place_pick_out </dev/null)"
  fi
  out="${SPL_LAND_PICK[k$kind]}"
  while IFS= read -r b; do
    [[ -n "$b" && ( -z "$1" || "$b" == "$1" ) ]] || continue
    [[ -v "SPL_LAND_LEFT[$b]" ]] || spl_spawn_place_land_places "$b" "$out"
    n="${left[$b]:-${SPL_LAND_LEFT[$b]}}"
    (( n > top )) && REPLY="$b" top="$n"
  done < <(awk '$1 == "BOX" && !/not picked|  CORDONED |  DEGRADED |  RECOVERING |AT CAP/ { print $2 }' <<<"$out")
  [[ -n "$REPLY" ]]
}

# SPL_LAND_LEFT[BOX] = how many more lanes BOX takes at once: the starts that
# keep its load5 at or under the high mark of its band, each counted as the
# fill counts it (spl_spawn_place_per_start), less those that are coming, and
# never past its agent ceiling. No load line or no agent count: 0. Its lane cap
# is judged only once it is reached (the pick prints it only then).
spl_spawn_place_land_places() {  # BOX PICK_OUT
  local line n k room=0 ceil="${SPOOL_AGENT_CEILING:-40}"
  SPL_LAND_LEFT[$1]=0
  line="$(grep -E "^BOX $1 " <<<"$2" | tail -1)"
  [[ "$line" =~ load5\ ([0-9.]+)\ +cpus\ ([1-9][0-9]*)\ .*\ band\ ([0-9]+)\.\.([0-9]+)\  ]] || return 0
  k="$(spl_spawn_place_fill_coming "$1")"
  n="$(awk -v l="${BASH_REMATCH[1]}" -v c="${BASH_REMATCH[2]}" -v hi="${BASH_REMATCH[4]}" -v k="$k" -v p="$(spl_spawn_place_per_start "$1")" \
    'BEGIN { print int((hi * c / 100 - l) / p - k + 1e-9) }')"
  if [[ "$1" == "${ASKS_BOX:-}" ]]; then
    room="$(spl_spawn_place_windows)"
    [[ "$room" =~ ^[0-9]+$ ]] || return 0
    room=$(( ceil - room ))
  else
    [[ -v "SPL_LAND_PICK[live]" ]] || SPL_LAND_PICK["live"]="$(spl_lane_spool box-stats list --since 15m 2>/dev/null </dev/null)"
    room="$(jq -r --arg b "$1" '[.rows[]? | select(.box == $b)] | max_by(.at) | .agents_live // empty' <<<"${SPL_LAND_PICK[live]}" 2>/dev/null)"
    [[ "$room" =~ ^[0-9]+$ ]] || return 0
    room=$(( ceil - room - k ))
  fi
  SPL_LAND_LEFT[$1]=$(( n < room ? n : room ))
}
