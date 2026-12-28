#!/bin/bash
#------------------------------------------------------------------------------
# @description Cordon a box: no new lane is placed on it until the cordon
# @description is lifted or expires (sat alone panel row 01, SPL-2629; owner
# @description HUM-10 t1 721ad6e4: prd and dev continue on sat alone at 10
# @description minutes' notice). The marker is <spool root>/dispatch/cordon/<box>,
# @description one line `until=<epoch> at=<UTC> by=<who> min=<N>`, written on
# @description the box that places (the orch holder's). do_spl_box_pick reads
# @description it: a cordoned box's BOX line says "CORDONED (until <UTC>)" and
# @description the box is never picked, not even by the every-box-degraded
# @description fallback; every box cordoned -> pick=hold. The placer's
# @description pinned-row check (spl-spawn-place.func.sh) holds a row pinned to
# @description it. A cordon past its until is none (no sweep needed); `off`
# @description removes the file. Unlike do_spl_box_leave (run ON the leaving
# @description box) the cordon is set from another box, for one that may be
# @description switched off already. It stops no lane and moves no lease.
# @description In a fleet, on and off with DRY_RUN=0 publish this box's BOX-0
# @description row (cordon=) at once, so every other box's placer reads the
# @description change now, not at the next box-stats tick (SPL-8586).
# @param CORDON_CMD (optional) - show (default) | on | off
# @param BOX (on/off: needed; show: optional) - the box id, e.g. <pc box>
# @param CORDON_MIN (optional) - on: minutes until it expires, 1..10080, default 240
# @param CORDON_REASON (optional) - on: why, a slug written as the marker's last field reason=<slug>. spawn-wait = only the wait between two spawns: the placer lifts it while the box is under its load band (SPL-9542), and it never replaces a live cordon of another reason. Any other reason, or none, is obeyed
# @param DRY_RUN (optional) - on/off: 1 (default) prints what it would do, 0 writes
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ./run -a do_spl_box_cordon
# @example BOX=<pc box> CORDON_CMD=on CORDON_MIN=240 DRY_RUN=0 ./run -a do_spl_box_cordon
# @example BOX=<pc box> CORDON_CMD=on CORDON_MIN=2 CORDON_REASON=spawn-wait DRY_RUN=0 ./run -a do_spl_box_cordon
# @example BOX=<pc box> CORDON_CMD=off DRY_RUN=0 ./run -a do_spl_box_cordon
#------------------------------------------------------------------------------

