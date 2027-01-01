#!/bin/bash
#------------------------------------------------------------------------------
# @description Compare THIS box's agent windows, agent processes and live lanes
# @description (SPL-9721; owner HUM-10, t1 f11c6364, msg 8e3659e2: "compare the
# @description amount of agents in the tmux and the processes and the lanes , it
# @description should be +-10% the same"). windows: the agent ids with a live
# @description tmux pane (spl_lane_live_here); processes: the ids with a running
# @description vendor CLI (spl_lane_procs_here); lanes: the box's live rows on
# @description the hub, and a paused one that still has a window or a process.
# @description An agent with no id (spl_lane_idless_here) counts as a process
# @description and a lane (the Lanes page lists it), and as a window when it has
# @description one. A lane its work window closed (SPL-10331: the record
# @description <spool>/<ID>/lifetime/work-window-held, and no process) is in
# @description none of the three; the line says how many. Prints one line: the
# @description three numbers and each agent that is
# @description not in all three, with what it lacks. The box-stats tick
# @description (do_post_box_stats, every 5 min) runs the same comparison and
# @description keeps its state: numbers more than 10 % and at least 2 apart on
# @description two readings in a row, or a live lane with no window and no
# @description process for 30 min, raise ONE #alerts post naming those agents;
# @description it is edited to Cleared when a reading is in order again. It ends
# @description no process, closes no window and writes no lane row. This action
# @description only prints; it writes no state and raises no alert.
# @param LANE_COMPARE_GONE_S (optional) - s a live lane may have no window and no process before it is named, default 1800
# @param LANE_FLEET / LANE_ENV / LANE_TENANT / LANE_DESK_BOX (optional) - as do_spl_lane_map
# @example ./run -a do_spl_lane_compare
#------------------------------------------------------------------------------

do_spl_lane_compare() {
  declare -F spl_lane_init >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-map.func.sh"
  spl_lane_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "FATAL the lanes live on the hub: set LANE_FLEET (or LEASE_FLEET in lease.conf)"; return 1; }
  local hub rows doc
  hub="$(spl_lane_hub --fleet "$LANE_FLEET" --state live 2>/dev/null)" && jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$hub" ||
    { do_log "FATAL the hub did not answer: the lanes were not read"; return 2; }
  rows="$(spl_lane_merge "$hub" '[]')" || return 1
  doc="$(spl_lane_compare_doc "$rows" "$(spl_lane_live_here)" '{}')" || { do_log "FATAL tmux or the process table cannot be read"; return 2; }
  spl_lane_compare_line "$doc"
}

