#!/bin/bash
#------------------------------------------------------------------------------
# @description do_spl_refactor_hold - prints `held` or `open`: whether the
# @description refactor workday hold is on at RHYTHM_NOW (spec 166 row B9;
# @description owner HUM-10, t1 e4b7878a msg 2a349537: "we should not run any
# @description refactoring from 08:00 till 20:00 during the work days to fee up
# @description space for the ad-hoc work", msg 7f37902a: "make this the
# @description default behaviour"). Held = cnf
# @description env.rhythm.refactor_workday_hold.enabled (default true), the
# @description day (ISO, 1 = Monday .. 7 = Sunday) is one of its days (default
# @description 1-5) and the hour is in [start, end) (default 8 to 20), day and
# @description hour read in env.rhythm.timezone with TZ=<zone> date: CET in
# @description winter, CEST in summer, never a fixed UTC offset. While held the
# @description placer places no Class: refactor row (each stays queued in
# @description place, spl_spawn_place_refactor_hold) and pauses the live
# @description refactor lanes, which it resumes when the hold ends
# @description (spl_refactor_hold_lanes): their sessions stay up.
# @param RHYTHM_NOW (optional) - the moment to judge, any `date -d` form (2026-12-01T07:00Z); default now
# @param RHYTHM_CNF (optional) - as do_spl_rhythm_phase: env.rhythm.timezone and env.rhythm.refactor_workday_hold
# @example ./run -a do_spl_refactor_hold
# @example RHYTHM_NOW=2026-12-01T07:00Z ./run -a do_spl_refactor_hold
#------------------------------------------------------------------------------
# Test seams: REFACTOR_HOLD_FORCE (held|open) sets the placer's verdict, so a
# test that runs the placer at the wall clock does not depend on the hour;
# REFACTOR_HOLD_SCAN_MIN (minutes between two live lane scans while held,
# default 5).
declare -F spl_rhythm_conf >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-rhythm-phase.func.sh"

do_spl_refactor_hold() {
  local rc=0
  spl_refactor_hold_conf || return 1
  spl_refactor_hold_in "${RHYTHM_NOW:-now}" || rc=$?
  case "$rc" in 0) echo held ;; 1) echo open ;; *) return 1 ;; esac
}

