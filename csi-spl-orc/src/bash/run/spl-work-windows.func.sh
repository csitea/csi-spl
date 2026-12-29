#!/bin/bash
#------------------------------------------------------------------------------
# @description do_spl_work_windows - per class of work, whether it may RUN now
# @description and its next edge (spec 166 row B10, SPL-7147; owner HUM-10, t1
# @description b15f4059: "configure which type of work activities , when does
# @description it run", "add this new rule fo rthe perf round as well", "the bug
# @description fixes must run constantly"). The table is cnf
# @description env.rhythm.work_windows: one entry per class (a brief's Class:
# @description value, or perf: a brief with a `# ` heading that says "perf round"
# @description and whose class is not bug) holding the HOLD window of that
# @description class: enabled (default true), days (ISO, 1 = Monday .. 7 =
# @description Sunday, default 1-5), start and end (hours, default 8 and 20),
# @description read in env.rhythm.timezone with TZ=<zone> date (CET in winter,
# @description CEST in summer). A class with no entry is always open; bug can
# @description never be held (a cnf that holds it is refused). Default table:
# @description refactor and perf held Mon-Fri 08-20, bug never. A held class:
# @description its queued rows stay queued in place (the placer,
# @description spl_spawn_place_work_window_hold), and its running lanes are
# @description closed at the hold start and restored at the open edge
# @description (do_spl_work_window_lanes, on each lane's own box). Prints one
# @description line per class: class, held|open, the window, the next edge
# @description (local and UTC); WORK_CLASS=<class> prints only held or open.
# @param RHYTHM_NOW (optional) - the moment to judge, any `date -d` form (2026-12-01T07:00Z); default now
# @param RHYTHM_CNF (optional) - as do_spl_rhythm_phase: env.rhythm.timezone and env.rhythm.work_windows
# @param WORK_CLASS (optional) - one class (refactor, perf, bug, feature, ...): print only held or open
# @example ./run -a do_spl_work_windows
# @example RHYTHM_NOW=2026-12-01T07:00Z WORK_CLASS=perf ./run -a do_spl_work_windows
#------------------------------------------------------------------------------
# Test seam: WORK_WINDOW_FORCE ("held" holds every class with a window,
# "open" holds none) sets the placer's verdict, so a placer test run at the
# wall clock does not depend on the hour.
do_spl_work_windows() {
  local now c
  spl_ww_conf || return 1
  now="$(spl_ww_now)" || return 1
  if [[ -n "${WORK_CLASS:-}" ]]; then
    [[ "$WORK_CLASS" =~ ^[a-z][a-z0-9_-]*$ ]] || { do_log "FATAL WORK_CLASS must be a class name like refactor, got: '$WORK_CLASS'"; return 1; }
    if spl_ww_in "$WORK_CLASS" "$now"; then echo held; else echo open; fi
    return 0
  fi
  printf 'class\tstate\twindow\tnext edge\n'
  for c in $SPL_WW_CLASSES; do spl_ww_row "$c" "$now"; done
  printf '%s\t%s\t%s\t%s\n' "(any other)" open "no window: always open" -
}

# One line of the read action: CLASS STATE WINDOW NEXT.
spl_ww_row() {  # CLASS NOW
  local st=open e nx=-
  spl_ww_in "$1" "$2" && st=held
  e="$(spl_ww_next_edge "$1" "$2")"
  [[ -n "$e" ]] && nx="$([[ "$st" == held ]] && echo opens || echo held) $(spl_ww_when "$e")"
  printf '%s\t%s\t%s\t%s\n' "$1" "$st" "$(spl_ww_window "$1")" "$nx"
}

# RHYTHM_NOW (default now) as an epoch; one FATAL when it is no date.
spl_ww_now() {
  date -d "${RHYTHM_NOW:-now}" +%s 2>/dev/null && return 0
  do_log "FATAL RHYTHM_NOW is not a date: '${RHYTHM_NOW:-}'"; return 1
}

# EPOCH as "Tue 20:00 CET (19:00Z)", in the rhythm zone.
spl_ww_when() { printf '%s (%s)' "$(TZ="$SPL_RHYTHM_TZ" date -d "@$1" '+%a %F %H:%M %Z')" "$(date -u -d "@$1" +%H:%MZ)"; }

