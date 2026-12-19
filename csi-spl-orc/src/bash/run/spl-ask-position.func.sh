#!/bin/bash
#------------------------------------------------------------------------------
# @description Move one queued ask in the spawn queue, directly above or below
# @description another queued ask, on the owner's word (spec 153 3.22.7,
# @description SPL-8623). The `spool ask position` call needs the desk's hub
# @description env (SPOOL_HUB_URL, the desk keys and box): a raw call from an
# @description agent shell has none and refuses "asks need hub mode". This
# @description action reaches the hub the way every ask action does
# @description (spl_asks_hub, the lane map's desk), resolves both ids (or
# @description their first 8 hex digits) against the hub's queued rows and
# @description prints them. A dry run unless DRY_RUN=0.
# @param ASK_ID (required) - the queued ask to move, its id or first 8 hex digits
# @param ASK_ABOVE (optional) - the queued ask it lands directly above, taking its priority; exactly one of ASK_ABOVE and ASK_BELOW
# @param ASK_BELOW (optional) - the queued ask it lands directly below; exactly one of ASK_ABOVE and ASK_BELOW
# @param ASK_OWNER_MSG (required) - the owner message that asked for the move (a lowercase UUID)
# @param ASK_BY (optional) - the acting agent, <ID>@<box>; default as do_spl_ask_ack
# @param DRY_RUN (optional) - 1 (default) prints both rows and the move; 0 moves it
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD (optional) - as do_spl_asks_open
# @example ASK_ID=f6533ac6 ASK_ABOVE=3253c102 ASK_OWNER_MSG=f874b95b-bacc-4f5b-bf3f-77a8d8eaf19f ./run -a do_spl_ask_position
#------------------------------------------------------------------------------

do_spl_ask_position() {
  local side ref rows id other by row out
  local uuid='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  [[ "${ASK_OWNER_MSG:-}" =~ $uuid ]] || { do_log "FATAL ASK_OWNER_MSG must be the owner message id (a lowercase UUID), got '${ASK_OWNER_MSG:-}'"; return 1; }
  if [[ -n "${ASK_ABOVE:-}" && -z "${ASK_BELOW:-}" ]]; then side=above ref="$ASK_ABOVE"
  elif [[ -n "${ASK_BELOW:-}" && -z "${ASK_ABOVE:-}" ]]; then side=below ref="$ASK_BELOW"
  else do_log "FATAL set exactly one of ASK_ABOVE and ASK_BELOW"; return 1; fi
  [[ "${DRY_RUN:-1}" =~ ^[01]$ ]] || { do_log "FATAL DRY_RUN must be 1 or 0"; return 1; }
  spl_asks_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "FATAL the queue lives on the hub and this machine has no hub fleet (LEASE_FLEET in lease.conf)"; return 1; }
  by="$(spl_asks_by)" || return 1
  spl_asks_load || return 1
  [[ "$ASKS_HUB_STATE" != unreachable ]] || { do_log "FATAL the hub did not answer: a queue row is moved only against the hub's book"; return 1; }
  rows="$(jq -c '[.[] | select(.src == "hub" and .state == "queued")]' <<<"$ASKS_ROWS")"
  id="$(spl_asks_resolve "${ASK_ID:-}" "$rows")" || return 1
  other="$(spl_asks_resolve "$ref" "$rows")" || return 1
  [[ "$id" != "$other" ]] || { do_log "FATAL ASK_ID and ASK_${side^^} are the same ask"; return 1; }
  for row in "$id" "$other"; do
    do_log "INFO hub row $(jq -r --arg i "$row" '.[] | select(.ask_id == $i) | "\(.ask_id) position \(.position // "-")/\(.queue_len // "-") priority \(.priority // "-") \(.placement // .summary // "")"' <<<"$rows")"
  done
  if [[ "${DRY_RUN:-1}" == 1 ]]; then
    do_log "INFO DRY_RUN=1: would move ${id:0:8} $side ${other:0:8} by $by (owner msg ${ASK_OWNER_MSG:0:8}); DRY_RUN=0 moves it"
    return 0
  fi
  out="$(spl_asks_hub position --fleet "$LANE_FLEET" --id "$id" "--$side" "$other" --owner-msg "$ASK_OWNER_MSG" --by "$by" 2>&1)" ||
    { do_log "FATAL the hub refused the move: $(spl_asks_hub_reason "$out")"; return 1; }
  do_log "OK ask ${id:0:8} moved $side ${other:0:8} by $by: $(jq -r '.asks[0] | "position \(.position // "-") priority \(.priority // "-")"' <<<"$out" 2>/dev/null)"
}
