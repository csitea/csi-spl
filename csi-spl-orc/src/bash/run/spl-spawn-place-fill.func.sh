#!/bin/bash
#------------------------------------------------------------------------------
# THE FILL (SPL-9542, spec 157 section 4.11; owner HUM-10, t1 159bec58,
# 2026-12-25: "Put more load on [two boxes]", "They should be
# fucking starting"). Before, a box far under its load band got one lane a tick
# at most, and the gap (3 to 10 min) between two. Now, while do_spl_box_pick
# reads a box under the low mark of its band, one run of the placer starts up
# to starts_per_tick (3) lanes, with no gap (spl_spawn_place_fill_ticks). The
# slow reads (After:, pins, vendors, briefs, the lane map, the box pick) are
# made once a run, by its first tick; each later start goes on the rows that
# tick kept and reads again what a start can change: the queue and its claims,
# PRIO-01, the barrier, the windows and the coming load
# (spl_spawn_place_fill_next); the box itself once more right before its launch
# (spl_spawn_place_last_look).
# A start takes minutes to show in load5, so every start of the last coming_min
# (10) minutes counts load_per_start (2) cores on its box, or what its last
# 24 h measured when that is less (spl_spawn_place_per_start, SPL-9730): a box gets a start
# only while its load5 plus that is under its low mark and one more start stays
# at or under its high mark. Measured 2026-12-24/25 (24 h, box_stats every
# 5 min against the asks closed "placed:", load5 change over 10 min per start,
# least squares): 1.10 +- 0.19 (25 cpus, 216 starts), 0.76 +- 0.24 (16 cpus,
# 154), 2.21 +- 0.56 (16 cpus, 46); 2 is the high side of the three.
# cnf env.box.fleet_load.fill; SPAWN_PLACE_FILL_<KEY> overrides a key;
# starts_per_tick 0 = off, the placer as before. Sourced by
# spl-spawn-place.func.sh.
#------------------------------------------------------------------------------

# The six settings into SPAWN_PLACE_FILL_CNF[<key>]. A value that is no
# number: one WARN and the fill is off, never a guess.
spl_spawn_place_fill_cnf() {
  local cnf="${SPAWN_PLACE_CNF:-$APP_PATH/csi-spl-cnf/csi-spl/all.env.yaml}" j='{}' kv k v e
  declare -gA SPAWN_PLACE_FILL_CNF=()
  [[ ! -r "$cnf" ]] || j="$(yq -o=json -I=0 '.env.box.fleet_load.fill // {}' "$cnf" 2>/dev/null)"
  for kv in starts_per_tick=3 load_per_start=2 coming_min=10 alarm_min=10 alarm_gap_min=60 in_flight_per_box=3; do
    k="${kv%=*}"; e="SPAWN_PLACE_FILL_${k^^}"; v="${!e-}"
    [[ -n "$v" ]] || v="$(jq -r --arg k "$k" '.[$k] // "" | tostring' <<<"${j:-{\}}" 2>/dev/null)"
    v="${v:-${kv#*=}}"
    if ! [[ "$v" =~ ^(0|[1-9][0-9]{0,3})$ || ( "$k" == load_per_start && "$v" =~ ^[0-9]{1,3}\.[0-9]{1,2}$ ) ]]; then
      do_log "WARN the fill's $k '$v' is not a number: no fill (SPL-9542)"
      SPAWN_PLACE_FILL_CNF[starts_per_tick]=0; return 0
    fi
    SPAWN_PLACE_FILL_CNF[$k]="$v"
  done
}

