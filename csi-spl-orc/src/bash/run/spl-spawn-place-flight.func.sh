#!/bin/bash
#------------------------------------------------------------------------------
# STARTS IN FLIGHT (SPL-9542, spec 157 section 4.13): once a row's launcher, a
# process of its own, places it on another box, its answer is landed later. So
# is a start on this box, from its first moment (SPL-9730).
# <asks dir>/.place.flight/<ask id>/: args (NUL separated), pid, out, err, rc
# (last: the launcher ended), box and stamp (it is in flight: "<sent epoch>
# <.place.last before it> <.place.agent's epoch before it> <the lane in it>").
# shellcheck disable=SC2034 # the locals SPAWN_PLACE_* are read by the functions called

# "ask <id>" per start in flight to BOX.
spl_spawn_place_flight_on() {  # BOX
  grep -lxF -- "$1" "$(spool_asks_dir)"/.place.flight/*/box 2>/dev/null | sed 's,/box$,,; s,.*/,ask ,'
  return 0
}

# 0 when BOX has its in_flight_per_box starts in flight; the words in REPLY.
spl_spawn_place_flight_full() {  # BOX
  local n max="${SPAWN_PLACE_FILL_CNF[in_flight_per_box]:-3}"
  n="$(spl_spawn_place_flight_on "$1" | grep -c .)"
  (( max > 0 && n >= max )) && REPLY="$n start(s) in flight to $1, at most $max at once"
}

# Closes what a launcher inherited: it outlives the run, whose locks must not.
spl_spawn_place_flight_fds() {
  local n
  for n in /proc/self/fd/*; do n="${n##*/}"; (( n < 3 || n == 255 )) || eval "exec $n>&-"; done
}

# Waits for the launcher of flight DIR: 0 = it starts on this box (BOX, the one
# the launch names, or the launcher's own pick) or its request goes to another
# one: the start is in flight and counts as one of this run; 1 = it ended. The naps
# rise 0.01 0.02 0.05 0.1, then 0.2 s: a launcher that ends or names its box at
# once is seen at once, not after a whole 0.2 s (SPL-10288: 69 of them were 14 s
# of spl-spawn-place-failed.tst.sh).
spl_spawn_place_flight_left() {  # DIR ASK_ID [BOX]
  local box="" here="${3:-}" own="|[^ ]+ stays" d pid nap=0.01; d="$(spool_asks_dir)"; pid="$(<"$1/pid")"
  declare -p SPAWN_PLACE_FILL_CNF >/dev/null 2>&1 || declare -gA SPAWN_PLACE_FILL_CNF=()  # a launch outside a run has none
  [[ "$here" != local ]] || here="${ASKS_BOX:-}"
  [[ "$here" == "${ASKS_BOX:-}" ]] || here=""
  [[ -n "${SPAWN_PLACE_FILL_CNF[in_flight_per_box]:-}" ]] || here="" own=""  # outside a run no later step lands a start here: wait
  until [[ -s "$1/rc" ]] || ! kill -0 "$pid" 2>/dev/null; do
    [[ "${SPAWN_PLACE_FILL_CNF[in_flight_per_box]:-3}" == 0 ]] ||
      box="${here:-$(sed -nE 's/^spawn-window: (placing .*'"$own"') on ([a-z0-9][a-z0-9-]*) \(.*/\2/p' "$1/err" | sed -n 1p)}"
    [[ -z "$box" ]] || break
    sleep "$nap"
    case "$nap" in 0.01) nap=0.02 ;; 0.02) nap=0.05 ;; 0.05) nap=0.1 ;; *) nap=0.2 ;; esac
  done
  [[ -n "$box" ]] || return 1
  echo "$(stat -c %Y "$d/.place.last" 2>/dev/null || echo 0) ${prev:-0} $(stat -c %Y "$d/.place.agent" 2>/dev/null || echo 0) $(head -1 "$d/.place.agent" 2>/dev/null)" >"$1/stamp"  # prev: spl_spawn_place_take's
  : >"$d/.place.agent"  # sent, no lane yet: the gap runs, the fill goes on
  echo "$box" >"$1/box"; spl_spawn_place_fill_note sent; spl_spawn_place_reason "$2" ""
  do_log "INFO ask ${2:0:8} is in flight to $box since $(date -u +%H:%M:%SZ), $(spl_spawn_place_flight_on "$box" | grep -c .) there now (SPL-9542)"
}

