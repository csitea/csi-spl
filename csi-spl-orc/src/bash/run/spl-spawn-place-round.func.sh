#!/bin/bash
#------------------------------------------------------------------------------
# ONE ROUND OF THE PLACER, ITS TIME (SPL-9730, spec 157 section 4.15). A run
# of the placer took 2.5 to 5.6 min in 24 h of its log, and no start is decided
# while it reads: that kept boxes under their band more minutes than every
# other cause. Here: the clock of its steps with one line when a run is slow,
# and the two measurements no start waits for, taken in the background.
# Sourced by spl-spawn-place.func.sh.
#------------------------------------------------------------------------------

# A run starts: no step yet. Outside a run the clock does nothing.
spl_spawn_place_clock_start() {
  declare -gA SPAWN_PLACE_STEPS=()
  SPAWN_PLACE_STEP="" SPAWN_PLACE_STEP_AT="${EPOCHREALTIME/[.,]/}" SPAWN_PLACE_ROUND_AT="${EPOCHREALTIME/[.,]/}"
}

# The step NAME starts and the one before it ends. Builtins only: it runs some
# 15 times a tick.
spl_spawn_place_clock() {  # NAME
  local now="${EPOCHREALTIME/[.,]/}"
  [[ -n "${SPAWN_PLACE_ROUND_AT:-}" ]] || return 0
  [[ -z "$SPAWN_PLACE_STEP" ]] || SPAWN_PLACE_STEPS[$SPAWN_PLACE_STEP]=$(( ${SPAWN_PLACE_STEPS[$SPAWN_PLACE_STEP]:-0} + now - SPAWN_PLACE_STEP_AT ))
  SPAWN_PLACE_STEP="$1" SPAWN_PLACE_STEP_AT="$now"
}

# A run ends: one line when it took more than SPAWN_PLACE_SLOW_S (60) seconds,
# with its slowest step and the two after it.
spl_spawn_place_clock_end() {
  local all max="${SPAWN_PLACE_SLOW_S:-60}" k top
  [[ -n "${SPAWN_PLACE_ROUND_AT:-}" ]] || return 0
  spl_spawn_place_clock ""
  all=$(( ${EPOCHREALTIME/[.,]/} - SPAWN_PLACE_ROUND_AT )); SPAWN_PLACE_ROUND_AT=""
  [[ "$max" =~ ^(0|[1-9][0-9]{0,5})$ ]] || max=60
  (( all > max * 1000000 )) || return 0
  top="$(for k in "${!SPAWN_PLACE_STEPS[@]}"; do printf '%s\t%s\n' "$(( SPAWN_PLACE_STEPS[$k] / 1000000 ))" "$k"; done | sort -rn |
    awk -F'\t' 'NR == 1 { s = $2 " " $1 " s" } NR == 2 || NR == 3 { s = s (NR == 2 ? "; then " : ", ") $2 " " $1 " s" } END { print s }')"
  do_log "WARN slow round: this run of the placer took $(( all / 1000000 )) s, over $max s, with ${SPAWN_PLACE_FILL_STARTS:-0} start(s); slowest step: ${top:-unknown}; at $(date -u +%Y-%m-%dT%H:%M:%SZ) (SPL-9730)"
}

# 3b. The live share for the 24 h sample when one is due (every 10 min), and
# the load one start brings, every 6 h: both list a week of asks (21 s of a
# 38 s step, measured), and no start waits for them, so a process of its own
# takes them, one at a time (its lock). One that failed says so in the next run.
spl_spawn_place_band_sample() {
  local d f; d="$(spool_asks_dir)"; f="$d/.place.sample.failed"
  if [[ -e "$f" ]]; then do_log "WARN the live share could not be read by the last sample: $(head -c 200 "$f")"; rm -f "$f"; fi
  spl_spawn_share_sample_due || spl_spawn_place_learn_due || return 0
  ( spl_spawn_place_flight_fds
    exec 9>>"$d/.place.sample.lock"; flock -n 9 || exit 0
    ! spl_spawn_share_sample_due || spl_spawn_share || echo "no 24 h sample at $(date -u +%H:%M:%SZ)" >"$f"
    ! spl_spawn_place_learn_due || spl_spawn_place_learn ) >/dev/null 2>&1 </dev/null &
}

