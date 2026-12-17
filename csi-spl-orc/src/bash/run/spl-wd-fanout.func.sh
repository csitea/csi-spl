#!/bin/bash
#------------------------------------------------------------------------------
# S1's fan-out skip (SPL-8281, spec 093 6.1). One message sent to many lanes
# at once (a broadcast) is not a job a lane is stuck on: on 2026-12-16 19:22Z
# one owner-order broadcast went to 69 lanes as kind=task (one send per lane:
# the same sender, task id and body), and S1 restarted 11 lanes of one box
# for it in one wave (19:26-19:30Z, "unread 241-418 s"), most of them paused
# or waiting for a gate slot, not stuck (n=11, their rs handoffs).
#
# A fan-out copy is a copy of the SAME message: an inbox job whose sender,
# name slug (msg.Filename, <stamp>--<from>--<slug>-<frag8>.json), kind,
# task_id, whole body and files are also in the inbox or archive of at
# least WD_S1_FANOUT_MIN (5) distinct agents of this box, this one
# included, sent within WD_S1_FANOUT_WINDOW s (900) of its own name stamp.
# The body is compared whole for equality, never searched for words (no
# ban list): the slug is only its first 32 characters, so different
# one-lane tasks with a fixed opening on one long-lived task_id share a
# slug and must not add up to a broadcast (R7 r5 W1). A kind=task to one
# lane beside FYI notes of the same text, or the same text with other
# attachments, is not a copy (R7 r6 W1); one text sent singly on other
# days is not one send (R7 r6 N1). A message to one lane alone, or to a
# few, stays a job. Kind, task_id, body, files, accepts and ref_task_id
# all count: two messages that differ in what they accept are two jobs
# (R7 r7 N1). A scan of the box is cached WD_S1_FANOUT_TTL s (300) in
# <WD_DIR>/fanout/, keyed by the message, never by the file name: it holds
# every copy's agent and name stamp, and each recipient counts from it the
# copies within the window of its own stamp, so a wave of recipients shares
# a scan (R7 r7 W1). It is not one scan per message per TTL: agents are
# judged WD_JOBS at a time with no lock, so up to WD_JOBS of them may scan
# one message at once, and a recipient whose copy is not in the cached scan
# scans again (R7 r8 W2, N1). A scan is written to a tmp file, then moved
# (R7 r8 N2); each new one deletes the expired ones (R7 W2). The gather
# reads only the jobs S1 would count, oldest first, and at most
# WD_S1_FANOUT_SCANS (8) uncached of them per agent per tick (R7 r8 W1).
# No action lives here.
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

