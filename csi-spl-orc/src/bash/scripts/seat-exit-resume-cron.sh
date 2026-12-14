#!/usr/bin/env bash
# seat-exit-resume-cron.sh - run do_spl_seat_exit_resume (a recorded seat whose
# agent process exited comes back in its own session, SPL-7919) from the box
# user's crontab, every minute. Installed by do_install_box_crons as the row
# seat-exit-resume of cnf/box-crons/box-crons.manifest, only on a box whose
# box.env BOX_CRONS_ROLES names the role seat-resume: a box whose watchdog
# only observes. A cron job reads no profile: the PATH is set here.
# SEAT_RESUME_CRON_DRY_RUN=1 makes the tick a plan only.
#
# Exit: 0 done or nothing to do, 1 the action failed, 2 a refusal.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${SEAT_RESUME_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

( cd "$ORC" && env SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" DRY_RUN="${SEAT_RESUME_CRON_DRY_RUN:-0}" ./run -a do_spl_seat_exit_resume 2>&1 ) |
  grep -E '^(seat-resume|DOWN|WAIT|PLAN|TRY|GAVE UP|ALERT|LEFT|  restore|FATAL|WARN)' | sed "s/^/$(date -u +%Y-%m-%dT%H:%M:%SZ) /"
rc="${PIPESTATUS[0]}"
[ "$rc" = 0 ] || exit 1
