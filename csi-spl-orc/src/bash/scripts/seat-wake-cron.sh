#!/usr/bin/env bash
# seat-wake-cron.sh - send the seat wakes of cnf/box-crons/seat-wakes.list that
# are due (one-shot SPL-8759, daily SPL-9397): a seat may not schedule its own wake, so a box cron
# pokes it at a deadline. Owner HUM-10, csitea bd1eb943, msg 5ee0d47d: the gig
# replies CSI-225..230 turn FAILED after 10 days unanswered; c-001 (29684add):
# box-cron rows, not a hand crontab line.
#
# Triggered by the box-crons.manifest rows `seat-wake-*` (role home), installed
# by do_install_box_crons and tagged `# csi-spl:box-cron:seat-wake-<...>`. Cron
# has no year and reads the box clock, so a trigger decides nothing: on each
# run, a wake whose UTC `at` (year included) is in [at, at + window) and that
# has no sent mark is sent ONCE, then marked. Before its window: nothing; past
# it (a later year included): never sent, one SKIP line.
# A daily row (`daily@<zone> HH:MM ...`, SPL-9397) is sent at each of its local
# times in <zone> (so summer time does not move them): a slot is due only in
# [slot, slot + SEAT_WAKE_DAILY_WINDOW_S), once per local day (the mark carries
# the date and the slot); a missed slot is never sent late and logs nothing.
# A slot inside the hour that summer time skips does not exist that day: not
# sent, a SKIP line on each run of that day and the next.
# Each wake goes out as
#   spool-send.sh --from <role seat 1> --to <to>@<this box's SPOOL_BOX_TAG>
#     --kind task --task <task> --body <body>
# and nothing else: no vendor CLI, no agent start. A cron job may send as role
# seat 1 (spool-send.sh send_from_guard: a box job).
# A cron job reads no profile: the PATH is set here.
#
# Env: SEAT_WAKE_LIST (default <orc>/cnf/box-crons/seat-wakes.list),
# SEAT_WAKE_WINDOW_S (default 10800), SEAT_WAKE_DAILY_WINDOW_S (default 3600),
# SEAT_WAKE_NOW (epoch s, tests),
# SEAT_WAKE_STATE_DIR (the sent marks, default
# ${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/seat-wake), SEAT_WAKE_FROM
# (default spl_role_seat 1), SEAT_WAKE_SEND_BIN (default the checkout's
# spool-send.sh), SPOOL_ROOT (default /var/spool-hub), SPOOL_BOX_ENV (default
# $SPOOL_ROOT/box.env), SEAT_WAKE_ALLOW_WORKTREE=1 (tests).
#
# Exit: 0 every due wake sent (or none due, or another run held the lock),
# 1 a send failed (no mark: the next trigger in the window retries; spool-send.sh
# 5, 6 and 7 are delivered, only the pane poke skipped, so they mark),
# 2 a refusal (worktree, unreadable or malformed list, no box tag; nothing sent).
declare -F spl_role_seat >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../features/spawn-agents/lib/spool-env.inc.sh"
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; printf '%s' "${s%"${s##*[![:space:]]}"}"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${SEAT_WAKE_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac

LIST="${SEAT_WAKE_LIST:-$ORC/cnf/box-crons/seat-wakes.list}"
WINDOW="${SEAT_WAKE_WINDOW_S:-10800}"
DWINDOW="${SEAT_WAKE_DAILY_WINDOW_S:-3600}"
NOW="${SEAT_WAKE_NOW:-$EPOCHSECONDS}"
STATE="${SEAT_WAKE_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/seat-wake}"
SEND="${SEAT_WAKE_SEND_BIN:-$ORC/src/bash/features/spawn-agents/scripts/spool-send.sh}"
export SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
BOX_ENV="${SPOOL_BOX_ENV:-$SPOOL_ROOT/box.env}"
[[ "$WINDOW" =~ ^[0-9]+$ && "$DWINDOW" =~ ^[0-9]+$ && "$NOW" =~ ^[0-9]+$ ]] || { say "FATAL SEAT_WAKE_WINDOW_S, SEAT_WAKE_DAILY_WINDOW_S and SEAT_WAKE_NOW must be whole seconds"; exit 2; }
[ -r "$LIST" ] || { say "FATAL cannot read $LIST"; exit 2; }

# valid_at: a one-shot UTC instant, or a daily row `daily@<zone> HH:MM ...`
# (a zone with a tzdata file: TZ falls back to UTC on an unknown one)
valid_at() {
  local slot
  if [[ "$1" =~ ^daily@([A-Za-z_]+(/[A-Za-z0-9_+-]+)+)((\ [0-9]{2}:[0-9]{2})+)$ ]]; then
    [ -f "/usr/share/zoneinfo/${BASH_REMATCH[1]}" ] || return 1
    for slot in ${BASH_REMATCH[3]}; do [[ "$slot" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || return 1; done
    return 0
  fi
  [[ "$1" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}Z$ ]] && date -u -d "$1" +%s >/dev/null 2>&1
}

# read_list: fills ats/tos/tasks/bodies; one malformed row refuses them all
ats=() tos=() tasks=() bodies=()
read_list() {
  local line n=0 at to task body extra
  while IFS= read -r line || [[ -n "$line" ]]; do
    n=$((n + 1))
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    IFS='|' read -r at to task body extra <<<"$line"
    at="$(trim "$at")" to="$(trim "$to")" task="$(trim "$task")" body="$(trim "$body")"
    at="$(tr -s ' \t' '  ' <<<"$at")"
    [[ -z "$extra" && -n "$body" ]] || { say "FATAL $LIST line $n: want 4 fields (at | to | task | body)"; return 1; }
    valid_at "$at" || { say "FATAL $LIST line $n: at must be YYYY-MM-DDTHH:MMZ or daily@<zone> HH:MM [HH:MM ...], got '$at'"; return 1; }
    [[ "$to" =~ ^[acgmq]-[0-9]{3}$ ]] || { say "FATAL $LIST line $n: to must be a bare agent id, got '$to'"; return 1; }
    [[ "$task" =~ ^[A-Za-z0-9][A-Za-z0-9-]{7,}$ ]] || { say "FATAL $LIST line $n: bad task id '$task'"; return 1; }
    ats+=("$at") tos+=("$to") tasks+=("$task") bodies+=("$body")
  done <"$LIST"
}
read_list || exit 2

mkdir -p "$STATE" || { say "FATAL cannot create $STATE"; exit 2; }
exec 9>"$STATE/seat-wake.lock"
flock -n 9 || { say "OK another seat-wake run holds $STATE/seat-wake.lock"; exit 0; }

# spl_box_key: the box.env reader (quotes, inline comments; SPOOL_BOX_ENV)
declare -F spl_box_key >/dev/null || source "$ORC/lib/bash/funcs/spl-cloud-cnf.func.sh"
here="$(SPOOL_BOX_ENV="$BOX_ENV" spl_box_key SPOOL_BOX_TAG)"
rc=0 due=0
# send_wake <i> <label> <mark>: one wake of row i; marks it when delivered
send_wake() {
  local i="$1" label="$2" mark="$3" from out send_rc
  due=$((due + 1))
  [ -n "$here" ] || { say "FATAL no SPOOL_BOX_TAG in $BOX_ENV: $label ${tos[$i]} not sent"; exit 2; }
  from="${SEAT_WAKE_FROM:-$(spl_role_seat 1)}"
  out="$(bash "$SEND" --from "$from" --to "${tos[$i]}@$here" --kind task --task "${tasks[$i]}" --body "${bodies[$i]}" 2>&1)"
  send_rc=$?
  # spool-send.sh 5/6/7: in the inbox, only the tmux poke skipped - delivered
  case "$send_rc" in
    0 | 5 | 6 | 7)
      : >"$mark"
      say "SENT $label --from $from --to ${tos[$i]}@$here --task ${tasks[$i]} (send rc $send_rc): ${bodies[$i]}" ;;
    *)
      rc=1
      say "FAIL $label --to ${tos[$i]}@$here: spool-send.sh rc $send_rc (${out:0:300}); the next trigger in the window retries" ;;
  esac
}