# The comparison as JSON {windows, procs, lanes, apart, off, miss, gone, stale}:
# apart: this reading is out of the limit; off: how many in a row; miss: each
# agent not in all three and what it lacks; gone: {<id>: <first seen>} of the
# live lanes with neither window nor process; stale: those past the limit.
# STATE: the last reading's (a reading over 15 min old starts a new row).
# held (only when there is one): the lanes left out of all of it, closed by their
# work window (the record spl_work_window_lane_why reads) and with no process.
# 1 when the windows or the processes were not read: no reading, no verdict.
spl_lane_compare_doc() {  # ROWS WIN (JSON array or null) STATE
  local procs noid rec="" f max="${LANE_COMPARE_GONE_S:-1800}"
  [[ "$max" =~ ^[0-9]+$ ]] || max=1800
  _lane_proc_libs
  procs="$(spl_lane_procs_here)"; noid="$(spl_lane_idless_here)"
  [[ "${2:-null}" != null && "$procs" != null && "$noid" != null ]] || return 1
  # the dir of an agent is <ID>, also <ID>@<this box>; no process started here
  for f in "${SPOOL_ROOT:-/var/spool-hub}"/*/lifetime/work-window-held; do
    [[ -f "$f" ]] && f="${f%/lifetime/work-window-held}" && f="${f##*/}" && rec+=" ${f%"@$LANE_BOX"}"
  done
  jq -c --arg rec "$rec" --arg box "$LANE_BOX" --arg rx "^${SPOOL_AGENT_ID_NEW_RX}$" --argjson win "$2" --argjson proc "$procs" --argjson noid "$noid" \
    --argjson st "${3:-{\}}" --argjson now "$(date +%s)" --argjson max "$max" '
    ([$noid[] | "\(.name) (no id)"]) as $n
    | ($win + [$noid[] | select(.window) | "\(.name) (no id)"] | unique) as $w
    | ($proc + $n | unique) as $p
    | ([.[] | select(.agent_box == $box and (.agent_id | test($rx)))] | map(select(.state == "live"
         or (.state == "paused" and (.agent_id as $a | $w + $p | index($a)) != null)) | .agent_id) + $n | unique) as $l
    | ([$l[] | select(. as $a | $rec | split(" ") | index($a))] - $p) as $held | ($w - $held) as $w | ($l - $held) as $l
    | [($w | length), ($p | length), ($l | length)] as $c | (($c | max) - ($c | min)) as $d
    | ($d >= 2 and $d * 10 > ($c | max)) as $apart
    | (reduce ($l - $w - $p)[] as $a ({}; .[$a] = ($st.gone[$a] // $now))) as $gone
    | {windows: $c[0], procs: $c[1], lanes: $c[2], at: $now, apart: $apart,
       off: (if $apart | not then 0 elif $now - ($st.at // 0) > 900 then 1 else ($st.off // 0) + 1 end),
       miss: [($w + $p + $l | unique)[] as $a
         | [if $w | index($a) then empty else "window" end, if $p | index($a) then empty else "process" end, if $l | index($a) then empty else "lane" end]
         | select(length > 0) | "\($a): no " + join(", no ")],
       gone: $gone, stale: [$gone | to_entries[] | select($now - .value >= $max) | .key]}
      + (if $held == [] then {} else {held: ($held | length)} end)' <<<"$1"
}

spl_lane_compare_line() {  # DOC
  jq -r --arg b "$LANE_BOX" '"\($b): \(.windows) windows, \(.procs) processes, \(.lanes) lanes" + (if .miss == [] then "; all the same agents" else "; \(.miss | join("; "))" end)
    + (if .held then "; \(.held) held by their work window" else "" end)' <<<"$1"
}

# The tick's part: the comparison on ROWS already read, its state in
# <alert dir>/lane-compare.<box>.json, the one alert. Only for the hub the
# lease.conf names (the second, dev, box-stats line reads no lanes). Always 0.
spl_lane_compare_tick() {  # ROWS WIN (JSON array or null)
  [[ -n "${1:-}" && ( -z "${LEASE_ENV:-}" || "${LANE_ENV:-}" == "$LEASE_ENV" ) ]] || return 0
  local dir="${LANE_ALERT_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch}" f st doc text
  f="$dir/lane-compare.$LANE_BOX.json"
  st="$(jq -c 'select(type == "object")' "$f" 2>/dev/null)"
  doc="$(spl_lane_compare_doc "$1" "$2" "${st:-{\}}")" && [[ -n "$doc" ]] ||
    { do_log "INFO the agents of $LANE_BOX were not compared: tmux or the process table was not read" >&2; return 0; }
  { mkdir -p "$dir" && printf '%s\n' "$doc" >"$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"; } 2>/dev/null ||
    { rm -f "$f.tmp.$$"; do_log "WARN cannot write $f: two readings in a row cannot be told" >&2; return 0; }
  text="$(spl_lane_compare_line "$doc")"
  do_log "INFO $text" >&2
  if jq -e '.off >= 2 or .stale != []' <<<"$doc" >/dev/null; then
    text="**ALERT** the agents of $text."
    [[ "$(jq -r '.stale | length' <<<"$doc")" == 0 ]] || text+=" Live lanes with no window and no process for $(( ${LANE_COMPARE_GONE_S:-1800} / 60 )) min or more: $(jq -r '.stale | join(", ")' <<<"$doc")."
    text+=" Do: give each named agent its window back, or close its lane row (\`lane-map.sh done --agent <id>\` on $LANE_BOX). Nothing was stopped. One alert until it clears."
    spl_lane_alert_raise lane-compare "$text" "" lane-count-off >&2
  elif [[ "$(jq -r .off <<<"$doc")" == 0 ]]; then
    spl_lane_alert_clear lane-compare >&2
  fi
  return 0
}
