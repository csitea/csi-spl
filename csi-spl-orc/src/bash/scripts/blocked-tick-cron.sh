#!/usr/bin/env bash
# blocked-tick-cron.sh - do_spl_blocked_tick from the box crontab, every 15 min
# (spec 157 section 4.20, SPL-9994), row blocked-tick of box-crons.manifest.
# The switch is cnf env.box.blocked_tick_enabled, read by the action.
# Exit: 0 ran (or off), 1 the action failed (the next tick retries), 2 refused.
set -uo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
[[ "$ORC" != *-wt/* || "${BLOCKED_TICK_ALLOW_WORKTREE:-0}" == 1 ]] || { say "FATAL $ORC is in an agent worktree"; exit 2; }
cd "$ORC" && [[ -x ./run ]] || { say "FATAL $ORC/run not found or not executable"; exit 2; }
out="$(DRY_RUN=0 timeout 600 nice -n 10 ./run -a do_spl_blocked_tick 2>&1)"; rc=$?
while IFS= read -r line; do [[ "$line" != *blocked-tick* ]] || say "$line"; done <<<"$out"
((rc == 0)) || { say "WARN blocked-tick: do_spl_blocked_tick rc=$rc"; exit 1; }
