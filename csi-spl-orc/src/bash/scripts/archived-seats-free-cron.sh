#!/usr/bin/env bash
# archived-seats-free-cron.sh - the slow half of what an archive does on THIS
# box, every 5 min from the box user's crontab; installed by
# do_install_box_crons as the row archived-seats-free of
# cnf/box-crons/box-crons.manifest (`# csi-spl:box-cron:archived-seats-free`),
# on every box. A cron job reads no profile: the PATH is set here.
# The lanes of an archived discussion are freed by the row archived-seats-tick
# (archived-seats-tick-cron.sh, every 10 s, SPL-9614), not here: these two steps
# took 6 min on 2026-12-26. Only where no tick ended clean in the last 10 min
# (the row not installed yet, or failing) does this run free them itself
# first (do_spl_archived_seats_free), with one WARN.
# It does do_spl_archived_followup (SPL-4955), for the queue rows the archive
# declined only: since SPL-5284 the hub closes the issues at archive time.
# Then do_spl_archived_queue_park (SPL-7085): the queue rows of an archived topic
# or issue are parked, a put-back restores them at the back of their band.
#
# Exit: 0 ran (or another run held the lock), 1 the action failed, 2 a refusal
# (worktree, no ./run).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${ARCHIVED_SEATS_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

lock="${ARCHIVED_SEATS_LOCK:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/archived-seats-free.lock}"
mkdir -p "$(dirname "$lock")"
exec 9>"$lock"
flock -n 9 || { say "OK another archived-seats-free run holds $lock"; exit 0; }
say "START archived-seats-free"
tick="${ARCHIVED_SEATS_TICK_LOCK:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/archived-seats-tick.lock}" rc=0
if [ -z "$(find "${tick%.lock}.ok" -mmin -10 2>/dev/null)" ]; then
  say "WARN no archived-seats-tick ended clean here in 10 min (its cron row missing or failing): this run frees the lanes"
  ( cd "$ORC" && SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" DRY_RUN="${ARCHIVED_SEATS_DRY_RUN:-0}" timeout 900 ./run -a do_spl_archived_seats_free ); rc=$?
  say "STOP archived-seats-free rc=$rc"
fi
# SPL-4955: the queue rows the archived discussions declined go on in new ones
# (one box per topic, read from the hub's roster; SPL-5284: rows only). A failure here does not hide the free's verdict.
( cd "$ORC" && SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" DRY_RUN="${ARCHIVED_SEATS_DRY_RUN:-0}" timeout 900 ./run -a do_spl_archived_followup ); fu=$?
say "STOP archived-followup rc=$fu"
# SPL-7085: an archived topic or issue leaves the spawn queue (parked, put back
# at the back of its band on an un-archive); lanes on an archived issue are named.
( cd "$ORC" && SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" DRY_RUN="${ARCHIVED_SEATS_DRY_RUN:-0}" timeout 900 ./run -a do_spl_archived_queue_park ); pk=$?
say "STOP archived-queue-park rc=$pk"
[ "$rc" = 0 ] && [ "$fu" = 0 ] && [ "$pk" = 0 ] || exit 1
