#!/bin/bash
#------------------------------------------------------------------------------
# S1's fan-out skip (SPL-8281, spec 093 6.1). One message sent to many lanes
# at once (a broadcast) is not a job a lane is stuck on: on 2026-12-16 19:22Z
# one owner-order broadcast went to 69 lanes as kind=task (one send per lane:
# the same sender, task id and body), and S1 restarted 11 lanes of one box
# for it in one wave (19:26-19:30Z, "unread 241-418 s"), most of them paused
# or waiting for a gate slot, not stuck (n=11, their rs handoffs).
#
# A fan-out copy is read from the spool envelope, never from the words of the
# body: an inbox job whose sender, name slug (msg.Filename,
# <stamp>--<from>--<slug>-<frag8>.json) and task_id are also in the inbox or
# archive of at least WD_S1_FANOUT_MIN (5) distinct agents of this box, this
# one included. A message to one lane alone, or to a few, stays a job. One
# verdict per message is cached WD_S1_FANOUT_TTL s (300) in <WD_DIR>/fanout/,
# so a wave of recipients scans the box once. No action lives here.
#------------------------------------------------------------------------------

# Functions only, no top-level code: ./run's lazy loader stubs this file.

# spl_wd_fanout_key FILE: "<from> <slug>" from a spool file name
# <stamp>--<from>--<slug>-<frag8>.json; nothing when it is not of that form
# (an .age.json, a hand-made name). A from never holds "--".
spl_wd_fanout_key() {
  local b="${1##*/}"
  [[ "$b" =~ ^[0-9]{8}T[0-9]{6}Z--([A-Za-z0-9@._]+(-[A-Za-z0-9@._]+)*)--([a-z0-9-]+)-[0-9a-f]{8}\.json$ ]] || return 0
  echo "${BASH_REMATCH[1]} ${BASH_REMATCH[3]}"
}

# spl_wd_fanout_n FILE NOW: how many distinct agents of this box hold a copy
# of FILE (same from, slug and task_id) in their inbox or archive; 0 when
# FILE has no such name or no task_id. An <id>@<box> dir counts as <id>.
spl_wd_fanout_n() {
  local file="$1" now="$2" key from slug task c="" t n
  key="$(spl_wd_fanout_key "$file")"
  [[ -n "$key" ]] || { echo 0; return 0; }
  from="${key%% *}"; slug="${key#* }"
  task="$(jq -r '.task_id // empty | tostring' "$file" 2>/dev/null || true)"
  [[ -n "$task" ]] || { echo 0; return 0; }
  if [[ -n "${WD_DIR:-}" ]]; then
    c="$WD_DIR/fanout/$(printf '%s|%s|%s' "$from" "$slug" "$task" | md5sum | cut -c1-16)"
    if read -r t n 2>/dev/null < "$c" && [[ "$t" =~ ^[0-9]+$ && "$n" =~ ^[0-9]+$ ]] &&
      (( now - t < ${WD_S1_FANOUT_TTL:-300} )); then echo "$n"; return 0; fi
  fi
  n="$(
    shopt -s nullglob
    fs=( "$SPOOL_ROOT"/*/inbox/*--"$from"--"$slug"-????????.json "$SPOOL_ROOT"/*/archive/*--"$from"--"$slug"-????????.json )
    (( ${#fs[@]} )) || { echo 0; exit 0; }
    jq -r --arg t "$task" 'select((.task_id // "" | tostring) == $t) | input_filename' "${fs[@]}" 2>/dev/null |
      awk -F/ 'NF >= 3 { a = $(NF - 2); sub(/@.*/, "", a); if (!(a in s)) { s[a] = 1; k++ } } END { print k + 0 }'
  )"
  [[ "$n" =~ ^[0-9]+$ ]] || n=0
  if [[ -n "$c" ]] && mkdir -p "${c%/*}" 2>/dev/null; then echo "$now $n" > "$c" 2>/dev/null || true; fi
  echo "$n"
}

# spl_wd_fanout ID CTX NOW: <ctx>/fanout, one "<file> <n>" line per job of
# the gathered <ctx>/inbox that waits past WD_JOB_WAIT (120) and is a fan-out
# copy (n >= WD_S1_FANOUT_MIN); S1 counts none of them as a job. Only a job
# that already waits is looked at, so a quiet inbox scans nothing.
# WD_S1_FANOUT_MIN=0 turns the skip off.
spl_wd_fanout() {
  local id="$1" ctx="$2" now="$3" t f k n min="${WD_S1_FANOUT_MIN:-5}"
  : > "$ctx/fanout"
  [[ "$min" =~ ^[0-9]+$ ]] && (( min >= 2 )) || return 0
  [[ -s "$ctx/inbox" ]] || return 0
  while read -r t f k _; do
    [[ "$t" =~ ^[0-9]+$ ]] && (( now - t > ${WD_JOB_WAIT:-120} )) || continue
    [[ "|${SPOOL_NOTE_KINDS:-note}|" == *"|$k|"* ]] && continue
    n="$(spl_wd_fanout_n "$SPOOL_ROOT/$id/inbox/$f" "$now")"
    (( n >= min )) && echo "$f $n" >> "$ctx/fanout"
  done < "$ctx/inbox"
  return 0
}