# One run of the placer: the tick, then again after each start, or after a row
# the launcher held (that row is left out; one whose start failed only on that
# box, spl_spawn_place_failed_hold), until starts_per_tick lanes
# started or no box is left to fill. The first tick is the placer's own; each
# later start (spl_spawn_place_fill_next) goes only to a box the fill names
# (SPAWN_PLACE_FILL_MORE). SPAWN_PLACE_RUN_DIR keeps the run's box picks and
# live share; it is emptied at each run's start, under the placer's lock.
spl_spawn_place_fill_ticks() {  # HOLDER [home]
  local i n max held="${SPAWN_PLACE_HOLD_TRIES:-5}" step=spl_spawn_place_tick
  spl_spawn_place_fill_cnf
  max="${SPAWN_PLACE_FILL_CNF[starts_per_tick]}"
  # shellcheck disable=SC2034 # SPAWN_PLACE_FLOOR_HELD is read by spl_spawn_place_floor_pick
  SPAWN_PLACE_FILL_MORE="" SPAWN_PLACE_FILL_SKIP='[]' SPAWN_PLACE_FILL_STARTS=0 SPAWN_PLACE_FLOOR_HELD=""
  SPAWN_PLACE_RUN_DIR="$(spool_asks_dir)/.place.run"
  rm -rf "${SPAWN_PLACE_RUN_DIR:?}"; mkdir "$SPAWN_PLACE_RUN_DIR" || SPAWN_PLACE_RUN_DIR=""
  spl_spawn_place_clock_start
  for ((i = 0; i <= max + held; i++)); do
    spl_spawn_place_clock "the answers of starts in flight"
    spl_spawn_place_flight_collect "${2:-}"
    n="$SPAWN_PLACE_FILL_STARTS" SPAWN_PLACE_FILL_NOW="" SPAWN_PLACE_FILL_ROW="" SPAWN_PLACE_FILL_WAITS="" SPAWN_PLACE_FILL_OUT="" SPAWN_PLACE_FILL_WHY=""
    "$step" "$@"
    if (( SPAWN_PLACE_FILL_STARTS == n )); then
      [[ -n "$SPAWN_PLACE_FILL_ROW" ]] || break
      # SPL-9542: a start that failed with nothing started goes on to another box
      [[ "${SPAWN_PLACE_FAILED_ASK:-}" == "$SPAWN_PLACE_FILL_ROW" ]] || SPAWN_PLACE_FILL_SKIP="$(jq -c --arg i "$SPAWN_PLACE_FILL_ROW" '. + [$i]' <<<"$SPAWN_PLACE_FILL_SKIP")"
    fi
    spl_spawn_place_clock "the box pick"
    (( SPAWN_PLACE_FILL_STARTS < max )) && spl_spawn_place_fill_any || break
    SPAWN_PLACE_FILL_MORE=1 step=spl_spawn_place_fill_next
  done
  spl_spawn_place_flight_collect "${2:-}"
  # a run that started a lane says nothing about a wait: the next one does
  [[ -n "${2:-}" ]] || (( max == 0 || SPAWN_PLACE_FILL_STARTS > 0 )) || spl_spawn_place_fill_alarm
  spl_spawn_place_clock_end
}

# What a whole tick leaves for the later starts of its run: KEPT = the ROWS no
# slow hold keeps out, each with its hub placement (_p; a hold may have
# swapped the vendor), KEPT_P1 = PRIO-01 held the lower rows, so no hold has
# judged those.
spl_spawn_place_fill_keep() {  # ALL ROWS
  SPAWN_PLACE_FILL_KEPT_P1="${SPL_SPAWN_P1_AHEAD:-}"
  [[ -z "${SPAWN_PLACE_ORDER_HERE:-}" ]] || SPAWN_PLACE_FILL_KEPT_P1=""  # SPL-9990: every row was judged
  SPAWN_PLACE_FILL_KEPT="$(jq -c --slurpfile a <(printf '%s' "$1") '($a[0] | map({key: .ask_id, value: .placement}) | from_entries) as $p
    | map(._p = $p[.ask_id])' <<<"$2")"
}