# daily_wake <i>: each slot of row i whose [slot, slot + DWINDOW) holds NOW, on
# the local day of NOW or the calendar day before (a window past midnight; not
# NOW - 24 h: a summer time change makes a day of 23 or 25 hours), unmarked
daily_wake() {
  local i="$1" zone slots today day slot slot_s mark
  zone="${ats[$i]%% *}" zone="${zone#daily@}" slots="${ats[$i]#* }"
  today="$(TZ="$zone" date -d "@$NOW" +%F)"
  for day in "$today" "$(date -u -d "$today -1 day" +%F)"; do
    for slot in $slots; do
      slot_s="$(TZ="$zone" date -d "$day $slot" +%s 2>/dev/null)" || { say "SKIP daily $day $slot $zone: no such local time (summer time starts), not sent"; continue; }
      # not every date refuses such a time: some move it on, so read it back
      [ "$(TZ="$zone" date -d "@$slot_s" '+%F %H:%M')" = "$day $slot" ] || { say "SKIP daily $day $slot $zone: no such local time (summer time starts), not sent"; continue; }
      (( NOW >= slot_s && NOW < slot_s + DWINDOW )) || continue
      mark="$STATE/daily-${day}T${slot/:/}-${tos[$i]}-${tasks[$i]:0:8}.sent"
      [ -f "$mark" ] || send_wake "$i" "daily $day $slot $zone" "$mark"
    done
  done
}

for i in "${!ats[@]}"; do
  [[ "${ats[$i]}" == daily@* ]] && { daily_wake "$i"; continue; }
  at_s="$(date -u -d "${ats[$i]}" +%s)"
  (( NOW < at_s )) && continue
  mark="$STATE/${ats[$i]}-${tos[$i]}-${tasks[$i]:0:8}.sent"
  [ -f "$mark" ] && continue
  if (( NOW >= at_s + WINDOW )); then
    say "SKIP ${ats[$i]} ${tos[$i]}: past its window, never sent"; continue
  fi
  send_wake "$i" "${ats[$i]}" "$mark"
done
# a daily mark is only read on its day and the next: drop those older than a week
find "$STATE" -maxdepth 1 -name 'daily-*.sent' -mtime +7 -delete 2>/dev/null
(( due == 0 )) && say "OK no wake due"
exit "$rc"
