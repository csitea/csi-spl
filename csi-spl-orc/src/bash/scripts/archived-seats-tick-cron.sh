#!/usr/bin/env bash
# archived-seats-tick-cron.sh - do_spl_archived_seats_free every 10 s
# (SPL-9614; owner HUM-10, msg 0818a9e4: "after 30 seconds of the archiving ...
# agents, and anything which is allocated to it must be closed"): the lanes of
# THIS box whose discussion is archived are closed 30 s
# (ARCHIVED_SEATS_SETTLE_SEC) after the archive, the ones the code cannot free
# named in one blocker to the orchestrator; then the lanes whose own issue is
# archived, the same way (do_spl_archived_queue_park, its lanes pass only,
# SPL-9613). One start a minute from the box
# user's crontab ticks at 0, 10 .. 50 s and ends before the next start;
# installed by do_install_box_crons as the row archived-seats-tick of
# cnf/box-crons/box-crons.manifest (`# csi-spl:box-cron:archived-seats-tick`),
# on every box. A tick that outlasts its minute (a slow close) made cron's next
# start skip, so this run then covers that minute too. A run that is 10 min old ends with
# the minute it is in, and cron's next start takes over (SPL-10064). A failed tick is logged
# and the loop goes on. A tick whose output is the last one's prints nothing.
# A full tick starts two actions (about 1.2 CPU-s each) that as a rule only hear "no lane" from the hub. So a tick
# after a clean full one makes their two hub reads alone (about 0.1 CPU-s each), with the script the first action left
# (ARCHIVED_SEATS_ASK_FILE). Two empty lists: the tick is done. Anything else, a lane, a failed or an odd answer: the
# full tick runs at once. A run's first tick, and each one after 5 asks, is full (SPL-10329).
# <lock>.ok is touched by each tick whose discussion step ran clean: archived-seats-free-cron.sh frees the
# lanes itself when it is old. A cron job reads no profile: the PATH is set here.
#
# Env: ARCHIVED_SEATS_TICK_S (default 10, 1..50), ARCHIVED_SEATS_DRY_RUN,
# ARCHIVED_SEATS_TICK_LOCK, ARCHIVED_SEATS_ALLOW_WORKTREE=1, and for tests
# ARCHIVED_SEATS_CLOCK_CMD (prints seconds), ARCHIVED_SEATS_SLEEP_CMD.
#
# Exit: 0 every tick ran clean (or another run held the lock), 1 a tick failed,
# 2 a refusal (worktree, no ./run, a bad ARCHIVED_SEATS_TICK_S).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
clock() { if [ -n "${ARCHIVED_SEATS_CLOCK_CMD:-}" ]; then "$ARCHIVED_SEATS_CLOCK_CMD"; else echo "$SECONDS"; fi; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${ARCHIVED_SEATS_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }
every="${ARCHIVED_SEATS_TICK_S:-10}"
[[ "$every" =~ ^([1-9]|[1-4][0-9]|50)$ ]] || { say "FATAL ARCHIVED_SEATS_TICK_S must be 1..50, got '$every'"; exit 2; }

lock="${ARCHIVED_SEATS_TICK_LOCK:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/archived-seats-tick.lock}"
mkdir -p "$(dirname "$lock")"
exec 9>"$lock"
flock -n 9 || { say "OK another archived-seats-tick run holds $lock"; exit 0; }
tmp="$(mktemp -d)" || { say "FATAL no temp dir"; exit 2; }
trap 'rm -rf "$tmp"' EXIT
: >"$tmp/last"

# act: one action. tick: the discussions' lanes, then the issues'; their output goes to a file, not a pipe, so a
# process a close leaves behind never holds the loop. fd 9 closed: nor the lock.
act() { ( cd "$ORC" && SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" DRY_RUN="${ARCHIVED_SEATS_DRY_RUN:-0}" timeout 900 ./run -a "$1" ) 2>&1 </dev/null 9>&-; }
# idle: 0 when the hub names no lane of an archived topic or issue on this box
idle() {
  (( asked < 5 )) && [ -s "$tmp/ask" ] || return 1
  asked=$((asked + 1))
  timeout 70 bash "$tmp/ask" >"$tmp/answer" 2>/dev/null </dev/null 9>&- || return 1
  jq -se 'length == 2 and all(.[]; .lanes == [])' "$tmp/answer" >/dev/null 2>&1
}
tick() {
  local rc rl
  if idle; then touch "${lock%.lock}.ok"; return 0; fi
  asked=0; rm -f "$tmp/ask"
  ARCHIVED_SEATS_ASK_FILE="$tmp/ask" act do_spl_archived_seats_free >"$tmp/out"; rc=$?
  ARCHIVED_PARK_ONLY=lanes act do_spl_archived_queue_park >>"$tmp/out"; rl=$?
  if [ "$rc$rl" != 00 ] || ! cmp -s "$tmp/out" "$tmp/last"; then cat "$tmp/out"; fi
  cp "$tmp/out" "$tmp/last"
  [ "$rc" != 0 ] || touch "${lock%.lock}.ok"
  [ "$rc$rl" = 00 ] || { rm -f "$tmp/ask"; say "WARN archived-seats-tick: a tick failed rc=$rc (discussions) rc=$rl (issues), the loop goes on"; return 1; }
}

# limit: well under the 30 min after which cron-no-stack.sh reports a job
start="$(clock)" at=0 end=60 n=0 bad=0 asked=0 el=0 limit=600 last=0
while :; do
  was=$el; n=$((n + 1)); tick || bad=$((bad + 1))
  el=$(( $(clock) - start ))
  # within 3 s of the minute's end cron's next start finds the lock held and skips: cover its minute
  while (( ! last && el >= end - 3 )); do end=$((end + 60)); done
  next=$((at + every)); (( next > el )) || next=$el
  (( next < end - 3 )) || break
  # past the limit this minute is the last: no tick that, as long as the one before, would outlast it
  (( ! last || next + el - was < end - 3 )) || break
  (( el < limit )) || last=1
  "${ARCHIVED_SEATS_SLEEP_CMD:-sleep}" "$((next - el))"
  at=$next el=$next
done
say "STOP archived-seats-tick ticks=$n failed=$bad seconds=$el"
[ "$bad" = 0 ] || exit 1
