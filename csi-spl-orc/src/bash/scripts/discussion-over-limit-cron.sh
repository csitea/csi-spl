#!/usr/bin/env bash
# discussion-over-limit-cron.sh - do_spl_discussion_over_limit every 5 min
# (spec 034 FR-RI-005, SPL-9726): the 10th issue of a discussion starts its
# re-incarnation. The action acts on the dispatch lease holder's box only, and
# only for the workspaces that are on in cnf env.box.discussion_over_limit.
# Installed by do_install_box_crons as the row discussion-over-limit of
# cnf/box-crons/box-crons.manifest. A cron job reads no profile: the PATH is
# set here.
#
# Exit: 0 ran (or not this box, or off), 1 the action failed (the next tick
# retries), 2 a refusal (worktree, no ./run).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${OVER_LIMIT_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

cd "$ORC" || exit 2
out="$(env ENV="${ENV:-prd}" DRY_RUN=0 timeout 240 nice -n 10 ./run -a do_spl_discussion_over_limit 2>&1)"
rc=$?
while IFS= read -r line; do
  case "$line" in *discussion-over-limit*|SENT*|SKIP*|WAIT*|*WARN*|*FATAL*) say "$line" ;; esac
done <<<"$out"
[ "$rc" = 0 ] || { say "WARN do_spl_discussion_over_limit rc=$rc"; exit 1; }
exit 0