# The table from cnf env.rhythm.work_windows into SPL_WW_CLASSES (the
# classes in cnf order) and SPL_WW_ON / _START / _END / _DAYS (by class).
# No work_windows key (or no cnf): the default table. A wrong value, or a bug
# entry that holds, is refused (return 1), as the cnf model refuses it.
spl_ww_conf() {
  local cnf k on st en ty dy rows
  # sourced here, not at the top, so ./run does not read it eager (run-eager-files.tst.sh)
  declare -F spl_rhythm_conf >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-rhythm-phase.func.sh"
  spl_rhythm_conf || return 1
  cnf="$SPL_RHYTHM_CNF"
  declare -gA SPL_WW_ON=() SPL_WW_START=() SPL_WW_END=() SPL_WW_DAYS=()
  SPL_WW_CLASSES=""
  rows=""
  [[ -n "$cnf" ]] && [[ "$(yq -r '.env.rhythm.work_windows | type' "$cnf" 2>/dev/null)" == '!!map' ]] &&
    rows="$(yq -r '.env.rhythm.work_windows | to_entries[] | [.key, (.value.enabled | tostring), (.value.start // "" | tostring),
      (.value.end // "" | tostring), (.value.days | type), ((.value.days // []) | join(" "))] | join("|")' "$cnf" 2>/dev/null)" ||
    rows=$'refactor|true|8|20|!!seq|1 2 3 4 5\nperf|true|8|20|!!seq|1 2 3 4 5\nbug|false|||!!null|'
  while IFS='|' read -r k on st en ty dy; do
    [[ -n "$k" ]] || continue
    spl_ww_conf_one "$k" "$on" "$st" "$en" "$ty" "$dy" || return 1
  done <<<"$rows"
  return 0
}

# One class entry checked and stored: KEY ENABLED START END DAYS_TYPE DAYS.
spl_ww_conf_one() {
  local k="$1" on="$2" st="${3:-8}" en="${4:-20}" dy="$6" d p="cnf env.rhythm.work_windows.$1"
  [[ "$k" =~ ^[a-z][a-z0-9_-]*$ ]] || { do_log "FATAL cnf env.rhythm.work_windows: a class is a lower-case name, got: '$k'"; return 1; }
  case "$on" in true | null | "") on=1 ;; false) on=0 ;;
    *) do_log "FATAL $p.enabled must be true or false, got: '$on'"; return 1 ;; esac
  [[ "$k" == bug && "$on" == 1 ]] &&
    { do_log "FATAL $p holds bug fixes: they run at any hour (owner HUM-10, t1 b15f4059: \"the bug fixes must run constantly\"); set enabled: false"; return 1; }
  [[ "$5" == '!!seq' ]] || dy="1 2 3 4 5"
  [[ -n "$dy" ]] || { do_log "FATAL $p.days must name at least one ISO day 1..7"; return 1; }
  for d in $dy; do [[ "$d" =~ ^[1-7]$ ]] || { do_log "FATAL $p.days must be ISO days 1..7, got: '$dy'"; return 1; }; done
  [[ "$st" =~ ^[0-9]{1,2}$ && "$en" =~ ^[0-9]{1,2}$ ]] && ((10#$st < 10#$en && 10#$en <= 23)) ||
    { do_log "FATAL $p start and end must be hours 0..23, start before end, got: '$st' '$en'"; return 1; }
  SPL_WW_CLASSES+="${SPL_WW_CLASSES:+ }$k"
  SPL_WW_ON[$k]="$on" SPL_WW_START[$k]=$((10#$st)) SPL_WW_END[$k]=$((10#$en)) SPL_WW_DAYS[$k]="$dy"
}

# CLASS's window in words: "08-20 Mon-Fri Europe/Berlin", "never held" or
# "no window: always open".
spl_ww_window() {  # CLASS
  [[ -n "${SPL_WW_ON[$1]+x}" ]] || { echo "no window: always open"; return 0; }
  ((SPL_WW_ON[$1])) || { echo "never held"; return 0; }
  printf '%02d-%02d %s %s' "${SPL_WW_START[$1]}" "${SPL_WW_END[$1]}" "$(spl_ww_days "${SPL_WW_DAYS[$1]}")" "$SPL_RHYTHM_TZ"
}

# "work window <class> (<window>)": the label of the WAIT line and the logs.
spl_ww_label() { printf 'work window %s (%s)' "$1" "$(spl_ww_window "$1")"; }

# The ISO DAYS as names: a run of 3 or more as Mon-Fri, else Mon,Wed.
spl_ww_days() {  # DAYS
  local dn=(x Mon Tue Wed Thu Fri Sat Sun) s
  s="$(tr ' ' '\n' <<<"$1" | grep . | sort -nu | tr '\n' ' ')"
  read -ra s <<<"$s"
  if (( ${#s[@]} >= 3 && s[-1] - s[0] == ${#s[@]} - 1 )); then printf '%s-%s' "${dn[s[0]]}" "${dn[s[-1]]}"; return 0; fi
  local o="" d; for d in "${s[@]}"; do o+="${o:+,}${dn[d]}"; done; printf '%s' "$o"
}

# 0 = CLASS is held at NOW (an epoch), 1 = open (no window, never held, or
# outside it). Needs spl_ww_conf first.
spl_ww_in() {  # CLASS NOW
  local dow hour k="$1"
  [[ -n "${SPL_WW_ON[$k]+x}" ]] && ((SPL_WW_ON[$k])) || return 1
  read -r dow hour < <(TZ="$SPL_RHYTHM_TZ" date -d "@$2" '+%u %H')
  [[ " ${SPL_WW_DAYS[$k]} " == *" $dow "* ]] || return 1
  hour=$((10#$hour))
  ((hour >= SPL_WW_START[$k] && hour < SPL_WW_END[$k]))
}

# The epoch of HOUR:00 in the rhythm zone K days after NOW's local date (K
# may be negative), then that day's ISO weekday. Local noon plus K days of
# 24 h lands on the right date across a DST day of 23 or 25 h.
spl_ww_bound() {  # NOW HOUR K
  local day noon
  day="$(TZ="$SPL_RHYTHM_TZ" date -d "@$1" +%F)"
  noon="$(TZ="$SPL_RHYTHM_TZ" date -d "$day 12:00" +%s)"
  day="$(TZ="$SPL_RHYTHM_TZ" date -d "@$((noon + $3 * 86400))" +%F)"
  printf '%s %s' "$(TZ="$SPL_RHYTHM_TZ" date -d "$(printf '%s %02d:00' "$day" "$2")" +%s)" "$(TZ="$SPL_RHYTHM_TZ" date -d "$day 12:00" +%u)"
}

# The next edge of CLASS after NOW (an epoch): the end of the hold it is in,
# else the start of the next hold; nothing for a class that is never held.
spl_ww_next_edge() {  # CLASS NOW
  local k="$1" hour e dow i
  [[ -n "${SPL_WW_ON[$k]+x}" ]] && ((SPL_WW_ON[$k])) || return 0
  if spl_ww_in "$k" "$2"; then hour="${SPL_WW_END[$k]}"; else hour="${SPL_WW_START[$k]}"; fi
  for i in 0 1 2 3 4 5 6 7 8; do
    read -r e dow <<<"$(spl_ww_bound "$2" "$hour" "$i")"
    [[ " ${SPL_WW_DAYS[$k]} " == *" $dow "* ]] && ((e > $2)) && { printf '%s' "$e"; return 0; }
  done
  return 0
}

# The class of work of a brief: PRIMARY when given, else its first `Class:`
# line, else FALLBACK; then perf when that is not bug and a `# ` heading of
# the brief says "perf round" (every seat of a perf round: planner, panel,
# row, R7 review; a resume brief nests the old brief under a second `# `
# heading, measured 2026-12-03 on a-648's; owner b15f4059: "add this new rule
# fo rthe perf round as well"); bug stays bug ("the bug fixes must not be in
# this rule").
spl_ww_class() {  # BRIEF PRIMARY FALLBACK
  spl_ww_class_r "$@"
  printf '%s\n' "$REPLY"
}

# REPLY = spl_ww_class's class. Builtins only, one read of BRIEF (SPL-7555):
# the work-window hold runs it per queued row; before, a grep | sed | tr and a
# grep | grep each. The Class: line is matched as grep -i matched it, its word
# cut as the sed cut it (a line it does not cut stays whole) and lowercased as
# tr 'A-Z' 'a-z' did.
spl_ww_class_r() {  # BRIEF PRIMARY FALLBACK
  local c="$2" l cl="" perf="" nc=0
  if [[ -f "$1" && -r "$1" ]]; then
    shopt -q nocasematch && nc=1
    shopt -s nocasematch
    while IFS= read -r l || [[ -n "$l" ]]; do
      [[ -z "$cl" && "$l" =~ ^Class:\ *[a-z] ]] && cl="$l"
      [[ "$l" == '# '* && "$l" =~ perf[-\ ]round ]] && perf=1
    done <"$1"
    (( nc )) || shopt -u nocasematch
    [[ ! "$cl" =~ ^[Cc]lass:\ *([A-Za-z][A-Za-z0-9_-]*) ]] || cl="${BASH_REMATCH[1]}"
    # tr 'A-Z' 'a-z' lowered ASCII only; ${,,} follows the locale
    if [[ "$cl" == *[![:ascii:]]* ]]; then cl="$(tr 'A-Z' 'a-z' <<<"$cl")"; else cl="${cl,,}"; fi
  fi
  [[ -n "$c" ]] || c="$cl"
  [[ -n "$c" ]] || c="$3"
  if [[ "$c" == bug ]]; then REPLY=bug
  elif [[ -n "$perf" ]]; then REPLY=perf
  else REPLY="$c"; fi
}

# A blocker (SPL-7709; owner HUM-10, csitea 50e26cfe, msg 6ab8dfbf: "The
# rule should be for non-blockers only", msg ae03e77c: "it gets
# prioritized"): BRIEF's `Blocker: <why>` header line, bare or bold, in the
# lines before the first "## " heading. REPLY = <why> trimmed of blanks and markdown
# marks ("" for an empty line); rc 1 and REPLY "" when there is no such line.
# A blocker lane is never closed or held by a work window and its queued row
# places ahead of the bands; do_spl_brief_header_check refuses an empty one.
spl_ww_blocker_r() {  # BRIEF
  local l rx='^[-*_ >]*Blocker[*_ ]*:[*_`[:blank:]]*(.*)$' tr='^(.*[^*_`[:blank:]])[*_`[:blank:]]*$'
  REPLY=""
  [[ -f "$1" && -r "$1" ]] || return 1
  while IFS= read -r l || [[ -n "$l" ]]; do
    [[ "$l" == '## '* ]] && return 1
    [[ "$l" =~ $rx ]] || continue
    l="${BASH_REMATCH[1]}"
    [[ "$l" =~ $tr ]] && REPLY="${BASH_REMATCH[1]}"
    return 0
  done <"$1"
  return 1
}

# 0 when BRIEF marks a blocker with a reason (spl_ww_blocker_r), REPLY = it.
spl_ww_blocker() {  # BRIEF
  spl_ww_blocker_r "$1" && [[ -n "$REPLY" ]]
}

# SPL_WW_HELD = " <class> ... " held at RHYTHM_NOW, read once per tick
# (SPL_WW_NOW its epoch). A table that cannot be read holds nothing, ONE
# WARN: rows are placed as before rather than held forever by a typo
# (SPL_WW_UNREAD=1).
spl_ww_state() {
  local c
  SPL_WW_HELD=" " SPL_WW_UNREAD=""
  spl_ww_conf >&2 && SPL_WW_NOW="$(spl_ww_now 2>&1)" ||
    { SPL_WW_UNREAD=1; do_log "WARN the work windows (cnf env.rhythm.work_windows) could not be read: no class is held this tick" >&2; return 0; }
  for c in $SPL_WW_CLASSES; do
    case "${WORK_WINDOW_FORCE:-}" in
      held) ((SPL_WW_ON[$c])) && SPL_WW_HELD+="$c " ;;
      open) ;;
      *) spl_ww_in "$c" "$SPL_WW_NOW" && SPL_WW_HELD+="$c " ;;
    esac
  done
  return 0
}

# 0 when CLASS is held this tick (SPL_WW_HELD, read when unset).
spl_ww_held() {  # CLASS
  [[ -n "${SPL_WW_HELD:-}" ]] || spl_ww_state
  [[ "$SPL_WW_HELD" == *" $1 "* ]]
}

# The WAIT text of a row of held CLASS: its label and when it is placed.
spl_ww_wait_text() {  # CLASS
  local e
  e="$(spl_ww_next_edge "$1" "$SPL_WW_NOW")"
  printf '%s: placed from %s' "$(spl_ww_label "$1")" "$([[ -n "$e" ]] && spl_ww_when "$e" || echo "the window's end")"
}

# The one verdict of a queued ask row against the work windows: 0 = held now,
# REPLY = its class; 1 = its class is open (REPLY = the class); 2 = its class
# is held but its brief marks a blocker (REPLY = why, SPL_WW_ROW_CLASS = the
# class). SEAT 1 = an R7 review or panel seat: its brief's Class: line comes
# first. The placer's hold (spl_spawn_place_work_window_hold) and the PRIO-01
# rule (spl_spawn_q_p1_stuck, SPL-9271) both ask it, so they never disagree.
# A row with no brief here is judged on its own class, by both.
spl_ww_row_held_r() {  # CLASS SLUG [SEAT]
  local f=""
  [[ -n "$2" && "$2" != */* && "$2" != *..* ]] && { spl_spawn_place_brief_r "$2"; f="$REPLY"; }
  if [[ "${3:-0}" == 1 ]]; then spl_ww_class_r "$f" "" "$1"; else spl_ww_class_r "$f" "$1" ""; fi
  SPL_WW_ROW_CLASS="$REPLY"
  spl_ww_held "$SPL_WW_ROW_CLASS" || return 1
  spl_ww_blocker "$f" && return 2
  REPLY="$SPL_WW_ROW_CLASS"
  return 0
}

# 0 = ROW (an ask), queued, is held by its work window now; REPLY = its label
# and open edge (spl_ww_wait_text). Read from the window itself, so the first
# tick of a hold and the first tick after it are right (SPL-9271).
spl_ww_ask_held_r() {  # ROW
  local cls slug seat=0
  REPLY=""
  [[ -n "${SPL_WW_HELD:-}" ]] || spl_ww_state
  [[ -n "${SPL_WW_HELD// /}" ]] || return 1
  IFS=$'\x1f' read -r cls slug < <(jq -r '[(.class // ""), (.placement // "" | sub("^[^:]*:"; ""))] | join("\u001f")' <<<"$1" 2>/dev/null)
  [[ -z "$(spl_ww_seat_ids "[$1]")" ]] || seat=1
  spl_ww_row_held_r "$cls" "$slug" "$seat" || { REPLY=""; return 1; }
  REPLY="$(spl_ww_wait_text "$REPLY")"
}

# 2g. Spec 166 rows B9 and B10: every queued row whose class is held now
# HOLDS: it stays queued at its place, out of this tick's line, never
# declined or dead-lettered, so the rows behind it are placed; its
# .place.wait line (the queue view's WAIT) names the window and the open
# edge, and ONE log line a tick per held class says why. A row's class is
# the row's own (its ask), else its brief's Class: line; an R7 review or
# panel seat (queued as feature + bypass, SPL-5638) takes its seat brief's
# Class: line first, as the share counts it (SPL-6221); perf from the brief's
# heading (spl_ww_class). A row whose brief says `Blocker: <why>`
# (spl_ww_blocker, SPL-7709) is never held: one "OPEN blocker" line. Outside
# the window the lines go and the rows are placed in queue order. A held
# priority-1 row's line ends "does not hold the queue" (spl_spawn_place_p1_note,
# SPL-9271). Prints ROWS minus the held ones.
spl_spawn_place_work_window_hold() {  # MARKED ROWS
  local id cls slug prio c seat rc seats held=()
  local -A cnt=() ids=()
  [[ -n "${SPL_WW_HELD:-}" ]] || spl_ww_state
  if [[ -n "${SPL_WW_HELD// /}" ]]; then
    seats=" $(spl_ww_seat_ids "$1" | tr '\n' ' ') "
    while IFS=$'\x1f' read -r id cls slug prio; do  # not a tab: IFS whitespace folds an empty class
      [[ -n "$id" ]] || continue
      seat=0; [[ "$seats" == *" $id "* ]] && seat=1
      rc=0; spl_ww_row_held_r "$cls" "$slug" "$seat" || rc=$?
      (( rc != 1 )) || continue
      c="$SPL_WW_ROW_CLASS"
      if (( rc == 2 )); then
        do_log "INFO OPEN blocker: ask ${id:0:8} ($c) is not held by the $(spl_ww_label "$c"): its brief says Blocker: ${REPLY:0:120} (SPL-7709)" >&2
        continue
      fi
      held+=("$id"); cnt[$c]=$(( ${cnt[$c]:-0} + 1 )); ids[$c]+="${ids[$c]:+ }${id:0:8}"
      spl_spawn_place_wait "$id" "$(spl_ww_wait_text "$c")$(spl_spawn_place_p1_note "$prio")"
    done < <(jq -r '.[] | select(.state == "queued") | [.ask_id, (.class // ""), (.placement // "" | sub("^[^:]*:"; "")), (.priority // 3 | tostring)] | join("\u001f")' <<<"$1")
    for c in "${!cnt[@]}"; do
      do_log "INFO hold reason=$(spl_ww_label "$c"): ${cnt[$c]} $c row(s) stay queued in place; the rows behind them are placed (spec 166 row B10; held: ${ids[$c]})" >&2
    done
  fi
  spl_spawn_place_wait_keep held "$(printf '%s\n' "${held[@]}")" "^(work window |refactor workday hold \\()"
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" '[.[] | select(.ask_id as $i | $h | index($i) | not)]' <<<"$1"
}

# The ask ids of the queued R7 review and panel seat rows of ROWS (the
# review-seat GO rows, spl_spawn_place_seats); nothing without the placer.
spl_ww_seat_ids() {  # ROWS
  declare -F spl_spawn_place_seats >/dev/null || return 0
  spl_spawn_place_seats "$1" 2>/dev/null | jq -r '.[]?.ask_id // empty' 2>/dev/null
  return 0
}

# A lane held by its work window: "<label> since <UTC>, restored at <edge>"
# while <spool>/<ID>/lifetime/work-window-held exists (written by
# do_spl_work_window_lanes when it closed the lane); 1 otherwise. The one
# check of the hourly rotation and of the watchdog (spl_wd_skip: its
# situations, its takeover and the restart gate), so a closed lane gets no
# new session inside its window.
spl_work_window_lane_why() {  # ID [ROOT]
  local f="${2:-${SPOOL_ROOT:-/var/spool-hub}}/$1/lifetime/work-window-held" lab at op
  [[ -f "$f" ]] || return 1
  lab="$(spl_ww_rec "$f" label)"; at="$(spl_ww_rec "$f" held_at)"; op="$(spl_ww_rec "$f" opens_at)"
  printf 'held by its %s since %s, restored at %s (do_spl_work_window_lanes)\n' "${lab:-work window}" \
    "$(date -u -d "@${at:-0}" +%FT%H:%MZ 2>/dev/null)" "$( [[ "$op" =~ ^[0-9]+$ ]] && date -u -d "@$op" +%FT%H:%MZ || echo 'its open edge')"
}

# The first KEY=value of a held record FILE: its value.
spl_ww_rec() { sed -n "/^$2=/{s///p;q;}" "$1" 2>/dev/null; }

# Spec 166 rows B9 and B10: a backstop in a new session's seed. A lane of a
# held class is closed at the hold start and gets no new session inside it
# (spl_work_window_lane_why), but a session started all the same (a start by
# hand, a lane placed before the window opened that its box has not closed
# yet) learns it at once: while its class is held (from BRIEF, default
# <spool>/<ID>/lifetime/brief.md) it prints a section saying so; else
# nothing. Called by spl_lane_rotate_seed and spl_ars_seed_text. A table that
# cannot be read is open (fail-open, as the placer) with ONE WARN on stderr.
spl_work_window_seed_line() {  # ID [BRIEF]
  local brief="${2:-${SPOOL_ROOT:-}/$1/lifetime/brief.md}" c SPL_WW_HELD="" SPL_WW_UNREAD="" SPL_WW_NOW=""
  [[ -f "$brief" ]] || return 0
  c="$(spl_ww_class "$brief" "" "")"
  [[ -n "$c" && "$c" != bug ]] || return 0
  ! spl_ww_blocker "$brief" || return 0
  spl_ww_state 2>/dev/null
  [[ -z "$SPL_WW_UNREAD" ]] ||
    do_log "WARN the work windows could not be read: $1's new session starts with no hold note (fail-open, spec 166 B10)" >&2
  spl_ww_held "$c" || return 0
  printf '\n## Work window: your class is held now\n\n%s\n' "$(spl_ww_note "$c")"
}

# The seed note of a lane of held CLASS.
spl_ww_note() {  # CLASS
  printf '%s' "**WORK WINDOW: HELD.** Your lane's class ($1) is held by the $(spl_ww_label "$1") (spec 166 row B10; owner HUM-10, t1 b15f4059, poll 4f78f5f4 answer A). This is the placer's rule for your own brief, not a new task: do not refuse it or forward it. Finish the command you are running, commit what you have in your worktree, start nothing new and stay idle. Do NOT run /exit-clean and end no issue: your box closes this session (do_spl_work_window_lanes, handoff written, worktree and branch kept) and restores it from its handoff at $(e="$(spl_ww_next_edge "$1" "$SPL_WW_NOW")"; [[ -n "$e" ]] && spl_ww_when "$e" || echo "the window's end"). A message on your own task (a send-back, an ACCEPTED) is still answered."
}
