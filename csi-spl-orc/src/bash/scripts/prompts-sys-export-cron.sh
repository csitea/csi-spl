#!/usr/bin/env bash
# prompts-sys-export-cron.sh - do_spl_prompts_sys_export DRY_RUN=0 from the box
# user's crontab, hourly (SPL-7088 step 2). The action decides whether the run
# is due (cnf env.box.prompts_sys_export.interval_hours; 2, 0 = off) and runs
# only on the box the fresh dispatch lease names; a change goes to a
# prompts-sys/<stamp> branch for review, never to master. Installed by
# do_install_box_crons as the row prompts-sys-export of
# cnf/box-crons/box-crons.manifest (`# csi-spl:box-cron:prompts-sys-export`).
# First it refreshes this box's cache of the seed text docs
# (do_spl_seed_cache_refresh, SPL-8819), on every box: spawns read that cache,
# never the hub. A failed refresh is one WARN and does not stop the export.
# A cron job reads no profile: the PATH is set here. The timeout (default
# 1500 s) stays under cron-no-stack.sh's stuck age (1800 s), so a slow run
# ends before the next tick reads it as a stuck holder (R7 N2).
#
# Exit: 0 ran (pushed, no change, or nothing to do here), 1 the action failed
# (the next tick retries), 2 a refusal (worktree, no ./run).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${PROMPTS_SYS_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

cd "$ORC" || exit 2
out="$(env DRY_RUN=0 timeout 120 nice -n 10 ./run -a do_spl_seed_cache_refresh 2>&1)"
rc=$?
while IFS= read -r line; do
  case "$line" in *seed-cache*|*FATAL*) say "$line" ;; esac
done <<<"$out"
[ "$rc" = 0 ] || say "WARN do_spl_seed_cache_refresh rc=$rc"

out="$(env DRY_RUN=0 timeout "${PROMPTS_SYS_CRON_TIMEOUT_S:-1500}" nice -n 10 ./run -a do_spl_prompts_sys_export 2>&1)"
rc=$?
while IFS= read -r line; do
  case "$line" in *prompts-sys-export*|*WARN*|*FATAL*) say "$line" ;; esac
done <<<"$out"
bash "$ORC/src/bash/scripts/cron-fail-streak.sh" prompts-sys-export "$rc"
[ "$rc" = 0 ] || { say "WARN do_spl_prompts_sys_export rc=$rc"; exit 1; }
exit 0
