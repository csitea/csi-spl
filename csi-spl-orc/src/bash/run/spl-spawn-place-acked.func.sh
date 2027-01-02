#!/bin/bash
#------------------------------------------------------------------------------
# THE ACKED ROW (SPL-9543). A placing row whose lane already runs never
# holds the spawn queue (spec 157 section 4.9). On 2026-12-25 from
# about 08:22Z to 08:29Z two rows claimed by hand (spawn-window's
# claim, then a start on the same box) stayed acked after their
# lanes a-029 and a-024 ran: nobody closed them "placed:", the
# spawn-reply close (spl_spawn_place_replied_close) reads only
# remote starts, the stalled row (spl_spawn_place_stalled) waits
# SPAWN_PLACE_LOCK_MIN (30) and runs in the holder's tick only, so
# the tick's "one at a time" held 143 queued rows, 30 of them at
# priority 1, with two boxes at 29 % and 53 % of their CPUs.
# Each tick, holder and home placer alike, before the one at a
# time check, for every acked row with a placement:
#   - a live lane in the fleet lane map whose branch is
#     <ID>-<slug>[-<n>] (spawn-core's name, the pin's bare slug
#     too) runs it: closed "placed: <ID>@<box>"
#   - no such lane, the map read with the hub's answer, quiet
#     SPAWN_PLACE_CLAIM_MIN (10) or more and not a launch that
#     exited 0 with no id read (.place.unread): back in line at
#     its place, one INFO line naming it, who acked it and when
#   - the map not read, or not with the hub's answer: unknown,
#     it keeps holding (SPAWN_PLACE_LOCK_MIN still puts it back)
# A start in progress holds: the placer's own launch runs inside
# its tick or in flight (SPL-9542), a claim's start (spawn-remote
# waits SPAWN_REMOTE_WAIT, 300 s) ends before the claim limit.
# Called by spl_spawn_place_tick (spl-spawn-place.func.sh); SPAWN_PLACE_MAP_CMD
# replaces `lane-map.sh --json` (tests).
#------------------------------------------------------------------------------

# The fleet lane map as one JSON line, or nothing.
spl_spawn_place_acked_map() {
  local out
  if [[ -n "${SPAWN_PLACE_MAP_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    out="$($SPAWN_PLACE_MAP_CMD 2>/dev/null)"
  else
    out="$(timeout "${SPAWN_PLACE_TIMEOUT:-60}" bash "$PROJ_PATH/src/bash/features/spawn-agents/scripts/lane-map.sh" --json 2>/dev/null 6>&-)"
  fi
  grep -m1 '^{' <<<"$out" || :  # read whole first: no early-exit consumer on the producer (lint-sigpipe)
}

# <ID>@<box> of the live lane of MAP whose branch carries SLUG (or its bare
# slug, a hand-<box>- pin taken off), else nothing.
spl_spawn_place_acked_seat() {  # MAP SLUG
  jq -r --arg s "$2" 'def bare: sub("^hand-[a-z0-9]+-|^[a-z0-9]+hand-"; "");
    [.lanes[]? | select(.state == "live") | . as $l | (.branch // "") as $b
     | select([$s, ($s | bare)] | any(. as $x | $x != "" and ($b | test("^\($l.agent_id)-\($x)(-[0-9]+)?$"))))
     | "\(.agent_id)@\(.agent_box)"] | .[0] // empty' <<<"$1" 2>/dev/null
}

# 1b. The acked rows of ROWS: closed when their lane runs, back in line past
# the claim limit with no lane. 0 = one was closed or put back.
spl_spawn_place_acked_free() {  # HOLDER ROWS
  local lines map ok=0 id slug quiet by unread seat n=0 lim
  lim=$(( ${SPAWN_PLACE_CLAIM_MIN:-10} * 60 ))
  lines="$(jq -r --argjson u "$(spl_spawn_place_unread_keep "$2")" '.[] | select(.state == "acked" and (.placement // "") != "")
    | [.ask_id, (.placement | sub("^[^:]*:"; "")), (.quiet_s // 0), (.acked_by // "?"), (.ask_id as $i | $u | index($i) != null)] | @tsv' <<<"$2" 2>/dev/null)"
  [[ -n "$lines" ]] || return 1
  map="$(spl_spawn_place_acked_map)"
  jq -e '.hub == "ok"' >/dev/null 2>&1 <<<"$map" && ok=1
  while IFS=$'\t' read -r id slug quiet by unread; do
    seat="$(spl_spawn_place_acked_seat "$map" "$slug")"
    if [[ -n "$seat" ]]; then
      do_log "INFO ask ${id:0:8} (acked by $by $((quiet / 60)) min ago): its lane $seat runs: closed as placed, it holds the line no more (SPL-9543)"
      spl_spawn_placed_close "$id" "$1" "$seat" >&2 && { spl_spawn_place_failed_clear "$id" "${seat#*@}"; n=$((n + 1)); }
      continue
    fi
    (( ok == 1 && quiet >= lim )) && [[ "$unread" != true ]] || continue
    ! kill -0 "$(cat "$(spool_asks_dir)/.place.flight/$id/pid" 2>/dev/null)" 2>/dev/null || continue  # its launcher still runs (SPL-9730)
    spl_spawn_q_requeue "$id" "$1" || continue
    do_log "INFO ask ${id:0:8} ($slug) was acked by $by $((quiet / 60)) min ago and no lane runs it: back in line at its place after SPAWN_PLACE_CLAIM_MIN ${SPAWN_PLACE_CLAIM_MIN:-10} min (SPL-9543)"
    n=$((n + 1))
  done <<<"$lines"
  (( n > 0 ))
}
