#!/bin/bash
#------------------------------------------------------------------------------
# @description Park spawn asks of a paused topic out of the queue as state
# @description paused, so the topic's unpause queues them all over by their
# @description priority (spec 179 5.2 row 9; SPL-7075, CSI-144; owner HUM-10,
# @description 2026-12-03: paused topics' rows "should be removed from the
# @description queue" and on unpause "queued all over according to their
# @description priority"). The hub pauses a topic's queued asks itself on the
# @description pause; this action is for asks that left the queue another way
# @description first (declined by hand while their topic was paused): it reads
# @description each ask from PAUSED_ASKS_FILE (the first uuid of a line, `#`
# @description lines skipped) and, when the hub holds it declined or queued
# @description and its discussion still reads paused, runs `spool ask pause`.
# @description A live topic, another state or a failed read parks nothing
# @description (one line each). A dry run unless DRY_RUN=0.
# @param PAUSED_ASKS_FILE (required) - the asks to park, one per line: the first uuid of the line is the ask id
# @param DRY_RUN (optional) - 1 (default) or 0
# @param ASK_BY (optional) - the acting agent, <ID>@<box>; default this machine's orchestrator at its box
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD (optional) - as do_spl_asks_open
# @param SPAWN_PLACE_PAUSED_CMD (optional, tests) - as do_spl_spawn_place: the topic pause read
# @example PAUSED_ASKS_FILE=/var/spool-hub/dispatch/paused-queue-rows.txt ./run -a do_spl_paused_asks_park
# @example PAUSED_ASKS_FILE=/var/spool-hub/dispatch/paused-queue-rows.txt DRY_RUN=0 ./run -a do_spl_paused_asks_park
#------------------------------------------------------------------------------
do_spl_paused_asks_park() {
  local dry=1 by rows id rc=0 n=0
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  [[ -r "${PAUSED_ASKS_FILE:-}" ]] || { do_log "FATAL PAUSED_ASKS_FILE is not a readable file: ${PAUSED_ASKS_FILE:-}"; return 1; }
  local f
  for f in spl-lane-map spl-asks-open spl-spawn-queue spl-spawn-place; do
    # shellcheck source=/dev/null # a run file of this tree, named by the loop
    declare -F "do_${f//-/_}" >/dev/null || source "$PROJ_PATH/src/bash/run/$f.func.sh" || return 1
  done
  spl_asks_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "FATAL no fleet hub on this machine: the asks live there"; return 1; }
  by="$(spl_asks_by)" || return 1
  rows="$(spl_asks_hub_list)" || { do_log "FATAL the hub did not answer the asks read: nothing parked"; return 1; }
  while IFS= read -r id; do
    spl_paused_ask_park_one "$id" "$rows" "$by" "$dry"
    case $? in 0) n=$((n + 1)) ;; 1) rc=1 ;; esac
  done < <(spl_paused_asks_first_per_line "$PAUSED_ASKS_FILE")
  do_log "INFO $n ask(s) $([[ $dry -eq 1 ]] && echo "would be parked (dry run)" || echo parked) as paused"
  return $rc
}

# The first uuid of each non-comment line of FILE, lower case, once each.
# The last line counts with or without its newline (SPL-7183).
spl_paused_asks_first_per_line() {  # FILE
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    grep -oiE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' <<<"$line" | sed -n 1p
  done <"$1" | tr 'A-F' 'a-f' | awk '!seen[$0]++'
}

# Park one ask: 0 = parked (or would be), 1 = failed, 2 = skipped.
spl_paused_ask_park_one() {  # ID ROWS BY DRY
  local id="$1" cur st topic out
  cur="$(jq -c --arg i "$id" '.[] | select(.ask_id == $i)' <<<"$2")"
  [[ -n "$cur" ]] || { do_log "WARN ask ${id:0:8}: not on the hub (pruned after 7 days?): not parked"; return 1; }
  st="$(jq -r '.state' <<<"$cur")"
  case "$st" in
    paused) do_log "INFO ask ${id:0:8} is already paused"; return 2 ;;
    declined | queued) ;;
    *) do_log "INFO ask ${id:0:8} is $st: not parked (only declined or queued asks are)"; return 2 ;;
  esac
  topic="$(jq -r '.discussion // ""' <<<"$cur")"
  [[ -n "$topic" ]] || { do_log "WARN ask ${id:0:8} names no discussion: not parked"; return 1; }
  out="$(spl_spawn_topic_paused "$topic")"
  case $? in
    0) ;;
    1) do_log "INFO ask ${id:0:8}: topic ${topic:0:8} is live: not parked (re-enqueue it instead)"; return 2 ;;
    *) do_log "WARN ask ${id:0:8}: topic ${topic:0:8} pause read failed (${out:-no answer}): not parked"; return 1 ;;
  esac
  [[ "$4" -eq 1 ]] && { do_log "DRY ask ${id:0:8} ($st, topic ${topic:0:8} paused) would be parked as paused"; return 0; }
  out="$(spl_asks_hub pause --fleet "$LANE_FLEET" --id "$id" --by "$3" --reason "topic paused" 2>&1)" || # the reason: no hand pause (store AskParkReason)
    { do_log "WARN ask ${id:0:8}: the hub refused the pause: $(tail -1 <<<"$out")"; return 1; }
  if spool_ask_journal_get "$id" >/dev/null 2>&1; then
    spool_ask_journal_set "$id" '{"state":"paused","closed_by":"","reason":"","synced":true}' pause "$3" ||
      do_log "WARN ask ${id:0:8}: parked on the hub, the local journal did not take it"
  fi
  do_log "OK ask ${id:0:8} ($st) parked as paused: topic ${topic:0:8} unpause queues it by priority"
}
