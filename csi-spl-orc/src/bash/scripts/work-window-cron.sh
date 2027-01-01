#!/usr/bin/env bash
# work-window-cron.sh - one tick of do_spl_work_window_lanes (spec 166 row B10,
# SPL-7147): the running lanes of this box against their class's work window,
# a held one closed at the hold start, restored when its window opens. Every
# minute on every box, installed by do_install_box_crons as the row
# work-window of cnf/box-crons/box-crons.manifest. Its own row (SPL-10332): a
# box that skips lane-rotate (BOX_CRONS_SKIP) still closes and restores.
# lane-rotate-cron.sh runs this script too, before its rotation, so the
# rotation never rotates a lane its window closes this minute; the action's
# own lock (<spool>/dispatch/work-window/lanes.lock) lets only one of the two
# run, the other skips. BOX_CRONS_SKIP naming work-window skips it from both.
# A cron job reads no profile: the PATH is set here and the tools are checked
# first. WORK_WINDOW_CRON_DRY_RUN=1 (or LANE_ROTATE_CRON_DRY_RUN=1) makes the
# tick a plan only.
#
# Exit: 0 done, nothing to do or skipped, 1 the tick failed, 2 a refusal, 3 a missing tool.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

missing=""
for t in jq tmux flock timeout setsid; do command -v "$t" >/dev/null 2>&1 || missing="$missing $t"; done
[ -z "$missing" ] || { say "FATAL these tools are not on the PATH:$missing (PATH=$PATH)"; exit 3; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${WORK_WINDOW_ALLOW_WORKTREE:-${LANE_ROTATE_ALLOW_WORKTREE:-0}}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

# BOX_CRONS_SKIP of the environment, else of box.env, as do_install_box_crons reads it
skips="${BOX_CRONS_SKIP-}"
if [ -z "${BOX_CRONS_SKIP+x}" ]; then
  # shellcheck source=../../../lib/bash/funcs/spl-cloud-cnf.func.sh
  source "$ORC/lib/bash/funcs/spl-cloud-cnf.func.sh" 2>/dev/null &&
    skips="$(SPOOL_LIVE_ROOT="${SPOOL_LIVE_ROOT:-${SPOOL_ROOT:-/var/spool-hub}}" spl_box_key BOX_CRONS_SKIP)"
fi
case " ${skips//,/ } " in *" work-window "*) exit 0 ;; esac

( cd "$ORC" && env SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" \
    DRY_RUN="${WORK_WINDOW_CRON_DRY_RUN:-${LANE_ROTATE_CRON_DRY_RUN:-0}}" ./run -a do_spl_work_window_lanes 2>&1 ) |
  grep -vE '^\[?(INFO|DEBUG)' | grep . || true
rc="${PIPESTATUS[0]}"
[ "$rc" = 0 ] || { say "FAIL work-window tick rc=$rc"; exit 1; }
