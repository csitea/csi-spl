#!/usr/bin/env bash
# brief-fetch-cron.sh - do_spl_spawn_brief_fetch DRY_RUN=0 from the box user's
# crontab, every minute (SPL-9986, spec 157 queued-row-brief-blob.md 2.2). It
# acts only on a box named in cnf env.box.brief_fetch.boxes; elsewhere it
# prints nothing. Installed by do_install_box_crons as the row brief-fetch of
# cnf/box-crons/box-crons.manifest. A cron job reads no profile: the PATH is
# set here.
#
# Exit: 0 ran (or off here), 1 the action failed (the next tick retries),
# 2 a refusal (worktree, no ./run).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${BRIEF_FETCH_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

cd "$ORC" || exit 2
out="$(env DRY_RUN=0 timeout 300 nice -n 10 ./run -a do_spl_spawn_brief_fetch 2>&1)"
rc=$?
while IFS= read -r line; do
  case "$line" in *'brief-fetch: off on'*) ;; *"ask "*|*brief-fetch:*|*WARN*|*FATAL*) say "$line" ;; esac
done <<<"$out"
[ "$rc" = 0 ] || { say "WARN do_spl_spawn_brief_fetch rc=$rc"; exit 1; }
exit 0