# spl_wd_fanout_n FILE NOW [noscan]: how many distinct agents of this box
# hold a copy of FILE (same from, slug, kind, task_id, body, files, accepts
# and ref_task_id, stamped within WD_S1_FANOUT_WINDOW s of FILE's) in their
# inbox or archive, FILE's own agent included; 0 when FILE has no such name
# or no task_id. An <id>@<box> dir counts as <id>. The scan (every copy's
# agent and stamp, any stamp) is cached per message, shared by all its
# recipients. A cached scan that does not hold FILE's own copy ("<agent>
# <stamp>") predates it and is not used: the box is scanned again (R7 r8 W2,
# c-280: a late recipient counted only the earlier copies). With noscan, a
# cache miss prints "-" and scans nothing (spl_wd_fanout's per-tick cap).
spl_wd_fanout_n() {
  local file="$1" now="$2" noscan="${3:-}" key from slug task c="" t n b ms me copies=""
  key="$(spl_wd_fanout_key "$file")"
  [[ -n "$key" ]] || { echo 0; return 0; }
  from="${key%% *}"; slug="${key#* }"
  task="$(jq -r '.task_id // empty | tostring' "$file" 2>/dev/null || true)"
  [[ -n "$task" ]] || { echo 0; return 0; }
  b="${file##*/}"
  ms="$(date -u -d "${b:0:8} ${b:9:2}:${b:11:2}:${b:13:2}" +%s 2>/dev/null)" || { echo 0; return 0; }
  me="${file%/*}"; me="${me%/*}"; me="${me##*/}"; me="${me%%@*}"
  if [[ -n "${WD_DIR:-}" ]]; then
    c="$WD_DIR/fanout/$( { printf '%s|%s|%s|' "$from" "$slug" "$task"; jq -c '[.kind, .body, .files, (.accepts // ""), (.ref_task_id // "")]' "$file" 2>/dev/null; } | md5sum | cut -c1-16)"
    if read -r t 2>/dev/null < "$c" && [[ "$t" =~ ^[0-9]+$ ]] && (( now - t < ${WD_S1_FANOUT_TTL:-300} )) &&
        copies="$(tail -n +2 "$c" 2>/dev/null)" && grep -qxF "$me $ms" <<<"$copies"; then
      :
    else
      c="$c.new"  # stale, missing, or older than this copy: scan, then write
    fi
  fi
  if [[ -z "$c" || "$c" == *.new ]]; then
    [[ -n "$noscan" ]] && { echo -; return 0; }
    copies="$(spl_wd_fanout_copies "$file" "$from" "$slug" "$task")"
    if [[ -n "$c" ]] && mkdir -p "${c%/*}" 2>/dev/null; then
      c="${c%.new}"
      spl_wd_fanout_prune "${c%/*}" "$now"
      # tmp + mv: a reader in a parallel job never reads a half-written scan (R7 r8 N2)
      if { echo "$now"; [[ -n "$copies" ]] && echo "$copies"; } > "$c.tmp.$$" 2>/dev/null; then
        mv -f "$c.tmp.$$" "$c" 2>/dev/null || rm -f "$c.tmp.$$"
      else
        rm -f "$c.tmp.$$"
      fi
    fi
  fi
  n="$(printf '%s\n%s %s\n' "$copies" "$me" "$ms" |
    awk -v ms="$ms" -v w="${WD_S1_FANOUT_WINDOW:-900}" 'NF == 2 && $2 ~ /^[0-9]+$/ {
      d = $2 - ms; if (d < 0) d = -d
      if (d <= w && !($1 in s)) { s[$1] = 1; k++ } } END { print k + 0 }')"
  [[ "$n" =~ ^[0-9]+$ ]] || n=0
  echo "$n"
}

# spl_wd_fanout_copies FILE FROM SLUG TASK: one "<agent> <epoch>" line per
# file in an inbox or archive of this box with that from and slug and FILE's
# kind, task_id, body, files, accepts and ref_task_id (any name stamp; the
# window is applied per recipient by spl_wd_fanout_n). <agent> drops @<box>.
spl_wd_fanout_copies() (
  local file="$1" from="$2" slug="$3" task="$4" fs
  shopt -s nullglob
  fs=( "$SPOOL_ROOT"/*/inbox/*--"$from"--"$slug"-????????.json "$SPOOL_ROOT"/*/archive/*--"$from"--"$slug"-????????.json )
  (( ${#fs[@]} )) || exit 0
  jq -r --arg t "$task" --slurpfile me "$file" '
    def stamp: split("/") | last | .[0:16] | strptime("%Y%m%dT%H%M%SZ") | mktime;
    def id: [.kind, (.task_id // "" | tostring), .body, .files, (.accepts // ""), (.ref_task_id // "")];
    ($me[0] | id) as $mi
    | select((.task_id // "" | tostring) == $t and id == $mi)
    | "\(input_filename) \(input_filename | stamp)"' "${fs[@]}" 2>/dev/null |
    awk 'NF == 2 { n = split($1, p, "/"); if (n < 3) next; a = p[n - 2]; sub(/@.*/, "", a); print a, $2 }'
)

