#!/usr/bin/env bash
# issue-next-part-cron.sh - do_spl_issue_next_part from the box user's crontab,
# every 30 min (spec 157 section 4.17, SPL-9829). The action does nothing on a
# box that does not hold the dispatch lease. Installed by do_install_box_crons
# as the row issue-next-part of cnf/box-crons/box-crons.manifest. A cron job
# reads no profile: the PATH is set here.
#
# DRY_RUN is 1 (a list in the log, no note) unless the dispatch lease.conf says
# NEXT_PART_DRY_RUN=0: switching it on is the orchestrator holder's call, one
# line in that file, no crontab edit.
#
# Exit: 0 ran, 1 the action failed (the next tick retries), 2 a refusal
# (worktree, no ./run).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${NEXT_PART_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

dry="$(sed -n 's/^NEXT_PART_DRY_RUN=\([01]\)$/\1/p' "${SPOOL_ROOT:-/var/spool-hub}/dispatch/lease.conf" 2>/dev/null | tail -1)"

cd "$ORC" || exit 2
out="$(env DRY_RUN="${dry:-1}" timeout 900 nice -n 10 ./run -a do_spl_issue_next_part 2>&1)"
rc=$?
while IFS= read -r line; do
  case "$line" in *next-part*|"- "*|*WARN*|*FATAL*) say "$line" ;; esac
done <<<"$out"
[ "$rc" = 0 ] || { say "WARN do_spl_issue_next_part rc=$rc"; exit 1; }
exit 0