# SPL_RHOLD_ON (1|0), SPL_RHOLD_START, _END, _DAYS ("1 2 3 4 5"),
# SPL_RHOLD_LABEL and SPL_RHYTHM_TZ from cnf env.rhythm (spl_rhythm_conf
# finds the file); the spec's default where the cnf or a key is absent; a
# refusal when a value is wrong.
spl_refactor_hold_conf() {
  local cnf="" v d
  spl_rhythm_conf || return 1
  cnf="$SPL_RHYTHM_CNF"
  SPL_RHOLD_ON=1 SPL_RHOLD_START=8 SPL_RHOLD_END=20 SPL_RHOLD_DAYS="1 2 3 4 5"
  if [[ -n "$cnf" ]]; then
    v="$(yq -r '.env.rhythm.refactor_workday_hold.enabled' "$cnf" 2>/dev/null)"
    case "$v" in true | null | "") ;; false) SPL_RHOLD_ON=0 ;;
      *) do_log "FATAL cnf env.rhythm.refactor_workday_hold.enabled must be true or false, got: '$v'"; return 1 ;; esac
    v="$(yq -r '.env.rhythm.refactor_workday_hold.start // ""' "$cnf" 2>/dev/null)"; [[ -n "$v" ]] && SPL_RHOLD_START="$v"
    v="$(yq -r '.env.rhythm.refactor_workday_hold.end // ""' "$cnf" 2>/dev/null)"; [[ -n "$v" ]] && SPL_RHOLD_END="$v"
    v="$(yq -r '.env.rhythm.refactor_workday_hold.days // [] | join(" ")' "$cnf" 2>/dev/null)"; [[ -n "$v" ]] && SPL_RHOLD_DAYS="$v"
  fi
  [[ "$SPL_RHOLD_START" =~ ^[0-9]{1,2}$ && "$SPL_RHOLD_END" =~ ^[0-9]{1,2}$ ]] &&
    ((10#$SPL_RHOLD_START < 10#$SPL_RHOLD_END && 10#$SPL_RHOLD_END <= 23)) ||
    { do_log "FATAL cnf env.rhythm.refactor_workday_hold start and end must be hours 0..23, start before end, got: '$SPL_RHOLD_START' '$SPL_RHOLD_END'"; return 1; }
  for d in $SPL_RHOLD_DAYS; do
    [[ "$d" =~ ^[1-7]$ ]] || { do_log "FATAL cnf env.rhythm.refactor_workday_hold.days must be ISO days 1..7, got: '$SPL_RHOLD_DAYS'"; return 1; }
  done
  SPL_RHOLD_START=$((10#$SPL_RHOLD_START)) SPL_RHOLD_END=$((10#$SPL_RHOLD_END))
  SPL_RHOLD_LABEL="$(printf 'refactor workday hold (%02d-%02d %s %s)' "$SPL_RHOLD_START" "$SPL_RHOLD_END" "$(spl_refactor_hold_days "$SPL_RHOLD_DAYS")" "$SPL_RHYTHM_TZ")"
}

# The ISO DAYS as names: a run of 3 or more as Mon-Fri, else Mon,Wed.
spl_refactor_hold_days() {  # DAYS
  local n=(x Mon Tue Wed Thu Fri Sat Sun) s
  s="$(tr ' ' '\n' <<<"$1" | grep . | sort -nu | tr '\n' ' ')"
  read -ra s <<<"$s"
  if (( ${#s[@]} >= 3 && s[-1] - s[0] == ${#s[@]} - 1 )); then printf '%s-%s' "${n[s[0]]}" "${n[s[-1]]}"; return 0; fi
  local o="" d; for d in "${s[@]}"; do o+="${o:+,}${n[d]}"; done; printf '%s' "$o"
}

# 0 = NOW is inside the hold, 1 = outside (or the hold is off), 2 = NOW is no
# date. Needs spl_refactor_hold_conf first.
spl_refactor_hold_in() {  # NOW
  local dow="" hour=""
  ((SPL_RHOLD_ON)) || return 1
  read -r dow hour < <(TZ="$SPL_RHYTHM_TZ" date -d "$1" '+%u %H' 2>/dev/null)
  [[ -n "$dow" && -n "$hour" ]] || { do_log "FATAL RHYTHM_NOW is not a date: '$1'"; return 2; }
  [[ " $SPL_RHOLD_DAYS " == *" $dow "* ]] || return 1
  hour=$((10#$hour))
  ((hour >= SPL_RHOLD_START && hour < SPL_RHOLD_END))
}

# SPL_RHOLD_STATE = held or open at RHYTHM_NOW, read once per placer tick. A
# cnf that cannot be read is open, one WARN: refactor rows are placed as
# before rather than held forever by a typo.
spl_refactor_hold_state() {
  local rc=0
  SPL_RHOLD_STATE=open
  case "${REFACTOR_HOLD_FORCE:-}" in
    held | open) spl_refactor_hold_conf >&2 || true; SPL_RHOLD_STATE="$REFACTOR_HOLD_FORCE"; return 0 ;;
  esac
  spl_refactor_hold_conf >&2 || { do_log "WARN the refactor workday hold could not be read: refactor rows are placed as before this tick" >&2; return 0; }
  spl_refactor_hold_in "${RHYTHM_NOW:-now}" >&2 || rc=$?
  ((rc == 0)) && SPL_RHOLD_STATE=held
  return 0
}

# 0 when the hold is on now (SPL_RHOLD_STATE, read when unset).
spl_refactor_hold_held() {
  [[ -n "${SPL_RHOLD_STATE:-}" ]] || spl_refactor_hold_state
  [[ "$SPL_RHOLD_STATE" == held ]]
}

# 2g. Spec 166 row B9: while the hold is on, every queued Class: refactor row
# HOLDS: it stays queued at its place, out of this tick's line, never
# declined or dead-lettered, so the bug, feature and ci rows behind it are
# placed; its .place.wait line (the queue view's WAIT) and ONE log line a
# tick, "hold reason=<label>", say why. Outside the hold the lines go and the
# rows are placed in their queue order. Prints ROWS minus the held ones.
spl_spawn_place_refactor_hold() {  # MARKED ROWS
  local id held=()
  if spl_refactor_hold_held; then
    mapfile -t held < <(jq -r '.[] | select(.state == "queued" and (.class // "") == "refactor") | .ask_id' <<<"$1")
    for id in "${held[@]}"; do spl_spawn_place_wait "$id" "$SPL_RHOLD_LABEL: placed from $(printf '%02d' "$SPL_RHOLD_END"):00 or on a day off"; done
    (( ${#held[@]} == 0 )) ||
      do_log "INFO hold reason=$SPL_RHOLD_LABEL: ${#held[@]} refactor row(s) stay queued in place ($(printf '%s\n' "${held[@]}" | cut -c1-8 | paste -sd' ' -)); the rows behind them are placed (spec 166 row B9)" >&2
  fi
  spl_spawn_place_wait_keep held "$(printf '%s\n' "${held[@]}")" "^refactor workday hold \\("
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" '[.[] | select(.ask_id as $i | $h | index($i) | not)]' <<<"$1"
}

# Spec 166 row B9, item 3 (owner poll 6cd1249f answer B, msg e1bf95cc: "Is
# paused at 07:00Z and resumes at 19:00Z"): while the hold is on, each live
# lane of class refactor (the share's lanes: the class of the ask that placed
# it, else its brief's Class: line) gets ONE pause note on task refactor-hold:
# finish the running command, commit, start nothing, stay idle in the
# session. It is recorded in <asks dir>/.refactor-hold.paused
# ("<ID>@<box>\t<epoch>\t<tries>"). The live lanes are read at most every
# REFACTOR_HOLD_SCAN_MIN (5) minutes. Outside the hold each recorded lane
# gets ONE resume note and its line goes; a note not delivered is tried on
# the next tick, 3 times at most. The session, its worktree and its issue
# survive: nothing is closed, retired or ended.
spl_refactor_hold_lanes() {  # HOLDER
  local d f scan share id
  d="$(spool_asks_dir)"; f="$d/.refactor-hold.paused"; scan="$d/.refactor-hold.scan"
  if ! spl_refactor_hold_held; then
    [[ -s "$f" ]] && spl_refactor_hold_resume "$1" "$f"
    rm -f "$scan"
    return 0
  fi
  (( $(date +%s) - $(stat -c %Y "$scan" 2>/dev/null || echo 0) >= ${REFACTOR_HOLD_SCAN_MIN:-5} * 60 )) || return 0
  share="${SPAWN_PLACE_SHARE:-}"
  [[ -n "$share" ]] || share="$(spl_spawn_share)" || { do_log "WARN refactor hold: the live lanes could not be read: no lane paused this tick"; return 0; }
  touch "$scan"
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    awk -F'\t' -v i="$id" '$1 == i { f = 1 } END { exit !f }' "$f" 2>/dev/null && continue
    spl_spawn_q_send "$1" "$id" note refactor-hold "$(spl_refactor_hold_note pause)" || continue
    printf '%s\t%s\t0\n' "$id" "$(date +%s)" >>"$f"
    do_log "OK refactor hold: $id paused ($SPL_RHOLD_LABEL); it is resumed at $(printf '%02d' "$SPL_RHOLD_END"):00 $SPL_RHYTHM_TZ"
  done < <(jq -r '.lanes[]? | select(.class == "refactor") | .id' <<<"$share")
}

# The resume half: one resume note to each lane of FILE; a lane whose note
# was not delivered stays for the next tick, 3 tries in all.
spl_refactor_hold_resume() {  # HOLDER FILE
  local id t n tmp="$2.$$"
  : >"$tmp"
  while IFS=$'\t' read -r id t n; do
    [[ -n "$id" ]] || continue
    if spl_spawn_q_send "$1" "$id" note refactor-hold "$(spl_refactor_hold_note resume)"; then
      do_log "OK refactor hold: $id resumed"
    elif (( ${n:-0} + 1 < 3 )); then
      printf '%s\t%s\t%s\n' "$id" "$t" "$(( ${n:-0} + 1 ))" >>"$tmp"
    else
      do_log "WARN refactor hold: the resume note to $id was not delivered 3 times: dropped, the lane needs a look"
    fi
  done <"$2"
  if [[ -s "$tmp" ]]; then mv -f "$tmp" "$2"; else rm -f "$tmp" "$2"; fi
}

# The note's text: pause or resume.
spl_refactor_hold_note() {  # pause|resume
  local end
  end="$(printf '%02d' "${SPL_RHOLD_END:-20}"):00 ${SPL_RHYTHM_TZ:-Europe/Berlin}"
  if [[ "$1" == pause ]]; then
    printf '%s' "**REFACTOR WORKDAY HOLD: PAUSE.** Your lane is a refactor lane and the ${SPL_RHOLD_LABEL:-refactor workday hold} is on (owner HUM-10, t1 e4b7878a msgs 2a349537 and 7f37902a; poll 6cd1249f answer B, msg e1bf95cc; spec 166 row B9). Finish the command you are running, commit what you have in your worktree, start nothing new, then stay idle in this session. Do NOT exit, do NOT run /exit-clean, close nothing and end no issue: your session, worktree, branch and issue stay as they are. A message on your own task (a send-back, an ACCEPTED) is still answered. The placer sends **REFACTOR WORKDAY HOLD: RESUME** on this task at $end; continue your brief then."
  else
    printf '%s' "**REFACTOR WORKDAY HOLD: RESUME.** The ${SPL_RHOLD_LABEL:-refactor workday hold} ended at $end: continue your brief where you stopped (spec 166 row B9)."
  fi
}