# 0 when the last try to measure (<asks dir>/.place.per-start.at) is
# SPAWN_PLACE_LEARN_MIN (360) old or not there; 0 min = off.
spl_spawn_place_learn_due() {
  local min="${SPAWN_PLACE_LEARN_MIN:-360}"
  [[ "$min" =~ ^[1-9][0-9]{0,4}$ ]] || return 1
  (( $(date +%s) - $(stat -c %Y "$(spool_asks_dir)/.place.per-start.at" 2>/dev/null || echo 0) >= min * 60 ))
}

# What one start adds to load5, per box, from the last 24 h: the change of
# load5 over 10 min (box_stats, a sample every 5 min) against the starts of
# those 10 min (the hub's asks closed "placed: <ID>@<box>"), least squares.
# Writes "<box>\t<slope>\t<standard error>\t<starts>" to .place.per-start; a
# read that failed keeps the old file, its age too, and is tried again when due.
spl_spawn_place_learn() {
  local f stats asks
  f="$(spool_asks_dir)/.place.per-start"; : >"$f.at"
  stats="$(spl_lane_spool box-stats list --since 25h 2>/dev/null | jq -r '.rows[]? | [.box, .at, .load5] | @tsv' 2>/dev/null)"
  asks="$(spl_asks_hub_list 2>/dev/null | jq -r '.[] | select(.state == "done") | (.reason // "" | capture("^placed: [a-z]-[0-9]{3}@(?<b>[a-z0-9-]+)")) as $c | [$c.b, .updated_at, "s"] | @tsv' 2>/dev/null)"
  if [[ -z "$stats" || -z "$asks" ]]; then return 1; fi
  { printf '%s\n' "$asks"; printf '%s\n' "$stats"; } | spl_spawn_place_learn_fit >"$f.$$" && mv -f "$f.$$" "$f"
}

# "<box>\t<ISO time>\t<load5, or s for a start>" lines on stdin -> the fit.
spl_spawn_place_learn_fit() {
  TZ=UTC jq -R -s -r '[split("\n")[] | select(length > 0) | split("\t") | {b: .[0], t: (.[1] | sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | try fromdateiso8601 catch null), v: .[2]} | select(.t != null)]
    | group_by(.b)[] | .[0].b as $b
    | ([.[] | select(.v != "s")] | sort_by(.t)) as $l | ([.[] | select(.v == "s") | .t]) as $s
    | [range(0; $l | length) as $i | $l[$i] as $a | (first($l[$i + 1:$i + 6][] | select(.t - $a.t >= 540 and .t - $a.t <= 780)) // empty) as $z
       | {x: ([$s[] | select(. > $a.t and . <= $z.t)] | length), y: (($z.v | tonumber) - ($a.v | tonumber))}] as $p
    | ($p | length) as $n | select($n > 2)
    | (($p | map(.x) | add) / $n) as $mx | (($p | map(.y) | add) / $n) as $my
    | ($p | map((.x - $mx) * (.x - $mx)) | add) as $xx | select($xx > 0)
    | (($p | map((.x - $mx) * (.y - $my)) | add) / $xx) as $k
    | (($p | map((.y - $my - $k * (.x - $mx)) | . * .) | add) / ($n - 2) / $xx | sqrt) as $e
    | "\($b)\t\($k * 100 | round / 100)\t\($e * 100 | round / 100)\t\($s | length)"'
}

# The load one coming start counts for on BOX, cores: the measured slope plus
# two standard errors, at least 1, when 50 or more starts measured it in the
# last 24 h, never over cnf load_per_start; else that.
spl_spawn_place_per_start() {  # BOX
  local p="${SPAWN_PLACE_FILL_CNF[load_per_start]:-2}" f
  f="$(spool_asks_dir)/.place.per-start"
  (( $(date +%s) - $(stat -c %Y "$f" 2>/dev/null || echo 0) < 86400 )) || { printf '%s' "$p"; return 0; }
  awk -F'\t' -v b="$1" -v p="$p" '$1 == b && $2 ~ /^-?[0-9.]+$/ && $3 ~ /^[0-9.]+$/ && $4 >= 50 { v = $2 + 2 * $3; if (v < 1) v = 1; if (v < p) p = v } END { printf "%s", p }' "$f"
}