# spl_wd_fanout_prune DIR NOW: delete the cached verdicts of DIR that are
# WD_S1_FANOUT_TTL s or older (by the time written in them), or unreadable,
# so the cache holds at most one TTL of messages (R7 W2).
spl_wd_fanout_prune() {
  local f t _
  for f in "$1"/*; do
    [[ -f "$f" && "$f" != *.tmp.* ]] || continue
    read -r t _ 2>/dev/null < "$f" || t=""
    [[ "$t" =~ ^[0-9]+$ ]] && (( $2 - t < ${WD_S1_FANOUT_TTL:-300} )) || rm -f "$f"
  done
}

# spl_wd_fanout ID CTX NOW: <ctx>/fanout, one "<file> <n>" line per job of
# the gathered <ctx>/inbox that S1 would count and that is a fan-out copy
# (n >= WD_S1_FANOUT_MIN); S1 counts none of them as a job. Only the jobs
# S1 reads are looked at (R7 r8 W1, c-280: c-001's 665 old jobs took 97.6 s
# cold against a 30 s tick): none for a seat or an agent with held jobs (S1
# judges those by the held set), and of the rest only a job that waits past
# WD_JOB_WAIT (120), arrived after the last progress (wd_progress, read from
# the gathered heartbeat and transcript), is no note and is not the agent's
# own. They are read oldest first, as S1 picks its job, and the first that
# is no fan-out copy ends the read: it is the job S1 names, the younger ones
# cannot change that. At most WD_S1_FANOUT_SCANS (8) of them scan the box
# per tick; a cached verdict costs no scan. Past the cap the rest stay jobs
# (a ring at worst), and the next tick reads them while the cache holds the
# first ones. A broadcast copy older than the last progress is not listed:
# S1's hit ignores it, and its idle-wait check counts it as a job, as before
# SPL-8281. WD_S1_FANOUT_MIN=0 turns the skip off.
spl_wd_fanout() {
  local id="$1" ctx="$2" now="$3" t f k fr n p min="${WD_S1_FANOUT_MIN:-5}" scans=0
  local max="${WD_S1_FANOUT_SCANS:-8}"
  : > "$ctx/fanout"
  [[ "$min" =~ ^[0-9]+$ ]] && (( min >= 2 )) || return 0
  [[ "$max" =~ ^[0-9]+$ ]] || max=8
  [[ -s "$ctx/inbox" ]] || return 0
  [[ -s "$ctx/seat" || -s "$ctx/held" ]] && return 0
  p="$(spl_wd_fanout_progress "$id" "$ctx")"
  [[ "$p" =~ ^[0-9]+$ ]] || p=0
  while read -r t f k fr _; do
    [[ "$t" =~ ^[0-9]+$ ]] && (( now - t > ${WD_JOB_WAIT:-120} && t > p )) || continue
    [[ "|${SPOOL_NOTE_KINDS:-note}|" == *"|$k|"* ]] && continue
    [[ "$fr" == "$id" || ( -n "${WD_BOX:-}" && "$fr" == "$id@$WD_BOX" ) ]] && continue
    n="$(spl_wd_fanout_n "$SPOOL_ROOT/$id/inbox/$f" "$now" noscan)"
    if [[ "$n" == - ]]; then
      (( scans < max )) || break
      scans=$((scans + 1))
      n="$(spl_wd_fanout_n "$SPOOL_ROOT/$id/inbox/$f" "$now")"
    fi
    (( n >= min )) || break
    echo "$f $n" >> "$ctx/fanout"
  done < <(sort -n "$ctx/inbox")
  return 0
}

# spl_wd_fanout_progress ID CTX: S1's last progress epoch (wd_progress of
# situations/lib.inc.sh on the gathered heartbeat and transcript); nothing
# when unknown.
spl_wd_fanout_progress() (
  local lib="${WD_SITUATIONS:-${BASH_SOURCE[0]%/*}/../features/watchdog/situations}/lib.inc.sh"
  [[ -f "$lib" ]] || exit 0
  # shellcheck disable=SC2034 # read by the sourced lib.inc.sh
  WD_CTX="$2"
  set -- "$1" - -
  # shellcheck source=../features/watchdog/situations/lib.inc.sh
  . "$lib" 2>/dev/null || exit 0
  wd_progress
)
