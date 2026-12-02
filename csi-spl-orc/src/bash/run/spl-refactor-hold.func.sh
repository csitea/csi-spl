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
    [[ -z "$v" && "$(yq -r '.env.rhythm.refactor_workday_hold.days | type' "$cnf" 2>/dev/null)" == '!!seq' ]] && SPL_RHOLD_DAYS=none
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
# before rather than held forever by a typo. SPL_RHOLD_UNREAD is 1 when the
# hold could not be read (the cnf, or RHYTHM_NOW is no date), else empty.
spl_refactor_hold_state() {
  local rc=0
  SPL_RHOLD_STATE=open SPL_RHOLD_UNREAD=""
  case "${REFACTOR_HOLD_FORCE:-}" in
    held | open) spl_refactor_hold_conf >&2 || true; SPL_RHOLD_STATE="$REFACTOR_HOLD_FORCE"; return 0 ;;
  esac
  spl_refactor_hold_conf >&2 || { SPL_RHOLD_UNREAD=1; do_log "WARN the refactor workday hold could not be read: refactor rows are placed as before this tick" >&2; return 0; }
  spl_refactor_hold_in "${RHYTHM_NOW:-now}" >&2 || rc=$?
  ((rc == 0)) && SPL_RHOLD_STATE=held
  ((rc > 1)) && SPL_RHOLD_UNREAD=1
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
    mapfile -t held < <(jq -r '.[] | select(.state == "queued" and (.class // "") == "refactor") | .ask_id' <<<"$1"; spl_refactor_hold_seat_rows "$1")
    for id in "${held[@]}"; do spl_spawn_place_wait "$id" "$SPL_RHOLD_LABEL: placed from $(printf '%02d' "$SPL_RHOLD_END"):00 or on a day off"; done
    (( ${#held[@]} == 0 )) ||
      do_log "INFO hold reason=$SPL_RHOLD_LABEL: ${#held[@]} refactor row(s) stay queued in place ($(printf '%s\n' "${held[@]}" | cut -c1-8 | paste -sd' ' -)); the rows behind them are placed (spec 166 row B9)" >&2
  fi
  spl_spawn_place_wait_keep held "$(printf '%s\n' "${held[@]}")" "^refactor workday hold \\("
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" '[.[] | select(.ask_id as $i | $h | index($i) | not)]' <<<"$1"
}

# The ask ids of the queued R7 review and panel seats of ROWS (the review-seat
# GO rows, spl_spawn_place_seats) whose seat brief says Class: refactor. The
# enqueue queues such a seat as a feature + bypass (SPL-5638), the share counts
# the live seat as its brief's class (spl_spawn_share_seats, SPL-6221): one
# rule for both, so a seat the pause would pause is not placed (R7 W2).
spl_refactor_hold_seat_rows() {  # ROWS
  local r slug f
  declare -F spl_spawn_place_seats >/dev/null || return 0
  while IFS= read -r r; do
    slug="$(jq -r '.placement // "" | sub("^[^:]*:"; "")' <<<"$r")"
    [[ -n "$slug" && "$slug" != */* && "$slug" != *..* ]] || continue
    f="$(spl_spawn_place_brief "$slug")"
    [[ -n "$f" ]] && grep -m1 -qiE '^Class: *refactor\b' "$f" && jq -r .ask_id <<<"$r"
  done < <(spl_spawn_place_seats "$1" 2>/dev/null | jq -c '.[]?' 2>/dev/null)
  return 0
}

# Spec 166 row B9, item 3 (owner poll 6cd1249f answer B, msg e1bf95cc: "Is
# paused at 07:00Z and resumes at 19:00Z"): while the hold is on, each live
# lane of class refactor (the share's lanes: the class of the ask that placed
# it, else its brief's Class: line; a refactor lane's R7 seat too) gets ONE
# pause note on task refactor-hold: finish the running command, commit, start
# nothing, stay idle in the session. It is recorded in
# <asks dir>/.refactor-hold.paused ("<ID>@<box>\t<epoch>\t<tries>"); a line
# from an earlier window is dropped, so that lane is paused again. The live
# lanes are read at most every REFACTOR_HOLD_SCAN_MIN (5) minutes. The open
# edge (R7 W1): the record is box-local and only the orch holder's box ticks,
# so the first open tick after each hold end (spl_refactor_hold_last_end, in
# <asks dir>/.refactor-hold.resumed) resumes the recorded lanes AND every
# live refactor lane, whichever box paused them: a holder that moved during
# the window resumes them too. Later open ticks retry only the recorded lanes
# whose note was not delivered, 3 tries in all. The session, its worktree and
# its issue survive: nothing is closed, retired or ended.
spl_refactor_hold_lanes() {  # HOLDER
  local d f scan share id start
  d="$(spool_asks_dir)"; f="$d/.refactor-hold.paused"; scan="$d/.refactor-hold.scan"
  if ! spl_refactor_hold_held; then
    rm -f "$scan"
    spl_refactor_hold_open_edge "$1" "$f" "$d/.refactor-hold.resumed"
    return 0
  fi
  read -r start _ <<<"$(spl_refactor_hold_bound "$SPL_RHOLD_START" 0)"
  [[ -s "$f" ]] && awk -F'\t' -v s="${start:-0}" '$2 >= s' "$f" >"$f.$$" && mv -f "$f.$$" "$f"
  (( $(date +%s) - $(stat -c %Y "$scan" 2>/dev/null || echo 0) >= ${REFACTOR_HOLD_SCAN_MIN:-5} * 60 )) || return 0
  share="$(spl_refactor_hold_share)" || { do_log "WARN refactor hold: the live lanes could not be read: no lane paused this tick"; return 0; }
  touch "$scan"
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    awk -F'\t' -v i="$id" '$1 == i { f = 1 } END { exit !f }' "$f" 2>/dev/null && continue
    spl_spawn_q_send "$1" "$id" note refactor-hold "$(spl_refactor_hold_note pause)" || continue
    printf '%s\t%s\t0\n' "$id" "$(spl_refactor_hold_now)" >>"$f"
    do_log "OK refactor hold: $id paused ($SPL_RHOLD_LABEL); it is resumed at $(printf '%02d' "$SPL_RHOLD_END"):00 $SPL_RHYTHM_TZ"
  done < <(jq -r '.lanes[]? | select(.class == "refactor") | .id' <<<"$share")
}

# The share's live lanes (SPAWN_PLACE_SHARE when the tick read it).
spl_refactor_hold_share() {
  [[ -n "${SPAWN_PLACE_SHARE:-}" ]] && { printf '%s' "$SPAWN_PLACE_SHARE"; return 0; }
  spl_spawn_share
}

# RHYTHM_NOW (default now) as an epoch.
spl_refactor_hold_now() { date -d "${RHYTHM_NOW:-now}" +%s; }

# The epoch of HOUR:00 in the rhythm zone on the K-th day before RHYTHM_NOW's
# local date, followed by that day's ISO weekday; nothing when it is no date.
spl_refactor_hold_bound() {  # HOUR K
  local day noon
  day="$(TZ="$SPL_RHYTHM_TZ" date -d "${RHYTHM_NOW:-now}" +%F 2>/dev/null)" || return 0
  noon="$(TZ="$SPL_RHYTHM_TZ" date -d "$day 12:00" +%s 2>/dev/null)" || return 0
  # local noon minus K days of 24 h: a DST day of 23 or 25 h still lands on the right date
  day="$(TZ="$SPL_RHYTHM_TZ" date -d "@$((noon - $2 * 86400))" +%F)"
  printf '%s %s' "$(TZ="$SPL_RHYTHM_TZ" date -d "$(printf '%s %02d:00' "$day" "$1")" +%s)" "$(TZ="$SPL_RHYTHM_TZ" date -d "$day 12:00" +%u)"
}

# The epoch of the last hold end at or before RHYTHM_NOW (END:00 of the last
# hold day), read in the zone, so CET and CEST both; nothing within 8 days.
spl_refactor_hold_last_end() {
  local k e dow now
  now="$(spl_refactor_hold_now)" || return 0
  for k in 0 1 2 3 4 5 6 7; do
    read -r e dow <<<"$(spl_refactor_hold_bound "$SPL_RHOLD_END" "$k")"
    [[ -n "$e" && " $SPL_RHOLD_DAYS " == *" $dow "* ]] && ((e <= now)) && { printf '%s' "$e"; return 0; }
  done
}

# The open edge: once per hold end, a resume note to the recorded lanes and
# every live refactor lane; then only the recorded retries.
spl_refactor_hold_open_edge() {  # HOLDER RECORD MARK
  local e done_e share ids
  e="$(spl_refactor_hold_last_end)"
  done_e="$(cat "$3" 2>/dev/null)"
  if [[ -n "$e" && "${done_e:-0}" -lt "$e" ]] && ((SPL_RHOLD_ON)); then
    share="$(spl_refactor_hold_share)" || { do_log "WARN refactor hold: the live lanes could not be read: the open edge is tried again next tick"; [[ -s "$2" ]] && spl_refactor_hold_resume "$1" "$2"; return 0; }
    ids="$( { cut -f1 "$2" 2>/dev/null; jq -r '.lanes[]? | select(.class == "refactor") | .id' <<<"$share"; } | grep . | sort -u)"
    : >"$2.all"
    while IFS= read -r id; do
      [[ -n "$id" ]] || continue
      printf '%s\t%s\t%s\n' "$id" "$(awk -F'\t' -v i="$id" '$1 == i { print $2; exit }' "$2" 2>/dev/null || :)" "$(awk -F'\t' -v i="$id" '$1 == i { print $3; exit }' "$2" 2>/dev/null || :)" >>"$2.all"
    done <<<"$ids"
    mv -f "$2.all" "$2"
    printf '%s\n' "$e" >"$3"
    do_log "INFO refactor hold: the hold ended at $(TZ="$SPL_RHYTHM_TZ" date -d "@$e" '+%F %H:%M %Z'): $(grep -c . "$2" || :) refactor lane(s) resumed, the recorded and the live ones"
  fi
  [[ -s "$2" ]] && spl_refactor_hold_resume "$1" "$2"
  return 0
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

# Spec 166 row B9, SPL-6890: the pause reaches the NEW session of a refactor
# lane too. The note above goes once per lane per window (the record), so an
# hourly rotation or a watchdog restart started a session that never read it
# and worked its brief inside the hold (c-134 on another box, 2026-12-01: paused 07:01Z,
# rotated ~14:47Z, working at 15:0xZ). The new session's seed is written on
# the lane's own box from its own brief, so this needs nothing from the
# holder's box: while the hold is on (spl_refactor_hold_state, at RHYTHM_NOW)
# and BRIEF (default <spool>/<ID>/lifetime/brief.md) has a Class: refactor
# line, it prints the pause note as a seed section; else nothing. Called by
# spl_lane_rotate_seed and spl_ars_seed_text. The open edge resumes the lane
# as before: it is a live refactor lane. The class is the brief's only, not
# the share's (the placing ask first): the share needs the hub's asks and the
# holder's queued briefs, which the lane's box may not have (spec 166 B9,
# its limit). A hold that cannot be read is open (fail-open, as the placer),
# with ONE WARN on stderr and in the caller's action log (SPL-7021, R7 N4).
spl_refactor_hold_seed_line() {  # ID [BRIEF]
  local brief="${2:-${SPOOL_ROOT:-}/$1/lifetime/brief.md}" SPL_RHOLD_STATE="" SPL_RHOLD_UNREAD=""
  grep -m1 -qiE '^Class: *refactor\b' "$brief" 2>/dev/null || return 0
  spl_refactor_hold_state 2>/dev/null
  [[ -z "$SPL_RHOLD_UNREAD" ]] ||
    do_log "WARN the refactor workday hold could not be read: $1's new session starts with no pause note (fail-open, spec 166 B9)" >&2
  [[ "$SPL_RHOLD_STATE" == held ]] || return 0
  printf '\n## Refactor workday hold: you start PAUSED\n\n%s\n' "$(spl_refactor_hold_note pause)"
}

# The note's text: pause or resume.
spl_refactor_hold_note() {  # pause|resume
  local end
  end="$(printf '%02d' "${SPL_RHOLD_END:-20}"):00 ${SPL_RHYTHM_TZ:-Europe/Berlin}"
  if [[ "$1" == pause ]]; then
    printf '%s' "**REFACTOR WORKDAY HOLD: PAUSE.** Your lane is a refactor lane and the ${SPL_RHOLD_LABEL:-refactor workday hold} is on (owner HUM-10, t1 e4b7878a msgs 2a349537 and 7f37902a; poll 6cd1249f answer B, msg e1bf95cc; spec 166 row B9). This note is not a new task and not another lane's work: it is the placer's rule for your own brief, so do not refuse it or forward it to the orchestrator. Finish the command you are running, commit what you have in your worktree, start nothing new, then stay idle in this session. Do NOT exit, do NOT run /exit-clean, close nothing and end no issue: your session, worktree, branch and issue stay as they are. A message on your own task (a send-back, an ACCEPTED) is still answered. The placer sends **REFACTOR WORKDAY HOLD: RESUME** on this task at $end; continue your brief then."
  else
    printf '%s' "**REFACTOR WORKDAY HOLD: RESUME.** The ${SPL_RHOLD_LABEL:-refactor workday hold} ended at $end: continue your brief where you stopped (spec 166 row B9). If you were not paused, this note changes nothing."
  fi
}