# Lands every flight that ended, never waits for one. One with no answer read
# in time is dropped: its row is left to its reply and its claim limit.
spl_spawn_place_flight_collect() {  # [home]
  local f age SPAWN_PLACE_FULL_HERE=""
  for f in "$(spool_asks_dir)"/.place.flight/*; do
    [[ -d "$f" ]] || continue
    age=$(( $(date +%s) - $(stat -c %Y "$f/rc" 2>/dev/null || stat -c %Y "$f") ))
    if [[ -s "$f/rc" ]] && (( age < ${SPAWN_PLACE_CLAIM_MIN:-10} * 60 )); then
      [[ -n "${1:-}" ]] || SPAWN_PLACE_FULL_HERE="$(spl_spawn_place_full_here)"
      spl_spawn_place_flight_land "$f" "${f##*/}"
    elif [[ -s "$f/rc" ]] || ! kill -0 "$(cat "$f/pid" 2>/dev/null)" 2>/dev/null || (( age >= ${SPAWN_PLACE_LOCK_MIN:-30} * 60 )); then
      do_log "WARN ask $(cut -c1-8 <<<"${f##*/}"): its start in flight ended with no answer read in time, its row stays as it is (SPL-9542)"
      spl_spawn_place_failed_line "${f##*/}" "$(cat "$f/box" 2>/dev/null)" "no answer read in time" unknown
      rm -rf "${f:?}"
    fi
  done
}

# One flight that ended. Its launch gap is as if the placer had waited: a hold
# burns none, nor a failed one that started nothing (it goes to another box), nor
# one whose result is not known: that one holds its own row and its box only
# (SPL-9730): the lane started before it is the last one again
# (spl_spawn_place_flight_undo). The fifth failure in a row holds from now (.place.agent older).
spl_spawn_place_flight_land() {  # DIR ASK_ID
  local d rc=0 was sent=0 before=0 at=0 agent="" floor="" SPAWN_PLACE_FILL_STARTS=0 SPAWN_PLACE_FILL_NOW=""
  SPAWN_PLACE_FAILED_ASK=""
  d="$(spool_asks_dir)"; was="$(stat -c %Y "$d/.place.agent" 2>/dev/null || echo 0)"
  [[ ! -s "$1/stamp" ]] || read -r sent before at agent <"$1/stamp"
  do_log "INFO ask ${2:0:8}: its start in flight to $(cat "$1/box" 2>/dev/null || echo "?") ended at $(date -u -r "$1/rc" +%H:%M:%SZ), exit $(<"$1/rc") (SPL-9542)"
  touch -d @0 "$d/.place.agent"
  ! grep -qa '"_f":true' "$1/args" 2>/dev/null || floor=1  # a refactor floor pick (SPL-9837)
  spl_spawn_place_landed "$1" || rc=$?
  (( rc != 10 )) || SPAWN_PLACE_FLOOR_HELD="${floor:-${SPAWN_PLACE_FLOOR_HELD:-}}"
  (( $(stat -c %Y "$d/.place.agent") == 0 )) || return 0
  (( rc == 10 || rc == 11 )) || { touch "$d/.place.last"; return 0; }
  touch -d "@$was" "$d/.place.agent"
  spl_spawn_place_flight_undo "$sent" "$before" "$at" "$agent"
  [[ "${SPAWN_PLACE_FAILED_ASK:-}" == "$2" ]] || SPAWN_PLACE_FILL_SKIP="$(jq -c --arg i "$2" '. + [$i]' <<<"${SPAWN_PLACE_FILL_SKIP:-[]}")"
}

# A start in flight that started nothing burns no gap (SPL-10063): .place.last and
# the lane of .place.agent are again what its stamp kept. Before, the lane's name
# was lost, so its progress was not seen and the gap held to its 10 min. A start
# still in flight that was sent after it takes those values over in its own stamp.
spl_spawn_place_flight_undo() {  # SENT BEFORE AT AGENT
  local d f s b wait=0; d="$(spool_asks_dir)"
  for f in "$d"/.place.flight/*/stamp; do
    [[ -s "$f" ]] && read -r s b _ <"$f" || continue
    (( b != $1 )) || echo "$s $2 $3 $4" >"$f"
    (( s != $1 )) || wait=1  # sent in the same second
  done
  (( wait == 0 && $(stat -c %Y "$d/.place.last" 2>/dev/null || echo 0) == $1 )) || return 0
  touch -d "@$2" "$d/.place.last"
  [[ -z "$4" || -s "$d/.place.agent" ]] || { echo "$4" >"$d/.place.agent"; touch -d "@$3" "$d/.place.agent"; }
}
