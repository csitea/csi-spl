#!/usr/bin/env bash
# box-stats-cron.sh - post one hardware sample of this box to the hub
# (do_post_box_stats, rdb 0117) from the box user's crontab, every 5 min.
# Installed by do_setup_box_stats_cron as ONE line tagged `# csi-spl:box-stats`.
# Its second line, tagged `# csi-spl:box-stats-dev` (BOX_STATS_CRON_ENV=dev),
# runs it with LANE_ENV=dev: do_post_box_stats then posts to the dev hub.
# LANE_ENV unset: the env is lease.conf's.
# The lane map runs only on spawns and checks, so it is no clock for a
# history; this line is.
#
# The sample is taken from second 30 of the minute on (SPL-9595): cron starts
# every job of the box in the first seconds of a minute, and a load read then
# is that burst, not the box. do_post_box_stats by hand does not wait.
#
# A cron job reads no profile: the PATH is set here and the tools are checked
# before any work, so a missing one names itself in the log.
#
#   box-stats-cron.sh [--check-tools]
#
# Exit: 0 posted, 1 the post failed, 2 usage or a refusal, 3 a tool this needs
# is not on the PATH.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
[ -n "${BOX_STATS_CRON_PATH_EXTRA:-}" ] && PATH="${BOX_STATS_CRON_PATH_EXTRA}:${PATH}"
export PATH
BOX_STATS_CRON_TOOLS="${BOX_STATS_CRON_TOOLS:-jq awk nproc timeout yq}"

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

check_tools() {
  local t missing=""
  for t in $BOX_STATS_CRON_TOOLS; do
    command -v "$t" >/dev/null 2>&1 || missing="${missing} $t"
  done
  [ -z "$missing" ] && return 0
  say "FATAL these tools are not on the PATH:${missing} (PATH=$PATH; BOX_STATS_CRON_PATH_EXTRA adds a dir)"
  return 3
}

# Sleep until second 30 of the current minute; at or past it, or with a clock
# that does not read, return at once. At most 30 s, never into the next minute.
# Only this line's own cron.lock is held meanwhile (cron-no-stack.sh).
wait_half_minute() {
  local s
  s="$(date +%S)"
  [[ "$s" =~ ^[0-5][0-9]$ ]] || return 0
  s=$((30 - 10#$s))
  [ "$s" -le 0 ] || sleep "$s"
}

CHECK_TOOLS=0
case "${1:-}" in
  --check-tools) CHECK_TOOLS=1 ;;
  "") ;;
  *) echo "box-stats-cron: unknown argument: $1" >&2; exit 2 ;;
esac

case "${LANE_ENV:-}" in
  ""|dev|prd) ;;
  *) say "FATAL LANE_ENV must be dev or prd (or unset), got: '$LANE_ENV'"; exit 2 ;;
esac

SELF="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
ORC="$(cd "$SELF/../../.." && pwd)"
check_tools || exit $?
if [ "$CHECK_TOOLS" = 1 ]; then say "OK every tool the sample needs resolves: $BOX_STATS_CRON_TOOLS"; exit 0; fi
case "$ORC" in
  *-wt/*)
    [ "${BOX_STATS_ALLOW_WORKTREE:-0}" = 1 ] ||
      { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

wait_half_minute
( cd "$ORC" && ./run -a do_post_box_stats ); rc=$?
[ "$rc" = 0 ] || { say "FAIL box stats sample rc=$rc"; exit 1; }
