#!/bin/bash
#------------------------------------------------------------------------------
# THE GAP SKIP (SPL-9093, spec 206 section 4h). The gap after a launch
# (spl_spawn_place_gap_hold: the 3 min floor, the 10 min ceiling) does not hold
# the row the band would take now when that row is a priority 1 row (a ci row
# counts as 1; owner HUM-10, poll 3f3c2b53 = B, msg d05420ec) or a review, land
# or takeover row (poll bd638d0e = A, msg 942d1a7f: "Widen SPL-9093 to review,
# land and takeover rows on a box with 50 % idle or more"), and the CPU idle of
# the box it goes to, read again since the last start, is at or over the mark.
# Every other row skips it too (SPL-9352, spec 157 section 4.8; owner HUM-10,
# 2026-12-18: "each box should be to the max"), but only on a reading that
# reaches SPAWN_PLACE_GAP_OPEN_S (90 s) past the end of the last launch, so the
# start-up load of the lane just placed is in the number.
# Called by spl_spawn_place_tick (spl-spawn-place.func.sh) on a gap hold only;
# every other rule stays: the window ceiling, the load pick, the cordon and the
# pins, the pick order, one placement per tick. A refusal here leaves the tick
# as it was: the gap holds.
#------------------------------------------------------------------------------

# 0 when the gap hold WHY is skipped, the row to take in SPAWN_PLACE_GAP_PICK.
# The pick is the band's own over all ROWS, so the order does not change: an
# ordinary, flagged or blocker author row the band takes first waits, and the
# rows behind it too. A last launch whose result is not known (no
# .place.agent newer than .place.last) is never skipped: its row would be
# retried every tick.
spl_spawn_place_gap_skip() {  # HEAD ROWS WHY
  local d pick box idle min last ended open
  SPAWN_PLACE_GAP_PICK=""
  [[ "$3" == "the last placement started under "* ]] || return 1
  jq -e 'any(.[]; .state == "queued")' >/dev/null <<<"$2" || return 1
  min="$(spl_spawn_place_gap_skip_min)" || return 1
  d="$(spool_asks_dir)"
  last="$(stat -c %Y "$d/.place.last" 2>/dev/null)" && ended="$(stat -c %Y "$d/.place.agent" 2>/dev/null)" && (( ended >= last )) || return 1
  # a look, not a pick: no log line and no bypass note (the subshell's own stub)
  # shellcheck disable=SC2329 # spl_spawn_place_band calls it
  pick="$(spl_spawn_place_bypass_note() { :; }; spl_spawn_place_band "$1" "$2" 2>/dev/null)"
  [[ -n "$pick" ]] && open="$(spl_spawn_place_gap_open_s "$pick")" || return 1
  (( $(date +%s) >= ended + open )) || return 1  # no reading can reach that far yet: no load pick for nothing
  SPAWN_PLACE_GAP_MIN=0 spl_spawn_place_no_room >/dev/null && return 1
  box="$(spl_spawn_place_gap_box "$pick")" || return 1
  ! spl_spawn_place_fill_over "$box" || { do_log "INFO no gap skip for ask $(jq -r '.ask_id[0:8]' <<<"$pick"): $REPLY"; return 1; }
  idle="$(spl_spawn_place_gap_idle "$box" "$ended" "$open")" || return 1
  (( idle >= min )) || { do_log "INFO no gap skip for ask $(jq -r '.ask_id[0:8]' <<<"$pick"): $box is $idle% idle, under $min% (SPL-9093)"; return 1; }
  do_log "INFO gap skip: ask $(jq -r "$(spl_spawn_place_prio_jq)"'"\(.ask_id[0:8]) (\(.placement // ""), priority \(eprio))"' <<<"$pick") starts now: $box is $idle% idle >= $min%, read since the last start$( (( open == 0 )) || printf ' and at least %s s past it' "$open") (SPL-9093, owner msgs d05420ec, 942d1a7f; SPL-9352)"
  # shellcheck disable=SC2034 # read by spl_spawn_place_tick
  SPAWN_PLACE_GAP_PICK="$pick"
}

# How far past the end of the last launch ROW's reading must reach, seconds: 0
# for effective priority 1 and for a review, land or takeover row by the band's
# own rule (SPL-9093: any reading since it), else SPAWN_PLACE_GAP_OPEN_S (90).
# 1 when that is not a whole number of seconds (one WARN): no skip.
spl_spawn_place_gap_open_s() {  # ROW
  local v="${SPAWN_PLACE_GAP_OPEN_S:-90}"
  if jq -e "$(spl_spawn_place_prio_jq)"' eprio == 1' >/dev/null <<<"$1" ||
    { jq -e "$(spl_spawn_place_review_row_jq)"' revrow' >/dev/null <<<"$1" && spl_spawn_place_review_row_ok "$1"; }; then
    v=0
  fi
  [[ "$v" =~ ^(0|[1-9][0-9]{0,4})$ ]] || { do_log "WARN SPAWN_PLACE_GAP_OPEN_S '$v' is not a whole number of seconds: no gap skip" >&2; return 1; }
  printf '%s' "$v"
}

# The idle mark, %: SPAWN_PLACE_GAP_SKIP_IDLE_PCT, else cnf
# env.box.fleet_load.gap_skip_idle_pct, else 50. 1 when it is 0 (no skip) or
# not a whole number 0..100 (one WARN).
spl_spawn_place_gap_skip_min() {
  local v="${SPAWN_PLACE_GAP_SKIP_IDLE_PCT-}" cnf="${SPAWN_PLACE_CNF:-$APP_PATH/csi-spl-cnf/csi-spl/all.env.yaml}"
  [[ -n "$v" || ! -r "$cnf" ]] || v="$(yq -r '.env.box.fleet_load.gap_skip_idle_pct // ""' "$cnf" 2>/dev/null)"
  v="${v:-50}"
  [[ "$v" =~ ^(0|[1-9][0-9]?|100)$ ]] || { do_log "WARN the gap skip's idle mark '$v' is not a whole % 0..100: no gap skip" >&2; return 1; }
  [[ "$v" != 0 ]] || return 1
  printf '%s' "$v"
}

# The box ROW's launch goes to: the box a hold set (_b), else its pin (a home
# placer: this box), else the load pick as the launcher asks it for this vendor
# (agy: with no vendor, as spl_spawn_place_pin_seat_full), the boxes it stays
# off (_x, SPL-9542) left out. Such a row falls back from a box that failed it:
# never to one at or over its high mark, which the pick may name as "the least
# over" (SPL-9730). 1: no box takes it.
spl_spawn_place_gap_box() {  # ROW
  local place box kind seat=0 off out high=""
  off="$(spl_spawn_place_failed_boxes "$1")"
  box="$(jq -r '._b // ""' <<<"$1")"
  place="$(jq -r '.placement // ""' <<<"$1")"
  if [[ -z "$box" ]]; then spl_spawn_place_pin_r "${place#*:}"; box="$REPLY"; fi
  if [[ -z "$box" ]]; then
    kind="${place%%:*}"; [[ "$kind" != agy ]] || kind=""
    [[ "$(spl_spawn_place_seats "[$1]")" == '[]' ]] || seat=1
    ! spl_spawn_place_author_row "$1" || high=1  # SPL-10222
    out="$(BOX_PICK_HIGH="$high" SPAWN_PLACE_LEAVE_OUT="$off" BOX_PICK_KIND="$kind" BOX_PICK_REVIEW_SEAT="$seat" spl_spawn_place_pick_out)"
    box="$(sed -n 's/^pick=//p' <<<"$out" | tail -1)"; box="${box%% *}"
    [[ -z "$off" ]] || ! spl_spawn_place_over_high "$box" "$out" || return 1
  fi
  [[ "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ && "$box" != hold && "$box" != nokind && " $off " != *" $box "* ]] || return 1
  printf '%s' "$box"
}

# 0 when BOX's load5 in PICK_OUT is at or over the high mark of its band.
spl_spawn_place_over_high() {  # BOX PICK_OUT
  local now hi
  read -r now _ _ _ hi _ < <(spl_spawn_place_fill_load "$1" "$2"; echo)
  [[ -n "$now" ]] && awk -v a="$now" -v h="$hi" 'BEGIN { exit !(a >= h) }'
}

# THE BURST GUARD: BOX's CPU idle, whole %, from a reading taken after SINCE
# (the epoch the last launch ended); 1 when there is none yet, so rows that
# wait together never start on one stale reading. This box is read live: the
# busy share since the read spl_spawn_place_gap_arm took after the launch, or
# since the last tick's (under SPAWN_PLACE_GAP_READ_S, 20 s: too short, the
# next tick reads); a state file that cannot be read is no reading. Another
# box: its latest box_stats sample on the hub, one per 5 min, so there the skip
# comes at most once per sample. OPEN (s, default 0; SPL-9352): this box's read
# lasts at least that long, another box's sample is taken at least that long
# after SINCE. A sample dated in the future is no reading, and neither is a busy
# share of 0: a box that runs a sampler is never at exactly 0.
spl_spawn_place_gap_idle() {  # BOX SINCE [OPEN]
  local cpu at f now open="${3:-0}" read_s="${SPAWN_PLACE_GAP_READ_S:-20}"
  now="$(date +%s)"
  (( open <= read_s )) || read_s="$open"
  if [[ "$1" == "${ASKS_BOX:-}" ]]; then
    f="$(spool_asks_dir)/.place.cpu/cpu-state.json"
    [[ -r "$f" ]] && at="$(stat -c %Y "$f" 2>/dev/null)" && (( at >= $2 && now - at >= read_s )) || return 1
    cpu="$(spl_spawn_place_gap_sample | jq -r '.cpu_pct // empty' 2>/dev/null)"
  else
    IFS=$'\t' read -r at cpu < <(spl_lane_spool box-stats list --since 15m 2>/dev/null |
      jq -r --arg b "$1" '[.rows[]? | select(.box == $b)] | max_by(.at) // empty | "\(.at)\t\(.cpu_pct // "")"' 2>/dev/null)
    at="$(spl_spawn_place_epoch "${at:-}")"
    (( at > $2 && at >= $2 + open && at <= now )) || return 1
  fi
  [[ "$cpu" =~ ^[0-9]+([.][0-9]+)?$ && "$cpu" =~ [1-9] ]] || return 1
  awk -v c="$cpu" 'BEGIN { i = 100 - c; print (i < 0 ? 0 : int(i)) }'
}

# This box's sample by the collector the box-stats cron runs, with the placer's
# own previous read (<asks dir>/.place.cpu), so neither shortens the other's
# window. 1, no sample, when the collector says on stderr that it could not use
# that read (corrupt, stale, another boot) and measured 250 ms instead: that is
# no reading since the last start.
spl_spawn_place_gap_sample() {
  local out json
  declare -F spl_box_stats_sample >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/post-box-stats.func.sh"
  out="$(spl_box_stats_sample 0 "$(spool_asks_dir)/.place.cpu" 2>&1)" || return 1
  json="${out##*$'\n'}"  # stdout is the one last line, the log lines stand before it
  [[ "${out%"$json"}" != *"over a 250 ms window"* ]] || return 1
  printf '%s\n' "$json"
}

# After a launch: the start is noted for the fill (SPL-9542), and this box's
# next reading starts. Best effort: with no read the gap holds as it always did.
spl_spawn_place_gap_arm() { spl_spawn_place_fill_note; spl_spawn_place_gap_sample >/dev/null 2>&1 || :; }