do_spl_box_cordon() {
  local cmd="${CORDON_CMD:-show}" box="${BOX:-}" min="${CORDON_MIN:-240}" dry="${DRY_RUN:-1}" reason="${CORDON_REASON:-}"
  local dir f until w="WOULD "
  dir="$(spl_box_cordon_dir)"
  [[ "$cmd" =~ ^(show|on|off)$ ]] || { do_log "FATAL CORDON_CMD must be show, on or off, got '$cmd'"; return 1; }
  [[ "$dry" =~ ^[01]$ ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got '$dry'"; return 1; }
  [[ -z "$box" || "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL BOX must be a box id, got '$box'"; return 1; }
  [[ "$cmd" == show ]] && { spl_box_cordon_show "$dir" "$box"; return; }
  [[ -n "$box" ]] || { do_log "FATAL BOX is required for CORDON_CMD=$cmd"; return 1; }
  [[ "$dry" == 0 ]] && w=""
  f="$dir/$box"
  if [[ "$cmd" == off ]]; then
    [[ -e "$f" ]] || { echo "box-cordon: $box is not cordoned, nothing to lift"; return 0; }
    echo "box-cordon: ${w}lift the cordon on $box ($f)"
    [[ "$dry" == 0 ]] && { rm -f "$f" || { do_log "FATAL cannot remove $f"; return 1; }; spl_box_cordon_publish; }
    return 0
  fi
  [[ "$min" =~ ^[0-9]+$ ]] && ((min >= 1 && min <= 10080)) ||
    { do_log "FATAL CORDON_MIN must be whole minutes 1..10080, got '$min'"; return 1; }
  [[ -z "$reason" || "$reason" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL CORDON_REASON must be a slug, got '$reason'"; return 1; }
  if [[ "$reason" == spawn-wait && "$(head -1 "$f" 2>/dev/null)" != *" reason=spawn-wait" ]] && spl_box_cordon_active | jq -e --arg b "$box" 'has($b)' >/dev/null; then
    echo "box-cordon: $box has a cordon of another reason ($(head -1 "$f")): kept, no spawn-wait"; return 0
  fi
  until=$(( $(date +%s) + min * 60 ))
  echo "box-cordon: ${w}cordon $box for $min min, until $(date -u -d "@$until" +%FT%TZ) ($f)"
  [[ "$dry" == 1 ]] && return 0
  mkdir -p "$dir" || { do_log "FATAL cannot create $dir"; return 1; }
  printf 'until=%s at=%s by=%s min=%s%s\n' "$until" "$(date -u +%FT%TZ)" "${SPOOL_AGENT_ID:-${AGENT_ID:-$USER}}" "$min" "${reason:+ reason=$reason}" >"$f.tmp" &&
    mv -f "$f.tmp" "$f" || { do_log "FATAL cannot write $f"; return 1; }
  spl_box_cordon_publish
}

# spl_box_cordon_publish: after an on or off with DRY_RUN=0, this box's BOX-0
# row (cordon=, spl_lane_box_report) is published at once, so the placer on
# every other box reads the change now (SPL-8586: the marker alone reached the
# hub only with the next lane map run or box-stats tick, up to 5 min later; a
# placer on another box placed a lane on a box 1 min after it was cordoned
# here). In a subshell: spl_lane_init's globals stay out of the caller. Best
# effort, always 0, one line that says published or not and why (the box-stats
# cron logs no publish time): no fleet here -> nothing; a hub that does not
# answer -> spl_lane_box_refresh's INFO line, and the box-stats tick retries.
spl_box_cordon_publish() {
  (
    declare -F spl_lane_box_refresh >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-map.func.sh" || exit 0
    local err live
    spl_lane_init >/dev/null 2>&1 && [[ "$LANE_MODE" == hub ]] || exit 0
    live="$(spl_lane_live_here)"
    [[ "$live" != null ]] || { echo "box-cordon: $LANE_BOX's BOX-0 row NOT published now (its tmux panes do not read): the other boxes see this cordon only once a box-stats tick reads them"; exit 0; }
    err="$(spl_lane_box_refresh "$live" 2>&1 >/dev/null)"
    if [[ -n "$err" ]]; then echo "box-cordon: $LANE_BOX's BOX-0 row NOT published now ($(tail -1 <<<"$err")): the other boxes read it at the next box-stats tick"
    else echo "box-cordon: $LANE_BOX's BOX-0 row published at $(date -u +%FT%TZ): every box's placer reads it now"; fi
  )
  return 0
}

# The two hold sentences that name a box, and their one reader (SPL-9887): the
# launcher (spawn-window.sh) and the placer's pin hold write them, the hub
# carries them to every box, and the PRIO-01 rule asks which box is meant
# (spl_spawn_q_p1_hold_r). A sentence and its reader change here together.
spl_box_cordon_says() { printf '%s is CORDONED (do_spl_box_cordon)' "$1"; }  # BOX
# A cordoned box that could not read the lane map does not know whether another
# box has room: a retry, never a cordon hold.
spl_box_map_unread_says() { printf '%s could not read the lane map, so it picked no other box' "$1"; }  # BOX
# REPLY = the box the hold line WHY names in one of them, else "" ("every box
# with a sample is CORDONED (a b)" names no one box).
spl_box_hold_box_r() {  # WHY
  REPLY=""
  [[ ! "$1" =~ (^|[[:space:]])([a-z0-9][a-z0-9-]{0,31})\ (is\ CORDONED\ \(do_spl_box_cordon\)|could\ not\ read\ the\ lane\ map,) ]] || REPLY="${BASH_REMATCH[2]}"
}

# The cordon markers' directory.
spl_box_cordon_dir() { printf '%s/dispatch/cordon\n' "${SPOOL_ROOT:-/var/spool-hub}"; }

# spl_box_cordon_active [DIR] -> the live cordons as JSON {"<box>": until_epoch};
# a file past its until, unreadable or without until=<epoch> is none.
spl_box_cordon_active() {
  local dir="${1:-$(spl_box_cordon_dir)}" f b u now out="{}"
  now="$(date +%s)"
  for f in "$dir"/*; do
    [[ -f "$f" ]] || continue
    b="${f##*/}"
    [[ "$b" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || continue
    u="$(sed -n '1s/^until=\([0-9]\{1,12\}\)\( .*\)\{0,1\}$/\1/p' "$f" 2>/dev/null)"
    [[ -n "$u" ]] && ((u > now)) || continue
    out="$(jq -c --arg b "$b" --argjson u "$u" '. + {($b): $u}' <<<"$out")"
  done
  printf '%s\n' "$out"
}

# spl_box_cordon_fleet ROWS ROW_ID HERE [DIR] -> spl_box_cordon_active's map
# plus the live cordons every OTHER box publishes in its latest BOX-0 row of the
# hub registry ROWS (`cordon=<box>:<until>,...`, spl_lane_box_report, SPL-4380
# W3), the later until per box. A box's own guard (cpu-guard-cron.sh) writes
# its marker on that box only, so without the rows a placer on another box
# never sees it (SPL-8136: one box's placer picked another 3 times while that
# box's guard had it cordoned). HERE's own row is left out (its markers are read live); the until
# alone ends a published cordon. ROWS that do not read -> the local map.
spl_box_cordon_fleet() {
  local here
  here="$(spl_box_cordon_active "${4:-}")"
  jq -c --argjson here "$here" --arg id "$2" --arg me "$3" --argjson now "$(date +%s)" '
    [(.lanes // [])[] | select(.agent_id == $id and .state == "live" and (.agent_box // "") != "" and .agent_box != $me)]
    | group_by(.agent_box) | map(min_by(.age_s // 1e9))
    | [.[] | ([(.scope // "") | capture("(^| )cordon=(?<v>[^ ]*)")][0].v // "") | split(",")[]
       | capture("^(?<b>[a-z0-9][a-z0-9-]{0,31}):(?<u>[0-9]{1,12})$") | {b, u: (.u | tonumber)} | select(.u > $now)]
    | reduce .[] as $e ($here; .[$e.b] = ([.[$e.b] // 0, $e.u] | max))' <<<"${1:-{\}}" 2>/dev/null || printf '%s\n' "$here"
}

# One line per cordon file (BOX only: that box): active until <UTC>, or expired.
spl_box_cordon_show() {  # DIR [BOX]
  local act f b n=0
  act="$(spl_box_cordon_active "$1")"
  for f in "$1"/*; do
    [[ -f "$f" ]] || continue
    b="${f##*/}"
    [[ -z "${2:-}" || "$b" == "$2" ]] || continue
    n=$((n + 1))
    if jq -e --arg b "$b" 'has($b)' >/dev/null <<<"$act"; then
      echo "CORDONED $b until $(date -u -d "@$(jq -r --arg b "$b" '.[$b]' <<<"$act")" +%FT%TZ) ($(head -1 "$f"))"
    else
      echo "expired $b ($(head -1 "$f")): not a cordon"
    fi
  done
  ((n > 0)) || echo "box-cordon: no cordon${2:+ on $2} ($1)"
}
