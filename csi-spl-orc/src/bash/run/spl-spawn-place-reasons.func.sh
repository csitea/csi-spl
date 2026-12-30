#!/bin/bash
#------------------------------------------------------------------------------
# WHY A WAITING JOB DID NOT START HERE (SPL-10179, spec 157 4.19.10 J4). With
# env.box.intake.per_box.<box>.reasons on, each round of this box's placer adds
# to <spool root>/dispatch/intake-rounds.tsv one ROUND line and one ROW line per
# waiting row it did not start. The reason is the placer's own: the hold, or the
# drop from the line, that said no first writes it down where it decides
# (<asks dir>/.place.run/reasons); nothing is judged a second time. A row no
# test refused gets the reason the round itself ended with. Off = nothing here
# runs. Sourced by spl-spawn-place.func.sh.
#------------------------------------------------------------------------------

# A run starts: the switch, and nothing known yet.
spl_spawn_place_reasons_start() {
  SPAWN_PLACE_REASONS="" SPAWN_PLACE_RUN_DIR="" SPAWN_PLACE_SEEN="" SPAWN_PLACE_ENDED="" SPAWN_PLACE_TRIED=""
  [[ " $(spl_spawn_place_own_runs reasons) " != *" $ASKS_BOX "* ]] || SPAWN_PLACE_REASONS=1
}

# ASK_ID did not start, for WHY; WHY "" = it started, or was sent to its box.
spl_spawn_place_reason() {  # ASK_ID WHY
  [[ -n "${SPAWN_PLACE_REASONS:-}" && -n "${SPAWN_PLACE_RUN_DIR:-}" ]] || return 0
  printf '%s\t%s\n' "$1" "${2//[$'\t\r\n']/ }" 2>/dev/null >>"$SPAWN_PLACE_RUN_DIR/reasons" || :
}

# The queued rows of BEFORE that a step left out of AFTER, for WHY (jq, on the row).
spl_spawn_place_reason_gone() {  # BEFORE AFTER WHY
  [[ -n "${SPAWN_PLACE_REASONS:-}" && -n "${SPAWN_PLACE_RUN_DIR:-}" ]] || return 0
  jq -r --slurpfile a <(printf '%s' "$2") '($a[0] | map(.ask_id)) as $in
    | .[] | select(.state == "queued" and (.ask_id as $i | $in | index($i) | not)) | .ask_id + "\t" + ('"$3"')' \
    <<<"$1" 2>/dev/null >>"$SPAWN_PLACE_RUN_DIR/reasons" || :
}

# The reason of a row no test refused: what ended the round before its turn.
spl_spawn_place_reasons_rest() {
  local n="${SPAWN_PLACE_FILL_STARTS:-0}"
  if [[ -n "$SPAWN_PLACE_ENDED" ]]; then printf '%s' "$SPAWN_PLACE_ENDED"
  elif [[ -z "$SPAWN_PLACE_RUN_DIR" ]]; then printf 'not known: the round could write no notes'
  elif (( n > 0 && n >= ${SPAWN_PLACE_FILL_CNF[starts_per_tick]:-0} )); then printf 'the round ended before its turn: it made %s start(s), the most of one round' "$n"
  elif (( n > 0 )); then printf 'the round ended before its turn, after %s start(s): %s' "$n" "${SPAWN_PLACE_FILL_WHY:-no box under its load band takes one more}"
  else printf 'the round ended before its turn: the row(s) tried before it did not start'; fi
}

# A run ends: its lines go to the log in one write. A run that found another one
# going judged nothing and writes nothing. A log that cannot be written is one
# WARN; the placing is not affected.
spl_spawn_place_reasons_write() {
  local box="${ASKS_BOX:-}" out load came lo hi k room=yes rows="" waiting="?" at
  [[ -n "${SPAWN_PLACE_REASONS:-}" && -n "$SPAWN_PLACE_SEEN$SPAWN_PLACE_ENDED" ]] || return 0
  declare -p SPAWN_PLACE_FILL_CNF >/dev/null 2>&1 || spl_spawn_place_fill_cnf
  out="$(spl_spawn_place_pick_out)"  # the run's own answer, when it asked
  read -r load came _ lo hi k < <(spl_spawn_place_fill_load "$box" "$out"; echo)
  spl_spawn_place_fill_judge "$box" "$out" || room="no: ${REPLY:-not under its low mark with the starts that are coming}"
  [[ -n "$load" ]] || room="?"
  at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  if [[ -n "$SPAWN_PLACE_SEEN" ]]; then
    rows="$(jq -r --rawfile n <(cat "${SPAWN_PLACE_RUN_DIR:-/nonexistent}/reasons" 2>/dev/null) --arg pre "$at"$'\tROW\t'"$box" \
      --arg rest "$(spl_spawn_place_reasons_rest)" --arg tried "$SPAWN_PLACE_TRIED" '
      (reduce ($n | split("\n")[] | select(. != "") | split("\t")) as $l ({}; if $l[1] == "" then .[$l[0]] = "" elif (.[$l[0]] // "") == "" then .[$l[0]] = $l[1] else . end)) as $why
      | ($tried | split(" ")) as $tried
      | .[] | .ask_id as $i | select($why[$i] != "")
      | [$i, (.priority // 3 | tostring), (.placement // "" | if . == "" then "-" else . end),
         ($why[$i] // if .state == "acked" then "claimed by \(.acked_by // "?"): its start is going on"
          elif ($tried | index($i)) != null then "tried, and the hub or its launcher did not take it: the log of the placer says why" else $rest end)]
      | $pre + "\t" + (map(gsub("[\t\r\n]"; " ")) | join("\t"))' <<<"$SPAWN_PLACE_SEEN" 2>/dev/null)" && waiting="$(grep -c . <<<"$rows")" ||
      [[ "$waiting" != "?" ]] || do_log "WARN the reasons of the waiting rows could not be read: this round's line stands alone (SPL-10179)"
  fi
  out="$(printf '%s\t' "$at" ROUND "$box" "${load:-?}" "${lo:-?}" "${hi:-?}" "${k:-?}" "${came:-?}" "$room" "${SPAWN_PLACE_FILL_STARTS:-0}" "$waiting")${SPAWN_PLACE_ENDED:--}"
  spl_spawn_place_reasons_append "$out${rows:+$'\n'$rows}" ||
    do_log "WARN the round's line and reasons could not be written to ${SPAWN_PLACE_REASONS_LOG:-$SPOOL_ROOT/dispatch/intake-rounds.tsv}: placing is not affected (SPL-10179)"
}

# Adds TEXT to the log under its lock, whole or not at all. Over
# SPAWN_PLACE_REASONS_MAX_KB (10240) the log becomes <log>.1, whose old one goes.
spl_spawn_place_reasons_append() {  # TEXT
  local f="${SPAWN_PLACE_REASONS_LOG:-$SPOOL_ROOT/dispatch/intake-rounds.tsv}" max="${SPAWN_PLACE_REASONS_MAX_KB:-10240}" size
  [[ "$max" =~ ^[1-9][0-9]{0,6}$ ]] || max=10240
  (
    flock -w 5 7 || exit 1
    size="$(stat -c %s "$f" 2>/dev/null || echo 0)"
    if (( size > 0 && size + ${#1} > max * 1024 )); then mv -f "$f" "$f.1" && size=0 || exit 1; fi
    printf '%s\n' "$1" >>"$f" || { truncate -s "$size" "$f"; exit 1; }
  ) 2>/dev/null 7>>"$f.lock"
}
