#!/usr/bin/env bash
# cron-fail-streak.sh - one #alerts line when a scheduled job fails three times
# in a row, one when it works again (SPL-10441, spec 175 section 3.5). A cron
# script calls it with its name and the exit code of its work, then exits with
# its own code:
#
#   bash "$ORC/src/bash/scripts/cron-fail-streak.sh" <job> <rc>
#
# The count is one small file per job on this box; no hub read, and ./run
# starts only to send a line. rc 75 (another run holds the lock) is no run: it
# changes nothing. A line that cannot be sent stays owed and the job's next run
# tries again; a failure never told is then told in the "recovered" line.
#
# Env:
#   CRON_FAIL_STATE_DIR  default ${XDG_STATE_HOME:-~/.local/state}/csi-spl/cron-fail
#   CRON_FAIL_SEND_CMD   gets <alert kind> <text>; default do_spl_alerts_note
#
# Exit: always 0, so it never changes the result of the job that calls it.
set -uo pipefail

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "cron-fail-streak: $*"; }

job="${1:-}" rc="${2:-}" after=3
[[ "$job" =~ ^[a-z0-9][a-z0-9-]{0,63}$ && "$rc" =~ ^[0-9]{1,3}$ ]] ||
  { say "WARN usage: cron-fail-streak.sh <job> <rc>, got '$job' '$rc': nothing counted"; exit 0; }
rc=$((10#$rc))
[ "$rc" != 75 ] || exit 0

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
dir="${CRON_FAIL_STATE_DIR:-${XDG_STATE_HOME:-${HOME:-}/.local/state}/csi-spl/cron-fail}"
state="$dir/$job"
if ! mkdir -p "$dir" 2>/dev/null || ! { exec 8>>"$state.lock"; } 2>/dev/null; then
  say "WARN cannot write in $dir: $job rc=$rc not counted"; exit 0
fi
# longer than one send (60 s + 5 s), so a second run waits for the first
flock -w 90 8 || { say "WARN $state.lock is still held after 90 s: $job rc=$rc not counted"; exit 0; }

# n: failures in a row now; told: 1 once the failure line went out; was: the
# length of the last streak of $after or more whose end is not told yet;
# since: the first failure of it
n=0 told=0 was=0 since=0 rec=""
if [ -e "$state" ]; then
  rec="$(head -c 200 "$state" 2>/dev/null)"
  if [[ "$rec" =~ ^n=([0-9]{1,9})\ told=([01])\ was=([0-9]{1,9})\ since=([0-9]{1,11})$ ]]; then
    n=$((10#${BASH_REMATCH[1]})) told="${BASH_REMATCH[2]}" was=$((10#${BASH_REMATCH[3]})) since=$((10#${BASH_REMATCH[4]}))
  else
    say "WARN $state is broken: the count of $job starts again"
  fi
fi

save() {
  { printf 'n=%s told=%s was=%s since=%s\n' "$n" "$told" "$was" "$since" >"$state.tmp" && mv -f "$state.tmp" "$state"; } 2>/dev/null ||
    say "WARN cannot write $state: the count of $job is not kept"
}

# send <failing|recovered> <text>: fd 8 closed, so nothing it leaves holds the lock
send() {
  local cmd=(env DRY_RUN=0 ALERTS_NOTE_BODY="$2") r
  if [ -n "${CRON_FAIL_SEND_CMD:-}" ]; then cmd=("$CRON_FAIL_SEND_CMD" "$1" "$2")
  elif [ "$1" = failing ]; then cmd+=(DESK_ALERT_KIND=cron-failing "$ORC/run" -a do_spl_alerts_note)
  else cmd+=(DESK_ALERT_KIND=recovered "$ORC/run" -a do_spl_alerts_note); fi
  timeout -k 5 60 "${cmd[@]}" </dev/null >/dev/null 2>&1 8>&-; r=$?
  if [ "$r" = 0 ]; then say "INFO $job: the $1 line is sent"
  else say "WARN $job: the $1 line was not sent (rc $r), the next run tries again"; fi
  return "$r"
}

box() {
  # shellcheck source=../../../lib/bash/funcs/spl-desk-box.func.sh disable=SC1091
  ( . "$ORC/lib/bash/funcs/spl-desk-box.func.sh" && spl_box_name ) 2>/dev/null || echo "this machine"
}

if [ "$rc" != 0 ]; then
  n=$((n + 1))
  (( n > 1 || told || was )) || since="$(date +%s)"
  (( n < after )) || was=$n
  save
  if (( n >= after && ! told )); then
    send failing "**Scheduled job \`$job\` keeps failing** on $(box): $n runs in a row ended with an error, the first at $(date -u -d "@$since" +%Y-%m-%dT%H:%MZ) (last exit code $rc). The reason is in the log of that job there. One more line comes when it works again." &&
      { told=1; save; }
  fi
elif (( told || was )); then
  n=0; save
  late=""; (( told )) || late=" The line about the failure could not be sent at the time."
  send recovered "**Scheduled job \`$job\` recovered** on $(box): its last run ended without an error, after $was failed runs in a row, the first at $(date -u -d "@$since" +%Y-%m-%dT%H:%MZ).$late" &&
    rm -f "$state"
elif [ -e "$state" ]; then
  rm -f "$state"
fi
exit 0