# A later start of a run: no slow read again. The queue is read anew: a kept
# row goes on with its fresh state, priority and place, and drops out when it
# left the queue or its placement changed; a row that came since waits for the
# next run, but holds the lower ones as PRIO-01 and the barrier say. When the
# last priority 1 row went, the rows behind it were never judged: a whole tick.
spl_spawn_place_fill_next() {  # HOLDER [home]
  # shellcheck disable=SC2034 # read by the picks and spl_spawn_place_wait_keep
  local all rows SPAWN_PLACE_FULL_HERE="" SPAWN_PLACE_WAIT_ADD=1
  spl_spawn_place_clock "the queue read"
  if [[ -n "$SPAWN_PLACE_FILL_KEPT" ]]; then
    spl_ww_state
    all="$(spl_spawn_q_rows)" || { do_log "WARN the hub did not answer: no further start this run"; return 0; }
    spl_spawn_q_p1_r "$all" || [[ -z "$SPAWN_PLACE_FILL_KEPT_P1" ]] || SPAWN_PLACE_FILL_KEPT=""
  fi
  if [[ -z "$SPAWN_PLACE_FILL_KEPT" ]]; then SPAWN_PLACE_WAIT_ADD="" spl_spawn_place_tick "$@"; return; fi
  # shellcheck disable=SC2034 # read by spl_spawn_place_held_jq
  SPAWN_PLACE_P1_EXEMPT="$SPL_SPAWN_P1_EXEMPT"
  spl_spawn_place_clock "the holds"
  spl_spawn_place_barrier_read "$all"
  rows="$(jq -c --slurpfile k <(printf '%s' "$SPAWN_PLACE_FILL_KEPT") '($k[0] | map({key: .ask_id, value: .}) | from_entries) as $k
    | [.[] | $k[.ask_id] as $o | select($o and .placement == $o._p)
       | . + ($o | with_entries(select(.key == "placement" or (.key | startswith("_")))) | del(._pp))]' <<<"$all")"
  # shellcheck disable=SC2034 # read by the picks
  [[ -n "${2:-}" ]] || SPAWN_PLACE_FULL_HERE="$(spl_spawn_place_full_here)"
  spl_spawn_place_fill_acked "$all" "$rows"
  rows="$(spl_spawn_place_p1_hold "$all" "$rows")"
  rows="$(spl_spawn_place_pin_mark "$rows")"
  rows="$(spl_spawn_place_work_window_hold "$rows")"
  rows="$(spl_spawn_place_dark_hold "$rows")"
  rows="$(spl_spawn_place_failed_hold "$rows")"
  spl_spawn_place_tick_start "$1" "${2:-}" "$all" "$rows"
}

# The rows of ALL somebody is starting: acked, with a placement, not handed to
# the holder (_h in ROWS), written in the last coming_min minutes. Each holds
# only itself (its claim is at the hub) and counts as one coming start on its
# box: its pin, else the box that acked it. SPAWN_PLACE_FILL_ACKED =
# "<ask id>\t<box>" per row.
spl_spawn_place_fill_acked() {  # ALL ROWS
  local id slug by REPLY lines="" who sure
  sure=" $(spl_spawn_place_failed_unsure "" | tr '\n' ' ')"  # counted on the box they were sent to (SPL-9730)
  while IFS=$'\t' read -r id slug by; do
    [[ -n "$id" && "$sure" != *" $id "* && ! -s "$(spool_asks_dir)/.place.flight/$id/box" ]] || continue  # in flight: counted on its box
    SPAWN_PLACE_ONLY_BOX="" spl_spawn_place_pin_r "$slug"
    lines+="$id"$'\t'"${REPLY:-${by##*@}}"$'\n'
  done < <(jq -r --slurpfile r <(printf '%s' "$2") --argjson s "$(( ${SPAWN_PLACE_FILL_CNF[coming_min]:-10} * 60 ))" '[$r[0][] | select(._h) | .ask_id] as $h
    | .[] | select(.state == "acked" and (.placement // "") != "" and (.quiet_s // 0) < $s and (.ask_id as $i | $h | index($i) | not))
    | "\(.ask_id)\t\(.placement | sub("^[^:]*:"; ""))\t\(.acked_by // "?")"' <<<"$1")
  SPAWN_PLACE_FILL_ACKED="$lines"
  who="$(jq -r '[.[] | select(.state == "acked" and ._l and (._h | not)) | "\(.ask_id[0:8]) (acked by \(.acked_by // "?") \((.quiet_s // 0) / 60 | floor) min ago)"] | join(", ")' <<<"$2")"
  [[ -z "$who" ]] || do_log "INFO placing $who: each holds only itself, $(jq '[.[] | select(.state == "queued")] | length' <<<"$2") queued (SPL-9542)"
}

# The live share for the bands, read once per start of a run.
spl_spawn_place_fill_share() {
  local f="${SPAWN_PLACE_RUN_DIR:+$SPAWN_PLACE_RUN_DIR/share}" out
  if [[ -s "$f" ]]; then cat "$f"; return 0; fi
  out="$(spl_spawn_share)" || return 1
  [[ -z "$f" ]] || printf '%s' "$out" >"$f"
  printf '%s' "$out"
}

# 0 when some box would take a start now, so another tick is worth its reads.
spl_spawn_place_fill_any() {
  local out b boxes
  out="$(spl_spawn_place_pick_out)"
  mapfile -t boxes < <(spl_spawn_place_fill_boxes "$out")
  for b in "${boxes[@]}"; do
    [[ -z "${SPAWN_PLACE_ONLY_BOX:-}" || "$b" == "$SPAWN_PLACE_ONLY_BOX" ]] || continue
    spl_spawn_place_fill_judge "$b" "$out" && return 0
  done
  return 1
}

# The boxes of PICK_OUT, the picked one first.
spl_spawn_place_fill_boxes() {  # PICK_OUT
  awk '/^pick=/ { p = substr($1, 6) } $1 == "BOX" { b[++n] = $2; s[$2] = 1 }
    END { if (p in s) print p; for (i = 1; i <= n; i++) if (b[i] != p) print b[i] }' <<<"$1"
}

# The tick's hold line: why the row the band takes next does not simply start
# (0), or 1. The placer's own room rules; in a later tick of a run always; and
# a box the fill put lanes on that one more would push over its band.
spl_spawn_place_fill_why() {  # HEAD ROWS
  local pick box
  [[ -z "${SPAWN_PLACE_FILL_MORE:-}" ]] || { printf 'only a box under its band takes one more start this tick'; return 0; }
  spl_spawn_place_no_room && return 0
  [[ -s "$(spool_asks_dir)/.place.filled" || -d "$(spool_asks_dir)/.place.flight" ]] || return 1
  pick="$(spl_spawn_place_fill_look "$1" "$2")" && box="$(spl_spawn_place_gap_box "$pick")" || return 1
  spl_spawn_place_fill_over "$box" || return 1
  printf '%s' "$REPLY"
}

# The row the band takes now, a look only: no log line, no bypass note.
spl_spawn_place_fill_look() {  # HEAD ROWS
  local pick
  # shellcheck disable=SC2329 # spl_spawn_place_band calls it
  pick="$(spl_spawn_place_bypass_note() { :; }; spl_spawn_place_band "$1" "$2" 2>/dev/null)"
  [[ -n "$pick" ]] && printf '%s' "$pick"
}

# On the tick's hold WHY: 0 with the row to start now in SPAWN_PLACE_GAP_PICK,
# by the fill, else (the run's first tick) by the gap skip (SPL-9093, SPL-9352).
spl_spawn_place_fill() {  # HEAD ROWS WHY
  SPAWN_PLACE_GAP_PICK=""
  jq -e 'any(.[]; .state == "queued" and ._l)' >/dev/null <<<"$2" && SPAWN_PLACE_FILL_WAITS=1
  spl_spawn_place_fill_pick "$1" "$2" && return 0
  [[ -z "${SPAWN_PLACE_FILL_MORE:-}" ]] && spl_spawn_place_gap_skip "$@"
}

# The band's own pick and the box under its band it starts on (_b): its hold
# box or its pin, else the load pick's box, else the next one that passes. A
# last launch whose result is not known keeps its gap, as in the gap skip.
spl_spawn_place_fill_pick() {  # HEAD ROWS
  local d last n rows head pick place box kind seat=0 boxes off
  [[ "${SPAWN_PLACE_FILL_CNF[starts_per_tick]:-0}" != 0 ]] || return 1
  n="$(spl_spawn_place_windows)"
  [[ "$n" =~ ^[0-9]+$ ]] && (( n < ${SPOOL_AGENT_CEILING:-40} )) || { SPAWN_PLACE_FILL_WHY="agent windows ${n:-unknown}, the ceiling is ${SPOOL_AGENT_CEILING:-40}"; return 1; }
  d="$(spool_asks_dir)"; last="$(stat -c %Y "$d/.place.last" 2>/dev/null || echo 0)"
  (( $(date +%s) - last >= ${SPAWN_PLACE_GAP_MIN:-10} * 60 || $(stat -c %Y "$d/.place.agent" 2>/dev/null || echo 0) >= last )) ||
    { SPAWN_PLACE_FILL_WHY="the last launch failed or named no lane$(spl_spawn_place_failed_last "$last" | sed 's/^/, /'): its gap holds"; return 1; }
  rows="$(jq -c --argjson s "${SPAWN_PLACE_FILL_SKIP:-[]}" '[.[] | select(.ask_id as $i | $s | index($i) | not)]' <<<"$2")"
  head="$(jq -c --argjson h "$1" 'if any(.[]; .ask_id == $h.ask_id) then $h else .[0] // empty end' <<<"$rows")"
  [[ -n "$head" ]] && pick="$(spl_spawn_place_fill_look "$head" "$rows")" && jq -e '.state == "queued" and ._l' >/dev/null <<<"$pick" ||
    { SPAWN_PLACE_FILL_WHY="the launcher held the rows it was asked to start, or the next row is the holder's to place"; return 1; }
  place="$(jq -r '.placement // ""' <<<"$pick")"
  box="$(jq -r '._b // ""' <<<"$pick")"
  [[ -n "$box" ]] || { spl_spawn_place_pin_r "${place#*:}"; box="$REPLY"; }
  off="$(spl_spawn_place_failed_boxes "$pick")"
  kind="${place%%:*}"; [[ "$kind" != agy ]] || kind=""
  [[ "$(spl_spawn_place_seats "[$pick]")" == '[]' ]] || seat=1
  SPAWN_PLACE_FILL_OUT="$(BOX_PICK_KIND="$kind" BOX_PICK_REVIEW_SEAT="$seat" spl_spawn_place_pick_out)"
  SPAWN_PLACE_FILL_WHY="the next row, ask $(jq -r '.ask_id[0:8]' <<<"$pick"), goes to ${box:-another box}"
  mapfile -t boxes < <(spl_spawn_place_fill_boxes "$SPAWN_PLACE_FILL_OUT")
  for n in "${boxes[@]}"; do
    [[ ( -z "$box" || "$n" == "$box" ) && " $off " != *" $n "* ]] || continue
    spl_spawn_place_fill_judge "$n" "$SPAWN_PLACE_FILL_OUT" && spl_spawn_place_fill_lift "$n" || continue
    SPAWN_PLACE_FILL_ROW="$(jq -r '.ask_id' <<<"$pick")" SPAWN_PLACE_FILL_NOW="$n"
    # shellcheck disable=SC2034 # read by spl_spawn_place_tick
    SPAWN_PLACE_GAP_PICK="$(jq -c --arg b "$n" '._b = $b' <<<"$pick")"
    do_log "INFO fill: ask ${SPAWN_PLACE_FILL_ROW:0:8} ($place) starts now on $n: $REPLY (SPL-9542)$([[ "$pick" != *'"_f":true'* ]] || echo ", the refactor floor pick (SPL-9837)")"
    return 0
  done
  return 1
}

# BOX's load in PICK_OUT with the starts that are coming: "<load5 %> <% with
# them> <% with one more> <low> <high> <starts>"; 1 when it has no such line.
spl_spawn_place_fill_load() {  # BOX PICK_OUT
  local line
  line="$(grep -E "^BOX $1 " <<<"$2" | tail -1)"
  [[ "$line" =~ load5\ ([0-9.]+)\ +cpus\ ([1-9][0-9]*)\ .*\ band\ ([0-9]+)\.\.([0-9]+)\  ]] || return 1
  awk -v l="${BASH_REMATCH[1]}" -v c="${BASH_REMATCH[2]}" -v lo="${BASH_REMATCH[3]}" -v hi="${BASH_REMATCH[4]}" \
    -v k="$(spl_spawn_place_fill_coming "$1")" -v p="$(spl_spawn_place_per_start "$1")" \
    'BEGIN { printf "%.1f %.1f %.1f %d %d %d", l * 100 / c, (l + k * p) * 100 / c, (l + (k + 1) * p) * 100 / c, lo, hi, k }'
}

# May BOX take a start by the fill? 0 yes; 1 no, a rule holds it though it is
# under its band; 2 it is not under its band, or is once the coming starts
# show. The words in REPLY.
spl_spawn_place_fill_judge() {  # BOX PICK_OUT
  local now came more lo hi k seg live
  REPLY=""
  read -r now came more lo hi k < <(spl_spawn_place_fill_load "$1" "$2"; echo)
  [[ -n "$now" ]] && awk -v a="$now" -v b="$came" -v c="$more" -v lo="$lo" -v hi="$hi" 'BEGIN { exit !(a < lo && b < lo && c <= hi) }' || return 2
  seg="$(grep -E "^BOX $1 " <<<"$2" | tail -1 | awk -F'  +' '{ for (i = 2; i <= NF; i++) if ($i ~ /not picked|^DEGRADED|^RECOVERING/) { print $i; exit } }')"
  [[ -z "$seg" ]] || { REPLY="$seg"; return 1; }
  seg="$(grep -E "^BOX $1 " <<<"$2" | tail -1 | grep -oE 'CORDONED \(until [^)]*\)')"
  [[ -z "$seg" ]] || spl_spawn_place_fill_wait_cordon "$1" "$seg" || { REPLY="$seg, no spawn-wait cordon"; return 1; }
  ! spl_spawn_place_flight_full "$1" || return 1
  if [[ "$1" != "${ASKS_BOX:-}" ]]; then  # its windows are counted by its own sample only
    live="$(spl_lane_spool box-stats list --since 15m 2>/dev/null | jq -r --arg b "$1" '[.rows[]? | select(.box == $b)] | max_by(.at) | .agents_live // empty' 2>/dev/null)"
    [[ "$live" =~ ^[0-9]+$ ]] && (( live + k < ${SPOOL_AGENT_CEILING:-40} )) ||
      { REPLY="its sample names ${live:-no} agents, $k more are coming, the ceiling is ${SPOOL_AGENT_CEILING:-40}"; return 1; }
  fi
  REPLY="load5 $now% of its cores, $came% with $k start(s) coming, under its band $lo..$hi"
}

# 0 when one more start puts BOX over its band and the fill put lanes there in
# the last coming_min minutes: the normal path and the gap skip then wait until
# they show in its load. The words in REPLY.
spl_spawn_place_fill_over() {  # BOX
  local now came more lo hi k
  REPLY=""
  ! spl_spawn_place_flight_full "$1" || return 0
  awk -F'\t' -v b="$1" -v t="$(( $(date +%s) - ${SPAWN_PLACE_FILL_CNF[coming_min]:-10} * 60 ))" '$2 == b && $1 >= t { f = 1 } END { exit !f }' \
    "$(spool_asks_dir)/.place.filled" 2>/dev/null || return 1
  read -r now came more lo hi k < <(spl_spawn_place_fill_load "$1" "$(spl_spawn_place_pick_out)"; echo)
  [[ -n "$now" ]] && awk -v c="$more" -v hi="$hi" 'BEGIN { exit !(c > hi) }' || return 1
  REPLY="$1 was filled: load5 $now% of its cores, $more% with $k start(s) coming and one more, over its band $lo..$hi (SPL-9542)"
}

# How many lanes started on BOX in the last coming_min minutes: the placer's
# own (<asks dir>/.place.starts) and every ask of the journal closed "placed:
# <ID>@<BOX>" since (a hand start, another box's placer), each lane once; and
# every row somebody is starting there now (spl_spawn_place_fill_acked).
spl_spawn_place_fill_coming() {  # BOX
  local d min="${SPAWN_PLACE_FILL_CNF[coming_min]:-10}" since
  d="$(spool_asks_dir)"; since=$(( $(date +%s) - min * 60 ))
  { awk -F'\t' -v b="$1" '$2 == b { print "ask " $1 }' <<<"${SPAWN_PLACE_FILL_ACKED:-}"
    spl_spawn_place_flight_on "$1"
    spl_spawn_place_failed_unsure "$1" | sed 's/^/ask /'
    awk -F'\t' -v b="@$1" -v t="$since" '$1 >= t && substr($2, length($2) - length(b) + 1) == b { print $2 }' "$d/.place.starts" 2>/dev/null
    find "$d" -maxdepth 1 -name '*.json' -newermt "@$since" -print0 2>/dev/null | TZ=UTC xargs -0 -r jq -r --arg b "$1" --argjson t "$since" '
      select(.state == "done" and ((.updated_at // "" | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch 0) >= $t)) # TZ=UTC jq
      | .reason // "" | capture("^placed: (?<a>[a-z]-[0-9]{3})@(?<b>[a-z0-9-]+)") | select(.b == $b) | "\(.a)@\(.b)"' 2>/dev/null
  } | sort -u | grep -c .
  return 0
}

# After a start (spl_spawn_place_gap_arm): the lane in .place.agent goes to
# .place.starts, and to .place.filled when the fill named its box.
spl_spawn_place_fill_note() {  # [sent]
  local d f now t
  d="$(spool_asks_dir)"; now="$(date +%s)"; t=$(( now - ${SPAWN_PLACE_FILL_CNF[coming_min]:-10} * 60 ))
  SPAWN_PLACE_FILL_STARTS=$(( ${SPAWN_PLACE_FILL_STARTS:-0} + 1 ))
  [[ "${1:-}" == sent ]] || printf '%s\t%s\n' "$now" "$(head -1 "$d/.place.agent" 2>/dev/null)" >>"$d/.place.starts"
  [[ -z "${SPAWN_PLACE_FILL_NOW:-}" ]] || printf '%s\t%s\n' "$now" "$SPAWN_PLACE_FILL_NOW" >>"$d/.place.filled"
  SPAWN_PLACE_FILL_NOW=""
  [[ -z "${SPAWN_PLACE_RUN_DIR:-}" ]] || rm -f "$SPAWN_PLACE_RUN_DIR/share"  # the start changed it
  for f in "$d/.place.starts" "$d/.place.filled"; do
    [[ ! -s "$f" ]] || { awk -F'\t' -v t="$t" '$1 >= t' "$f" >"$f.$$" && mv -f "$f.$$" "$f"; }
  done
}

# 0 when BOX's cordon SEG ("CORDONED (until <UTC>)", its BOX line) is the wait
# between two spawns: this box's own marker says reason=spawn-wait and ends at
# that time. Heat, load, a person's hold, another box's cordon, no reason: 1.
spl_spawn_place_fill_wait_cordon() {  # BOX SEG
  local l
  declare -F spl_box_cordon_dir >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-box-cordon.func.sh"
  l="$(head -1 "$(spl_box_cordon_dir)/$1" 2>/dev/null)"
  [[ "$l" =~ ^until=([0-9]{1,12})\ .*\ reason=spawn-wait$ ]] && [[ "$2" == "CORDONED (until $(date -u -d "@${BASH_REMATCH[1]}" +%FT%TZ))" ]]
}

# Lifts BOX's spawn-wait cordon, read again right before; 0 when none is left.
spl_spawn_place_fill_lift() {  # BOX
  local f why="$REPLY"
  declare -F do_spl_box_cordon >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-box-cordon.func.sh"
  f="$(spl_box_cordon_dir)/$1"
  if [[ -e "$f" ]]; then
    [[ "$(head -1 "$f" 2>/dev/null)" == *" reason=spawn-wait" ]] || { spl_box_cordon_active | jq -e --arg b "$1" 'has($b) | not' >/dev/null; return; }
    do_log "INFO fill: $(BOX="$1" CORDON_CMD=off DRY_RUN=0 do_spl_box_cordon 2>&1 | sed -n 1p): $1 is under its band, no wait between spawns (SPL-9542)"
  fi
  REPLY="$why"
}

# A box under its band for alarm_min while a startable row waits: one line
# with the rule that held it, in the log and to the dispatch holder, once per
# alarm_gap_min. <asks dir>/.place.under: "<box>\t<since, 0 = not now>\t<told>".
spl_spawn_place_fill_alarm() {
  local f b now since told rc to line why boxes
  f="$(spool_asks_dir)/.place.under"; now="$(date +%s)"
  if [[ -z "$SPAWN_PLACE_FILL_WAITS" ]]; then  # no startable row waits
    [[ ! -s "$f" ]] || { awk -F'\t' -v OFS='\t' '{ $2 = 0 } 1' "$f" >"$f.$$" && mv -f "$f.$$" "$f"; }
    return 0
  fi
  [[ -n "$SPAWN_PLACE_FILL_OUT" ]] || SPAWN_PLACE_FILL_OUT="$(spl_spawn_place_pick_out)"
  mapfile -t boxes < <(spl_spawn_place_fill_boxes "$SPAWN_PLACE_FILL_OUT")
  for b in "${boxes[@]}"; do
    IFS=$'\t' read -r since told < <(awk -F'\t' -v b="$b" '$1 == b { print $2 "\t" $3 }' "$f" 2>/dev/null; echo)
    since="${since:-0}" told="${told:-0}" rc=0
    spl_spawn_place_fill_judge "$b" "$SPAWN_PLACE_FILL_OUT" || rc=$?
    why="$REPLY"; (( rc != 0 )) || why="$SPAWN_PLACE_FILL_WHY"
    if (( rc == 2 )); then since=0; elif (( since == 0 )); then since="$now"; fi
    if (( since > 0 && now - since >= SPAWN_PLACE_FILL_CNF[alarm_min] * 60 && now - told >= SPAWN_PLACE_FILL_CNF[alarm_gap_min] * 60 )); then
      line="box $b is under its load band for $(( (now - since) / 60 )) min while a startable row waits; held by: ${why:-no rule named} (SPL-9542)"
      do_log "WARN $line"
      to="$(spl_spawn_place_dispatch)"
      [[ -n "$to" ]] && spl_spawn_q_send "$(spl_asks_holder)" "$to" note spawn-queue "SPAWN QUEUE: $line" && told="$now"
    fi
    { awk -F'\t' -v b="$b" '$1 != b' "$f" 2>/dev/null; printf '%s\t%s\t%s\n' "$b" "$since" "$told"; } >"$f.$$" && mv -f "$f.$$" "$f"
  done
}
